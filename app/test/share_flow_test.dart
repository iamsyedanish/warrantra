// "Share to Warrantra": files shared from other apps, from Android's hand-off
// to Drafts, the manual form or the AI read, and the sheets at every size the
// app supports in English, French and German.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/errors/failure.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/router/app_router.dart';
import 'package:warrantra/core/share/share_inbox.dart';
import 'package:warrantra/core/theme/app_theme.dart';
import 'package:warrantra/core/widgets/scaffold.dart';
import 'package:warrantra/features/capture/domain/capture.dart';
import 'package:warrantra/features/capture/presentation/capture_providers.dart';
import 'package:warrantra/features/capture/presentation/manual_screen.dart' show ManualEntryScreen;
import 'package:warrantra/features/capture/presentation/share_flow.dart';
import 'package:warrantra/features/capture/presentation/upload_flow.dart';
import 'package:warrantra/features/guide/guide_sheet.dart' show guideIntroSeenKey;

import 'screens_smoke_test.dart' show loadFont, openRoute;

// A real 1×1 PNG, so Image.memory decodes it.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
final _pdf = utf8.encode('%PDF-1.4\n%fake\n');

/// Records what the share flow sends to the API.
class FakeCapture implements CaptureRepository {
  final uploads = <String>[];
  final made = <(String, List<String>, bool)>[];
  var _n = 0;

  @override
  Future<UploadedFile> upload({required List<int> bytes, required String filename, required String mime, required String fileType, required String idempotencyKey}) async {
    uploads.add('$filename|$mime|$fileType');
    return UploadedFile(attachmentId: 'att${++_n}', state: 'ready', filename: filename, mime: mime);
  }

  @override
  Future<CaptureDraftSummary> createDraft({required String source, required List<String> attachmentIds, String? title, bool autoScan = false}) async {
    made.add((source, attachmentIds, autoScan));
    return CaptureDraftSummary(id: 'draft$_n', source: source, state: 'pending', attachmentIds: attachmentIds);
  }

  @override
  Future<List<CaptureDraftSummary>> drafts() async => const [];

  final scans = <String?>[];
  @override
  Future<ScanJob> startScan({String? attachmentId, String? ocrText, String feature = 'receipt_extraction', String? captureDraftId, required String idempotencyKey}) async {
    scans.add(attachmentId);
    throw const Failure('test_stop', 'Stopped by the test.');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late Directory _tmp;

/// Writes [bytes] where Android's ShareReceiver would have copied a shared file.
Map<String, Object?> _cached(String name, List<int> bytes, String? mime) {
  final f = File('${_tmp.path}/${DateTime.now().microsecondsSinceEpoch}-$name')..writeAsBytesSync(bytes);
  return {'name': name, 'mime': mime, 'size': bytes.length, 'path': f.path};
}

/// Stands in for Android: [batches] are handed out by "take", one per call.
List<Map<String, Object?>> _fakeAndroid(List<Map<String, Object?>> batches) {
  const channel = MethodChannel('warrantra/share-test');
  ShareInbox.instance = ShareInbox.forTest(channel);
  final taken = <Map<String, Object?>>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'pending') return batches.isEmpty ? 0 : (batches.first['files'] as List).length;
    if (call.method == 'take') {
      if (batches.isEmpty) return {'files': <Object?>[], 'skipped': 0};
      final b = batches.removeAt(0);
      taken.add(b);
      return b;
    }
    return null;
  });
  return taken;
}

