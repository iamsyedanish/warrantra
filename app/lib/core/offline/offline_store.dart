import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/secure_store.dart';
import 'outbox.dart';

/// Pro offline access: a private, on-device copy of what the server last sent,
/// used only when the server can't be reached.
///
/// - Saved and served only while the switch is on and the account was last
///   confirmed as Pro within [maxUnverified].
/// - Kept in the app's private storage, one folder per device (not per user):
///   signing out, switching account, turning it off or losing Pro deletes it.
class OfflineStore {
  OfflineStore(this._prefs, {Future<Directory> Function()? baseDir}) : _baseDir = baseDir ?? getApplicationSupportDirectory;

  final SharedPreferences? _prefs;
  final Future<Directory> Function() _baseDir;

  static const maxUnverified = Duration(days: 35);
  static const _kEnabled = 'offline_enabled_v1';
  static const _kFiles = 'offline_files_v1';
  static const _kOwner = 'offline_owner_v1';
  static const _kVerified = 'offline_verified_v1';
  static const _kSynced = 'offline_synced_v1';

  /// When the screens are showing the saved copy: the time that copy was
  /// saved. Null while the server is reachable.
  final showingSavedCopy = ValueNotifier<DateTime?>(null);
  final _servedFromCopy = <String>{};

  /// Changes made offline (Pro), kept outside the saved copy so clearing the
  /// copy never loses them.
  late final outbox = Outbox(() async => File('${(await _baseDir()).path}/offline_outbox/outbox.json'));

  /// 'syncing' while waiting changes are sent, 'back' briefly once the server
  /// answers again, null otherwise. Drives the bar at the top.
  final connection = ValueNotifier<String?>(null);

  /// Marks the app as offline after a change was queued (no screen may have
  /// needed the saved copy yet).
  void markOffline() {
    showingSavedCopy.value ??= syncedAt ?? DateTime.now();
  }

  /// Shows a queued edit on the saved screens right away: every saved record
  /// with this id gets the new values, and its version moves on one so a
  /// second edit made offline lines up with the first once both are sent.
  Future<void> applyOptimistic(String method, String path, Object? body) async {
    if (method != 'PATCH' || body is! Map) return;
    final seg = path.split('/').where((x) => x.isNotEmpty).toList();
    if (seg.length != 2) return;
    final id = seg[1];
    final patch = Map<String, dynamic>.from(body)..removeWhere((_, v) => v is Map || v is List);
    try {
      final d = await _dir('data');
      if (!await d.exists()) return;
      await for (final f in d.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        var changed = false;
        Object? walk(Object? node) {
          if (node is Map) {
            final m = Map<String, dynamic>.from(node);
            if (m['id'] == id) {
              m.addAll(patch);
              if (m['version'] is int) m['version'] = (m['version'] as int) + 1;
              changed = true;
            }
            return m.map((k, v) => MapEntry(k, walk(v)));
          }
          if (node is List) return node.map(walk).toList();
          return node;
        }

        final data = walk(j['data']);
        if (changed) await f.writeAsString(jsonEncode({'at': j['at'], 'data': data}), flush: true);
      }
    } catch (_) {}
  }

  bool get enabled => _prefs?.getBool(_kEnabled) ?? false;
  bool get keepFiles => _prefs?.getBool(_kFiles) ?? true;
  String? get owner => _prefs?.getString(_kOwner);
  DateTime? get syncedAt => _time(_kSynced);
  DateTime? get _verifiedAt => _time(_kVerified);

  DateTime? _time(String k) {
    final v = _prefs?.getString(k);
    return v == null ? null : DateTime.tryParse(v);
  }

  /// Saving and serving happen only for a recently confirmed Pro owner.
  bool get active {
    final v = _verifiedAt;
    return enabled && owner != null && v != null && DateTime.now().difference(v) < maxUnverified;
  }

  /// The API paths worth keeping: what people look at, not one-off actions,
  /// sign-in, short-lived links or anything already on its way out.
  static final _keep = <RegExp>[
    RegExp(r'^/me$'),
    RegExp(r'^/items$'),
    RegExp(r'^/items/[^/]+$'),
    RegExp(r'^/items/[^/]+/service-records$'),
    RegExp(r'^/maintenance-tasks$'),
    RegExp(r'^/vault$'),
    RegExp(r'^/attachments/[^/]+(/impact)?$'),
    RegExp(r'^/claims$'),
    RegExp(r'^/claims/[^/]+$'),
    RegExp(r'^/outcomes(/summary)?$'),
    RegExp(r'^/action-center$'),
    RegExp(r'^/recalls(/[^/]+)?$'),
    RegExp(r'^/payment-cards$'),
    RegExp(r'^/reference/(categories|card-benefits)$'),
    RegExp(r'^/workspaces(/[^/]+)?$'),
  ];
  static bool keeps(String path) => _keep.any((r) => r.hasMatch(path));

