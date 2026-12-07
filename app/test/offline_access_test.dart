// Pro offline access: answers are saved while online and used when the
// server can't be reached; nothing is saved or served for Free accounts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:warrantra/core/errors/failure.dart';
import 'package:warrantra/core/network/api_client.dart';
import 'package:warrantra/core/offline/offline_store.dart';
import 'package:warrantra/core/offline/outbox.dart';
import 'package:warrantra/core/storage/secure_store.dart';

/// Answers like the API while [online], fails like a dropped connection otherwise.
class _FakeServer implements HttpClientAdapter {
  bool online = true;
  int calls = 0;
  final writes = <String>[];
  int? conflictOn; // answer 409 to the nth write
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls++;
    if (!online) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    if (o.method != 'GET') {
      writes.add('${o.method} ${o.path} ${o.headers['If-Match'] ?? ''}'.trim());
      if (conflictOn == writes.length) {
        return ResponseBody.fromString(jsonEncode({'error': {'code': 'version_conflict', 'message': 'changed'}}), 409, headers: {
          Headers.contentTypeHeader: ['application/json'],
        });
      }
    }
    final data = switch (o.path) {
      '/items' => [
          {'id': 'a', 'name': 'Washer', 'q': o.queryParameters['q']},
        ],
      '/me' => {'id': 'u1', 'plan': 'pro'},
      '/items/a' => {'id': 'a', 'name': 'Washer', 'version': 3, 'coverage': {'warranties': [{'id': 'w1', 'months': 12, 'version': 1}]}},
      '/attachments/x/url' => {'url': 'https://signed'},
      _ => {'ok': true},
    };
    return ResponseBody.fromString(jsonEncode({'data': data}), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tmp;
  late OfflineStore store;
  late _FakeServer server;
  late ApiClient api;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('offline_test');
    store = OfflineStore(await SharedPreferences.getInstance(), baseDir: () async => tmp);
    server = _FakeServer();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.test/v1'))..httpClientAdapter = server;
    api = ApiClient(SecureStore(), dio: dio, offline: store);
  });

  tearDown(() async {
    // A test's last request may still be saving in the background; deleting
    // the folder under it fails with "Directory not empty".
    await store.settled;
    await tmp.delete(recursive: true);
  });

  // Waits for the background saves themselves, not a guessed delay.
  Future<void> settle() => store.settled;

  test('Free accounts: nothing is saved, offline stays an error', () async {
    await store.setEnabled(true);
    await store.confirmPlan(userId: 'u1', isPro: false);
    await api.get<List<dynamic>>('/items');
    await settle();
    server.online = false;
    await expectLater(() => api.get<List<dynamic>>('/items'), throwsA(isA<Failure>().having((f) => f.isOffline, 'offline', true)));
    expect((await store.usage()).records, 0);
  });

  test('Pro with the switch on: the saved copy answers offline', () async {
    await store.setEnabled(true);
    await store.confirmPlan(userId: 'u1', isPro: true);
    final live = await api.get<List<dynamic>>('/items', query: {'sort': 'name'});
    await settle();
    server.online = false;
    final copy = await api.get<List<dynamic>>('/items', query: {'sort': 'name'});
    expect(copy, live);
    expect(store.showingSavedCopy.value, isNotNull);
    expect(store.wasServedFromCopy('/items?sort=name'), isTrue);
    // A different search was never saved, so it's still an error.
    await expectLater(() => api.get<List<dynamic>>('/items', query: {'q': 'tv'}), throwsA(isA<Failure>()));
    // Back online: the bar goes away.
    server.online = true;
    await api.get<List<dynamic>>('/items', query: {'sort': 'name'});
    expect(store.showingSavedCopy.value, isNull);
  });

  test('Pro with the switch off: nothing is saved', () async {
    await store.confirmPlan(userId: 'u1', isPro: true);
    await api.get<dynamic>('/me');
    await settle();
    expect((await store.usage()).records, 0);
  });

  test('short-lived links are never saved', () async {
    await store.setEnabled(true);
    await store.confirmPlan(userId: 'u1', isPro: true);
    await api.get<Json>('/attachments/x/url');
    await settle();
    server.online = false;
    await expectLater(() => api.get<Json>('/attachments/x/url'), throwsA(isA<Failure>()));
  });

  test('losing Pro, another account or turning it off removes the copy', () async {
    await store.setEnabled(true);
    await store.confirmPlan(userId: 'u1', isPro: true);
    await api.get<dynamic>('/me');
    await settle();
    expect((await store.usage()).records, 1);

    await store.confirmPlan(userId: 'u2', isPro: true);
    expect((await store.usage()).records, 0, reason: 'switching account');

    await api.get<dynamic>('/me');
    await settle();
    await store.confirmPlan(userId: 'u2', isPro: false);
    expect((await store.usage()).records, 0, reason: 'Pro ended');
    expect(store.active, isFalse);

    await store.confirmPlan(userId: 'u2', isPro: true);
    await api.get<dynamic>('/me');
    await settle();
    await store.setEnabled(false);
    expect((await store.usage()).records, 0, reason: 'switched off');
  });

  test('saved files are found and pruned', () async {
    await store.setEnabled(true);
    await store.confirmPlan(userId: 'u1', isPro: true);
    await (await store.fileTarget('doc1')).writeAsString('pdf');
    await (await store.fileTarget('doc2')).writeAsString('pdf');
    expect(await store.savedFile('doc1'), isNotNull);
    await store.removeFilesExcept({'doc2'});
    expect(await store.savedFile('doc1'), isNull);
    expect(await store.savedFile('doc2'), isNotNull);
    await store.setKeepFiles(false);
    expect(await store.savedFile('doc2'), isNull);
  });

  group('changes made offline (phase 2)', () {
    Future<void> proOn() async {
      await store.setEnabled(true);
      await store.confirmPlan(userId: 'u1', isPro: true);
    }

    test('an allowed edit is kept, shown on saved screens and sent later in order', () async {
      await proOn();
      await api.get<Json>('/items/a');
      await settle();
      server.online = false;
      await api.patch<Json>('/items/a', body: {'name': 'Big washer'}, ifMatchVersion: 3);
      await api.patch<dynamic>('/warranties/w1', body: {'months': 24}, ifMatchVersion: 1);
      expect(store.outbox.pending, 2);
      expect(store.showingSavedCopy.value, isNotNull);
      // The saved item shows the new name and coverage, versions moved on.
      final copy = await api.get<Json>('/items/a');
      expect(copy['name'], 'Big washer');
      expect(copy['version'], 4);
      expect(((copy['coverage'] as Map)['warranties'] as List).first['months'], 24);
      // A second offline edit of the same item uses the moved-on version.
      await api.patch<Json>('/items/a', body: {'brand': 'Bosch'}, ifMatchVersion: copy['version'] as int);

      server.online = true;
      for (final e in store.outbox.entries.value.toList()) {
        await api.replay(e);
        await store.outbox.remove(e.id);
      }
      expect(server.writes, ['PATCH /items/a "3"', 'PATCH /warranties/w1 "1"', 'PATCH /items/a "4"']);
      expect(store.outbox.pending, 0);
    });

    test('deleting, uploads and new purchases still need a connection', () async {
      await proOn();
      server.online = false;
      await expectLater(() => api.delete<dynamic>('/items/a'), throwsA(isA<Failure>()));
      await expectLater(() => api.post<Json>('/items', body: {'name': 'x'}, idempotencyKey: 'k12345678'), throwsA(isA<Failure>()));
      await expectLater(() => api.post<Json>('/attachments', body: {}), throwsA(isA<Failure>()));
      expect(store.outbox.pending, 0);
    });

    test('without Pro offline access nothing is kept', () async {
      await store.confirmPlan(userId: 'u1', isPro: false);
      await store.setEnabled(true);
      server.online = false;
      await expectLater(() => api.patch<Json>('/items/a', body: {'name': 'x'}), throwsA(isA<Failure>()));
      expect(store.outbox.pending, 0);
    });

    test('a refused change reports the server reason and is not retried blindly', () async {
      await proOn();
      server.online = false;
      await api.patch<Json>('/items/a', body: {'name': 'x'}, ifMatchVersion: 1);
      server.online = true;
      server.conflictOn = 1;
      final e = store.outbox.entries.value.single;
      await expectLater(() => api.replay(e), throwsA(isA<Failure>().having((f) => f.code, 'code', 'version_conflict')));
    });

    test('changes from another account are never sent', () async {
      await proOn();
      server.online = false;
      await api.patch<Json>('/items/a', body: {'name': 'x'});
      expect(store.outbox.entries.value.single.owner, 'u1');
      await store.confirmPlan(userId: 'u2', isPro: true);
      expect(store.outbox.entries.value, isEmpty);
    });

    test('labels read like a person wrote them', () {
      expect(Outbox.labelFor('POST', '/maintenance-tasks', {'title': 'Descale'}), 'Add maintenance task: Descale');
      expect(Outbox.labelFor('POST', '/items/a/return-windows', {}), 'Add return window');
      expect(Outbox.labelFor('PATCH', '/items/a', {'name': 'Washer'}), 'Edit item: Washer');
      expect(Outbox.allows('DELETE', '/items/a'), isFalse);
      expect(Outbox.allows('POST', '/payment-cards'), isTrue);
    });
  });
}