Future<void> _settle(WidgetTester tester, [int n = 15]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Signed in on Home with [batches] waiting, as when Gmail or Photos opened the app.
Future<FakeCapture> _openShared(WidgetTester tester, List<Map<String, Object?>> batches,
    {Size size = const Size(1206, 2622), double textScale = 1, bool guideSeen = true}) async {
  final capture = FakeCapture();
  _fakeAndroid(batches);
  await tester.runAsync(() async {}); // let file I/O run for real
  await openRoute(tester, '/home', Brightness.light,
      size: size, textScale: textScale, overrides: [captureRepositoryProvider.overrideWithValue(capture)], prefs: {guideIntroSeenKey: guideSeen});
  // Reading the cached files is real I/O.
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _settle(tester, 6); // the sheet slides in
  return capture;
}

void main() {
  setUpAll(() async {
    await loadFont('Inter', 'assets/fonts/Inter.ttf');
    for (final (f, a) in [('Regular', 'Phosphor.ttf'), ('Fill', 'Phosphor-Fill.ttf'), ('Bold', 'Phosphor-Bold.ttf')]) {
      await loadFont('packages/phosphor_flutter/Phosphor$f', 'packages/phosphor_flutter/lib/fonts/$a');
    }
  });
  setUp(() => _tmp = Directory.systemTemp.createTempSync('shared'));
  tearDown(() {
    L10n.lang = AppLang.en;
    if (_tmp.existsSync()) _tmp.deleteSync(recursive: true);
  });

  group('reading what Android handed over', () {
    test('keeps photos and PDFs, explains the rest, and removes the cached copies', () async {
      final ok1 = _cached('receipt.jpg', _png, 'image/jpeg');
      final ok2 = _cached('Order 1234', _pdf, 'application/pdf'); // no extension: added from the type
      final odd = _cached('notes.txt', utf8.encode('hello'), 'text/plain');
      final (files, problems) = await readShared(ShareBatch([
        SharedFile.fromMap(ok1),
        SharedFile.fromMap(ok2),
        SharedFile.fromMap(odd),
        const SharedFile(name: 'huge.pdf', mime: 'application/pdf', size: 20 << 20),
        const SharedFile(name: 'locked.jpg', mime: 'image/jpeg', unreadable: true),
      ], skipped: 3));
      expect(files.map((f) => '${f.name}|${f.mime}'), ['receipt.jpg|image/jpeg', 'Order 1234.pdf|application/pdf']);
      expect(problems.map((p) => p.name), ['notes.txt', 'huge.pdf', 'locked.jpg', '3 more']);
      expect(problems[1].reason, 'Larger than 10 MB.');
      expect(problems[2].reason, contains("didn't let Warrantra read it"));
      expect(File(ok1['path']! as String).existsSync(), isFalse);
      expect(File(odd['path']! as String).existsSync(), isFalse);
    });

    test('a JPEG sent as "image/jpg" or with no type at all is still a JPEG', () async {
      final (files, _) = await readShared(ShareBatch([
        SharedFile.fromMap(_cached('a.jpeg', _png, null)),
        SharedFile.fromMap(_cached('b', _png, 'image/jpg')),
      ]));
      expect(files.map((f) => '${f.name}|${f.mime}'), ['a.jpeg|image/jpeg', 'b.jpg|image/jpeg']);
    });

    test('the inbox parses what Android sends', () async {
      final taken = _fakeAndroid([
        {'files': [{'name': 'x.pdf', 'mime': 'application/pdf', 'size': 10, 'path': '/c/x.pdf'}], 'skipped': 2},
      ]);
      final b = await ShareInbox.instance.take();
      expect(b.files.single.name, 'x.pdf');
      expect(b.files.single.path, '/c/x.pdf');
      expect(b.skipped, 2);
      expect(taken, hasLength(1));
      expect((await ShareInbox.instance.take()).isEmpty, isTrue);
    });
  });

  group('one shared file', () {
    testWidgets('opens "Add this purchase?" over Home; Save to Drafts keeps it for later', (tester) async {
      final capture = await _openShared(tester, [
        {'files': [_cached('IMG_2041.jpg', _png, 'image/jpeg')], 'skipped': 0},
      ]);
      expect(find.text('Add this purchase?'), findsOneWidget);
      expect(find.text('IMG_2041.jpg'), findsOneWidget);
      expect(find.text('Read it with AI · 2 left'), findsOneWidget);
      await tester.tap(find.text('Save to Drafts for later'));
      await _settle(tester);
      expect(capture.uploads, ['IMG_2041.jpg|image/jpeg|receipt']);
      expect(capture.made.single.$1, 'share_extension');
      expect(capture.made.single.$2, ['att1']);
      expect(capture.made.single.$3, isFalse);
      expect(find.text('Saved to Drafts.'), findsOneWidget);
    });

    testWidgets('Type it in myself stores the file and opens the form with it attached', (tester) async {
      final capture = await _openShared(tester, [
        {'files': [_cached('invoice.pdf', _pdf, 'application/pdf')], 'skipped': 0},
      ]);
      expect(find.text('invoice.pdf'), findsOneWidget); // PDFs show their name, not a preview
      await tester.tap(find.text('Type it in myself'));
      await _settle(tester);
      expect(capture.uploads, ['invoice.pdf|application/pdf|receipt']);
      expect(find.byType(ManualEntryScreen), findsOneWidget);
      expect(tester.widget<ManualEntryScreen>(find.byType(ManualEntryScreen)).attachmentId, 'att1');
    });

    testWidgets('Read it with AI goes straight to the AI read, with no file picker', (tester) async {
      final capture = await _openShared(tester, [
        {'files': [_cached('receipt.png', _png, 'image/png')], 'skipped': 0},
      ]);
      await tester.tap(find.text('Read it with AI · 2 left'));
      await _settle(tester, 5);
        // The scan screen uploaded the shared file and asked for the AI read.
      expect(capture.uploads, ['receipt.png|image/png|receipt']);
      expect(capture.scans, ['att1']);
      expect(find.text('Upload'), findsNothing, reason: 'no "choose from photos / files" sheet');
    });

    testWidgets('a file Warrantra can\'t store says why, and nothing is uploaded', (tester) async {
      final capture = await _openShared(tester, [
        {
          'files': [_cached('notes.txt', utf8.encode('hi'), 'text/plain'), {'name': 'video.mp4', 'mime': 'video/mp4', 'size': 50 << 20, 'path': null}],
          'skipped': 0,
        },
      ]);
      expect(find.text("These files can't be added"), findsOneWidget);
      expect(find.textContaining('notes.txt: Not a photo or PDF'), findsOneWidget);
      expect(find.textContaining('video.mp4: Larger than 10 MB.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await _settle(tester, 5);
      expect(capture.uploads, isEmpty);
    });
  });

  testWidgets('several files become drafts, read by AI while reads last', (tester) async {
    final capture = await _openShared(tester, [
      {
        'files': [
          _cached('a.jpg', _png, 'image/jpeg'),
          _cached('b.pdf', _pdf, 'application/pdf'),
          _cached('c.png', _png, 'image/png'),
          _cached('d.txt', utf8.encode('x'), 'text/plain'),
        ],
        'skipped': 0,
      },
    ]);
    expect(find.text('Add 3 files?'), findsOneWidget);
    expect(find.textContaining("1 file can't be added"), findsOneWidget);
    expect(find.text('AI reads the first 2 now. Read the rest from Drafts later.'), findsOneWidget);
    await tester.tap(find.text('Save 3 to Drafts'));
    await _settle(tester);
    expect(capture.uploads, hasLength(3));
    expect(capture.made.map((d) => d.$3), [true, true, false], reason: 'demo account has 2 AI reads left');
    expect(capture.made.every((d) => d.$1 == 'share_extension'), isTrue);
    expect(find.text('Saved 3 to Drafts.'), findsOneWidget);
  });

  testWidgets('a first start opened by a share leaves Pip\'s welcome for later', (tester) async {
    // Pip used to say hello on top of the AI consent / form the share opened.
    await _openShared(tester, [
      {'files': [_cached('invoice.pdf', _pdf, 'application/pdf')], 'skipped': 0},
    ], guideSeen: false);
    await tester.tap(find.text('Type it in myself'));
    await _settle(tester, 30); // well past Pip's 700 ms wait
    expect(find.byType(ManualEntryScreen), findsOneWidget);
    expect(find.textContaining('I’m Pip'), findsNothing);
  });

  testWidgets('a share that arrives while the app is open is offered too', (tester) async {
    final batches = <Map<String, Object?>>[];
    final capture = await _openShared(tester, batches);
    expect(find.text('Add this purchase?'), findsNothing);
    batches.add({'files': [_cached('later.jpg', _png, 'image/jpeg')], 'skipped': 0});
    ShareInbox.instance.arrivals.value++;
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Add this purchase?'), findsOneWidget);
    expect(capture.uploads, isEmpty);
  });

  testWidgets('signed out, the sign-in screen says the shared file is waiting', (tester) async {
    _fakeAndroid([
      {'files': [_cached('r.jpg', _png, 'image/jpeg')], 'skipped': 0},
    ]);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const Scaffold(body: SharedWaitingNote())));
    await _settle(tester, 3);
    expect(find.text('Sign in to add the file you shared. It waits here until you do.'), findsOneWidget);
  });

  const sizes = <String, Size>{
    'phone': Size(1206, 2622),
    'small phone': Size(960, 2000),
    'phone landscape': Size(2622, 1206),
    'tablet portrait': Size(2400, 3840),
    'tablet landscape': Size(3840, 2400),
  };
  final sheets = <String, Widget Function()>{
    'one photo': () => SharedFileSheet(file: PickedFile(_png, 'Kassenbon Mediamarkt 2026-12-06 Bestellung 99812.jpg', 'image/jpeg')),
    'one PDF, with a skipped file': () => SharedFileSheet(
          file: PickedFile(_pdf, 'Rechnung-2026-12-06.pdf', 'application/pdf'),
          problems: const [(name: 'video.mp4', reason: 'Larger than 10 MB.')],
        ),
    'several': () => SharedFilesSheet(
          files: [for (var i = 1; i <= 6; i++) PickedFile(i.isEven ? _pdf : _png, 'Facture commande numéro $i.${i.isEven ? 'pdf' : 'jpg'}', i.isEven ? 'application/pdf' : 'image/jpeg')],
          problems: const [(name: 'notes.txt', reason: 'Not a photo or PDF Warrantra can store.'), (name: '4 more', reason: 'Up to 10 files at a time.')],
        ),
  };
  for (final lang in AppLang.values) {
    for (final (scale, scaleLabel) in [(1.0, ''), (1.35, ' large-text')]) {
      for (final s in sizes.entries) {
        for (final w in sheets.entries) {
          testWidgets('${w.key} · ${s.key}$scaleLabel · ${lang.code}', (tester) async {
            final errors = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.toString().split('\n').take(8).join('\n'));
            await openRoute(tester, '/settings', Brightness.light, textScale: scale, size: s.value, prefs: {guideIntroSeenKey: true});
            L10n.lang = lang;
            final ctx = rootNavigatorKey.currentContext!;
            showWSheet<void>(ctx, builder: (_) => w.value());
            await _settle(tester, 10);
            FlutterError.onError = previous;
            expect(errors, isEmpty, reason: errors.join('\n---\n'));
            expect(tester.takeException(), isNull);
            expect(find.byType(BottomSheet), findsOneWidget);
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 1));
          });
        }
      }
    }
  }
}