  static String keyFor(String path, Map<String, dynamic>? query) {
    final q = (query ?? const {}).entries.where((e) => e.value != null).map((e) => '${e.key}=${e.value}').toList()..sort();
    return q.isEmpty ? path : '$path?${q.join('&')}';
  }

  Future<Directory> _dir(String sub) async => Directory('${(await _baseDir()).path}/offline/$sub');
  String _hash(String key) => sha1.convert(utf8.encode(key)).toString();

  Future<void> _lastSave = Future.value();

  /// Completes once every save started so far has been written.
  Future<void> get settled => _lastSave;

  Future<void> save(String key, Object? data) {
    if (!active) return Future.value();
    final next = _lastSave.then((_) => _write(key, data));
    _lastSave = next;
    return next;
  }

  Future<void> _write(String key, Object? data) async {
    try {
      final d = await _dir('data');
      await d.create(recursive: true);
      final tmp = File('${d.path}/${_hash(key)}.tmp');
      await tmp.writeAsString(jsonEncode({'at': DateTime.now().toIso8601String(), 'data': data}), flush: true);
      await tmp.rename('${d.path}/${_hash(key)}.json');
    } catch (_) {
      // A full disk or similar only means no saved copy this time.
    }
  }

  Future<({Object? data, DateTime at})?> read(String key) async {
    if (!active) return null;
    try {
      final f = File('${(await _dir('data')).path}/${_hash(key)}.json');
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return (data: j['data'], at: DateTime.parse(j['at'] as String));
    } catch (_) {
      return null;
    }
  }

  /// Called by the API client when a request was answered from the copy.
  void servedFromCopy(String key, DateTime at) {
    _servedFromCopy.add(key);
    final shown = showingSavedCopy.value;
    if (shown == null || at.isBefore(shown)) showingSavedCopy.value = at;
  }

  /// Called by the API client when the server answered: the connection is
  /// back, so the bar goes. Screens refresh as they are opened or pulled.
  void reachedServer(String key) {
    _servedFromCopy.clear();
    showingSavedCopy.value = null;
  }

  bool wasServedFromCopy(String key) => _servedFromCopy.contains(key);

  // ── Files ──────────────────────────────────────────────────────────────

  Future<File> fileTarget(String docId) async {
    final d = await _dir('files');
    await d.create(recursive: true);
    return File('${d.path}/$docId');
  }

  /// The saved original for a vault document, if offline access holds one.
  Future<File?> savedFile(String docId) async {
    if (!active || !keepFiles) return null;
    final f = File('${(await _dir('files')).path}/$docId');
    return await f.exists() ? f : null;
  }

  Future<void> removeFilesExcept(Set<String> keep) async {
    final d = await _dir('files');
    if (!await d.exists()) return;
    await for (final f in d.list()) {
      final name = f.uri.pathSegments.last;
      if (!keep.contains(name)) await f.delete(recursive: true);
    }
  }

  Future<({int records, int files, int bytes})> usage() async {
    var records = 0, files = 0, bytes = 0;
    for (final sub in ['data', 'files']) {
      final d = await _dir(sub);
      if (!await d.exists()) continue;
      await for (final f in d.list()) {
        if (f is! File) continue;
        bytes += await f.length();
        sub == 'data' ? records++ : files++;
      }
    }
    return (records: records, files: files, bytes: bytes);
  }

  // ── Switches and ownership ─────────────────────────────────────────────

  Future<void> setEnabled(bool on) async {
    await _prefs?.setBool(_kEnabled, on);
    if (!on) await clear();
  }

  Future<void> setKeepFiles(bool on) async {
    await _prefs?.setBool(_kFiles, on);
    if (!on) await removeFilesExcept(const {});
  }

  /// After the server confirms who is signed in and their plan. Not Pro, or a
  /// different person than the copy belongs to, removes the copy.
  Future<void> confirmPlan({required String userId, required bool isPro}) async {
    final p = _prefs;
    if (p == null) return;
    // Changes queued in another account are never sent for this one.
    await outbox.keepOnly(userId);
    if (!isPro || (owner != null && owner != userId)) await clear();
    if (isPro) {
      await p.setString(_kOwner, userId);
      await p.setString(_kVerified, DateTime.now().toIso8601String());
    }
  }

  Future<void> markSynced() async => _prefs?.setString(_kSynced, DateTime.now().toIso8601String());

  /// Deletes the copy and who it belonged to. The switch itself stays as set.
  Future<void> clear() async {
    await _prefs?.remove(_kOwner);
    await _prefs?.remove(_kVerified);
    await _prefs?.remove(_kSynced);
    _servedFromCopy.clear();
    showingSavedCopy.value = null;
    try {
      final d = Directory('${(await _baseDir()).path}/offline');
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }
}

final offlineStoreProvider = Provider<OfflineStore>((ref) {
  SharedPreferences? prefs;
  try {
    prefs = ref.watch(sharedPrefsProvider);
  } catch (_) {
    prefs = null; // Tests without preferences: offline access stays off.
  }
  return OfflineStore(prefs);
});
