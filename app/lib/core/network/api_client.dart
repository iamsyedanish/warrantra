import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../errors/failure.dart';
import '../offline/offline_store.dart';
import '../offline/outbox.dart';
import '../storage/secure_store.dart';
import '../l10n/l10n.dart';

typedef Json = Map<String, dynamic>;

/// Thin HTTP client for the Warrantra API.
/// - attaches the access token, refreshes once on 401 and retries;
/// - unwraps `{ data: ... }` envelopes;
/// - maps every error to a [Failure] with the API's stable error code.
class ApiClient {
  ApiClient(this._store, {Dio? dio, this.onSessionExpired, this.offline})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: '${AppConfig.apiBaseUrl}/v1',
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 45),
              headers: {'Accept': 'application/json'},
            )) {
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) async {
      // The server words emails and messages in the app's language.
      options.headers['Accept-Language'] = L10n.lang.code;
      if (options.extra['auth'] != false) {
        final token = await _store.accessToken();
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
      }
      handler.next(options);
    }));
  }

  final Dio _dio;
  final SecureStore _store;
  final OfflineStore? offline;
  void Function()? onSessionExpired;

  /// Shows the two-factor code step; true once it is passed. Set by the session
  /// controller. Used after a sign-in that needs a code, and when the server
  /// answers `mfa_required` (403) to a session that hasn't passed it yet.
  Future<bool> Function()? onMfaRequired;
  Completer<bool>? _refreshing;
  static const _uuid = Uuid();

  /// New idempotency key for create calls; reuse the same key when retrying.
  static String newIdempotencyKey() => _uuid.v4();

  /// GET. With Pro offline access on, what the server sends is also saved on
  /// the device, and that saved copy answers when the server can't be reached.
  Future<T> get<T>(String path, {Map<String, dynamic>? query, bool auth = true}) async {
    final store = offline;
    final keep = store != null && auth && OfflineStore.keeps(path);
    final key = keep ? OfflineStore.keyFor(path, query) : '';
    try {
      final data = await _send<dynamic>(() => _dio.get(path, queryParameters: query, options: Options(extra: {'auth': auth})));
      if (keep) {
        store.reachedServer(key);
        unawaited(store.save(key, data));
      }
      return data as T;
    } on Failure catch (e) {
      if (keep && e.isOffline) {
        final copy = await store.read(key);
        if (copy != null) {
          store.servedFromCopy(key, copy.at);
          return copy.data as T;
        }
      }
      rethrow;
    }
  }

  Future<T> post<T>(String path, {Object? body, String? idempotencyKey, bool auth = true, Duration? receiveTimeout}) => _orQueue<T>(
      'POST', path, body, () => _post(path, body, idempotencyKey, auth: auth, receiveTimeout: receiveTimeout),
      idempotencyKey: idempotencyKey, auth: auth);

  Future<T> patch<T>(String path, {Object? body, int? ifMatchVersion}) =>
      _orQueue<T>('PATCH', path, body, () => _patch(path, body, ifMatchVersion), ifMatchVersion: ifMatchVersion);

  Future<T> put<T>(String path, {Object? body}) => _orQueue<T>('PUT', path, body, () => _dio.put(path, data: body));

  Future<Response<dynamic>> _post(String path, Object? body, String? idempotencyKey, {bool auth = true, Duration? receiveTimeout}) => _dio.post(path,
      data: body ?? const <String, dynamic>{},
      options: Options(extra: {'auth': auth}, receiveTimeout: receiveTimeout, headers: {if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey}));

  Future<Response<dynamic>> _patch(String path, Object? body, int? ifMatchVersion) =>
      _dio.patch(path, data: body, options: Options(headers: {if (ifMatchVersion != null) 'If-Match': '"$ifMatchVersion"'}));

  /// Pro offline changes: an everyday change that can't reach the server is
  /// kept on the device and sent later, and the saved screens show it now.
  /// Anything else (or without Pro offline access) fails as before.
  Future<T> _orQueue<T>(String method, String path, Object? body, Future<Response<dynamic>> Function() call,
      {int? ifMatchVersion, String? idempotencyKey, bool auth = true}) async {
    try {
      final data = await _send<dynamic>(call);
      offline?.reachedServer(path);
      return data as T;
    } on Failure catch (e) {
      final store = offline;
      if (!e.isOffline || store == null || !auth || !store.active || !Outbox.allows(method, path)) rethrow;
      await store.outbox.add(method: method, path: path, body: body, ifMatchVersion: ifMatchVersion, idempotencyKey: idempotencyKey, owner: store.owner);
      await store.applyOptimistic(method, path, body);
      store.markOffline();
      // Callers of these changes don't read the reply; an empty object keeps
      // both `dynamic` and `Json` callers happy.
      final Object queued = <String, dynamic>{'queued_offline': true};
      return queued as T;
    }
  }

  /// Sends one change made offline. Throws the server's [Failure] if refused.
  Future<void> replay(OutboxEntry e) => _send<dynamic>(() => switch (e.method) {
        'POST' => _post(e.path, e.body, e.idempotencyKey),
        'PATCH' => _patch(e.path, e.body, e.ifMatchVersion),
        _ => _dio.put(e.path, data: e.body),
      });

  Future<T> delete<T>(String path, {Map<String, dynamic>? query}) => _send<T>(() => _dio.delete(path, queryParameters: query));

  /// Upload raw bytes to a Supabase signed upload URL (no API token is sent there).
  Future<void> uploadToSignedUrl(String signedUrl, List<int> bytes, String mime) async {
    try {
      await Dio().put(signedUrl,
          data: Stream.fromIterable([bytes]),
          options: Options(headers: {
            Headers.contentTypeHeader: mime,
            Headers.contentLengthHeader: bytes.length,
            'x-upsert': 'true',
          }));
    } on DioException catch (e) {
      throw _toFailure(e);
    }
  }

  Future<T> _send<T>(Future<Response<dynamic>> Function() call, {bool retried = false}) async {
    try {
      final res = await call();
      return _unwrap<T>(res.data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && !retried && e.requestOptions.extra['auth'] != false) {
        if (await _refresh()) return _send<T>(call, retried: true);
        onSessionExpired?.call();
      }
      final res = e.response;
      if (res?.statusCode == 403 && !retried && e.requestOptions.extra['auth'] != false &&
          !e.requestOptions.path.startsWith('/auth/mfa') && _errorCode(res?.data) == 'mfa_required') {
        final gate = onMfaRequired;
        if (gate != null && await gate()) return _send<T>(call, retried: true);
        onSessionExpired?.call();
      }
      throw _toFailure(e);
    }
  }

  static String? _errorCode(dynamic body) =>
      body is Map && body['error'] is Map ? (body['error'] as Map)['code']?.toString() : null;

  T _unwrap<T>(dynamic body) {
    if (body is Map<String, dynamic> && body.containsKey('data')) return body['data'] as T;
    return body as T;
  }

  /// Refreshes the session now (for long-lived connections like live updates).
  Future<bool> refreshSession() => _refresh();

  /// Single-flight token refresh shared by concurrent requests.
  Future<bool> _refresh() async {
    if (_refreshing != null) return _refreshing!.future;
    final c = _refreshing = Completer<bool>();
    try {
      final refresh = await _store.refreshToken();
      if (refresh == null) {
        c.complete(false);
      } else {
        final res = await _dio.post('/auth/refresh', data: {'refresh_token': refresh}, options: Options(extra: {'auth': false}));
        final session = (res.data['data'] as Json)['session'] as Json;
        await _store.saveTokens(access: session['access_token'] as String, refresh: session['refresh_token'] as String);
        c.complete(true);
      }
    } catch (_) {
      await _store.clearTokens();
      c.complete(false);
    } finally {
      _refreshing = null;
    }
    return c.future;
  }

  Failure _toFailure(DioException e) {
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return Failure.offline;
    }
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      final code = (err['code'] ?? 'error').toString();
      final details = err['details'] is Map ? Map<String, dynamic>.from(err['details'] as Map) : null;
      final message = code == 'validation_failed'
          ? validationMessage(details)
          : (err['message'] ?? 'Something went wrong').toString();
      return Failure(code, message, status: e.response?.statusCode, details: details);
    }
    return Failure('http_${e.response?.statusCode ?? 0}', 'Something went wrong. Please try again.', status: e.response?.statusCode);
  }
}

