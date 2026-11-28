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
import 'package:warrantra/core/storage/secure_store.dart';

/// Answers like the API while [online], fails like a dropped connection otherwise.
class _FakeServer implements HttpClientAdapter {
  bool online = true;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls++;
    if (!online) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    final data = switch (o.path) {
      '/items' => [
          {'id': 'a', 'name': 'Washer', 'q': o.queryParameters['q']},
        ],
      '/me' => {'id': 'u1', 'plan': 'pro'},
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

  tearDown(() => tmp.delete(recursive: true));

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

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
}
