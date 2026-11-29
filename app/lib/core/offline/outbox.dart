import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

/// One change made while offline, waiting to be sent.
class OutboxEntry {
  OutboxEntry({
    required this.id,
    required this.method,
    required this.path,
    this.body,
    this.ifMatchVersion,
    required this.idempotencyKey,
    required this.label,
    required this.at,
    this.owner,
    this.error,
  });

  final String id, method, path, idempotencyKey, label;

  /// The account the change was made in; never sent for anyone else.
  final String? owner;
  final Object? body;
  final int? ifMatchVersion;
  final DateTime at;

  /// Why the server refused it on the last try. Refused changes stay until
  /// the person discards them; nothing is dropped silently.
  final String? error;

  bool get failed => error != null;

  OutboxEntry withError(String? e) => OutboxEntry(
      id: id, method: method, path: path, body: body, ifMatchVersion: ifMatchVersion, idempotencyKey: idempotencyKey, label: label, at: at, owner: owner, error: e);

  Map<String, dynamic> toJson() => {
        'id': id, 'method': method, 'path': path, 'body': body, 'if_match': ifMatchVersion,
        'idempotency_key': idempotencyKey, 'label': label, 'at': at.toIso8601String(), 'owner': owner, 'error': error,
      };

  static OutboxEntry fromJson(Map<String, dynamic> j) => OutboxEntry(
        id: j['id'] as String,
        method: j['method'] as String,
        path: j['path'] as String,
        body: j['body'],
        ifMatchVersion: j['if_match'] as int?,
        idempotencyKey: j['idempotency_key'] as String,
        label: j['label'] as String,
        at: DateTime.parse(j['at'] as String),
        owner: j['owner'] as String?,
        error: j['error'] as String?,
      );
}

/// Pro offline changes (phase 2): edits and small additions made without a
/// connection are kept here, in order, and sent when the server is back.
///
/// Only everyday, reversible changes qualify (see [allows]). Deleting,
/// uploading, AI, purchases and account or household actions still need a
/// connection, because they can't be undone or need the server's answer.
class Outbox {
  Outbox(this._file);
  final Future<File> Function() _file;

  final entries = ValueNotifier<List<OutboxEntry>>(const []);
  bool _loaded = false;

  int get pending => entries.value.where((e) => !e.failed).length;
  int get failedCount => entries.value.where((e) => e.failed).length;

  static final _allowed = <(String, RegExp)>[
    ('PATCH', RegExp(r'^/items/[^/]+$')),
    ('PATCH', RegExp(r'^/(warranties|return-windows|registrations)/[^/]+$')),
    ('POST', RegExp(r'^/items/[^/]+/(warranties|return-windows|registrations)$')),
    ('POST', RegExp(r'^/maintenance-tasks$')),
    ('PATCH', RegExp(r'^/maintenance-tasks/[^/]+$')),
    ('POST', RegExp(r'^/maintenance-tasks/[^/]+/complete$')),
    ('POST', RegExp(r'^/service-records$')),
    ('POST', RegExp(r'^/payment-cards$')),
    ('PATCH', RegExp(r'^/payment-cards/[^/]+$')),
    ('PATCH', RegExp(r'^/claims/[^/]+$')),
    ('POST', RegExp(r'^/outcomes$')),
    ('PATCH', RegExp(r'^/me$')),
  ];

  static bool allows(String method, String path) => _allowed.any((a) => a.$1 == method && a.$2.hasMatch(path));

  /// A short, human description for the list of waiting changes.
  static String labelFor(String method, String path, Object? body) {
    final b = body is Map ? body : const {};
    String named(String base, String key) {
      final v = b[key];
      return v is String && v.trim().isNotEmpty ? '$base: ${v.trim()}' : base;
    }

    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    if (seg.first == 'items' && seg.length == 2) return named('Edit item', 'name');
    if (seg.first == 'items' && seg.length == 3) {
      return switch (seg[2]) { 'warranties' => 'Add coverage', 'return-windows' => 'Add return window', _ => 'Add registration reminder' };
    }
    if (seg.first == 'warranties') return 'Update coverage';
    if (seg.first == 'return-windows') return 'Update return window';
    if (seg.first == 'registrations') return 'Update registration';
    if (seg.first == 'maintenance-tasks') {
      if (seg.length == 1) return named('Add maintenance task', 'title');
      return seg.length == 3 ? 'Mark maintenance done' : 'Edit maintenance task';
    }
    if (seg.first == 'service-records') return 'Add service record';
    if (seg.first == 'payment-cards') return seg.length == 1 ? named('Add card', 'nickname') : 'Edit card';
    if (seg.first == 'claims') return 'Update claim';
    if (seg.first == 'outcomes') return 'Record outcome';
    if (seg.first == 'me') return 'Update settings';
    return 'Change';
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        entries.value = list.map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      }
    } catch (_) {
      // An unreadable queue is reported as empty rather than crashing.
    }
  }

  Future<void> _save() async {
    final f = await _file();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(entries.value.map((e) => e.toJson()).toList()), flush: true);
    await tmp.rename(f.path);
  }

  Future<OutboxEntry> add({required String method, required String path, Object? body, int? ifMatchVersion, String? idempotencyKey, String? owner}) async {
    await load();
    final e = OutboxEntry(
      id: const Uuid().v4(),
      method: method,
      path: path,
      body: body,
      ifMatchVersion: ifMatchVersion,
      idempotencyKey: idempotencyKey ?? const Uuid().v4(),
      label: labelFor(method, path, body),
      at: DateTime.now(),
      owner: owner,
    );
    entries.value = [...entries.value, e];
    await _save();
    return e;
  }

  Future<void> remove(String id) async {
    entries.value = entries.value.where((e) => e.id != id).toList();
    await _save();
  }

  Future<void> markFailed(String id, String reason) async {
    entries.value = [for (final e in entries.value) e.id == id ? e.withError(reason) : e];
    await _save();
  }

  /// Drops changes made in a different account than [owner].
  Future<void> keepOnly(String? owner) async {
    await load();
    final keep = entries.value.where((e) => e.owner == owner).toList();
    if (keep.length == entries.value.length) return;
    entries.value = keep;
    await _save();
  }

  Future<void> clear() async {
    entries.value = const [];
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