/// Turns a server `validation_failed` payload into a sentence a person can act on,
/// instead of the raw "Invalid body". Names the first offending field.
String validationMessage(Map<String, dynamic>? details) {
  final issues = details?['issues'];
  if (issues is! List || issues.isEmpty) return 'Some details look wrong. Check the form and try again.';
  final first = issues.first is Map ? issues.first as Map : const {};
  final path = (first['path'] ?? '').toString();
  final field = path.split('.').where((p) => p.isNotEmpty && int.tryParse(p) == null).lastOrNull ?? '';
  const hints = <String, String>{
    'email': 'Enter a valid email address.',
    'password': 'Check your password.',
    'registration_url': 'The registration link must be a web address starting with https://',
    'source_url': 'The link must be a web address starting with https://',
    'url': 'The link must be a web address starting with https://',
    'purchase_price': 'Enter the price as a number, like 749.99.',
    'line_amount': 'Enter the price as a number, like 749.99.',
    'amount': 'Enter the amount as a number, like 49.99.',
    'refund_amount': 'Enter the amount as a number, like 49.99.',
    'window_days': 'Enter the number of days in the return window.',
    'return_deadline': 'Pick a valid return deadline.',
    // A sign-in or reset link cut short, e.g. by a mail app.
    'token_hash': 'This link is incomplete. Open it again from the email.',
  };
  // Password rules come back in plain words; show them as they are.
  final msg = first['message'];
  if (field == 'password' && msg is String && msg.isNotEmpty && !msg.startsWith('Too ') && !msg.startsWith('String ')) return '$msg.';
  if (hints.containsKey(field)) return hints[field]!;
  if (field.isEmpty) return 'Some details look wrong. Check the form and try again.';
  final label = field.replaceAll('_', ' ');
  return 'Check the ${label[0].toUpperCase()}${label.substring(1).toLowerCase()} field and try again.';
}

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(secureStoreProvider), offline: ref.watch(offlineStoreProvider)));
