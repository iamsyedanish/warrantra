import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../errors/failure.dart';
import '../offline/offline_store.dart';
import '../storage/secure_store.dart';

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

  Future<T> post<T>(String path, {Object? body, String? idempotencyKey, bool auth = true}) => _send<T>(() => _dio.post(path,
      data: body ?? const <String, dynamic>{},
      options: Options(extra: {'auth': auth}, headers: {if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey})));

  Future<T> patch<T>(String path, {Object? body, int? ifMatchVersion}) => _send<T>(() => _dio.patch(path,
      data: body, options: Options(headers: {if (ifMatchVersion != null) 'If-Match': '"$ifMatchVersion"'})));

  Future<T> put<T>(String path, {Object? body}) => _send<T>(() => _dio.put(path, data: body));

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
      throw _toFailure(e);
    }
  }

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
  };
  if (hints.containsKey(field)) return hints[field]!;
  if (field.isEmpty) return 'Some details look wrong. Check the form and try again.';
  final label = field.replaceAll('_', ' ');
  return 'Check the ${label[0].toUpperCase()}${label.substring(1).toLowerCase()} field and try again.';
}

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(secureStoreProvider), offline: ref.watch(offlineStoreProvider)));
