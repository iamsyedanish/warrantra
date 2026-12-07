import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A photo or PDF shared to Warrantra from another app, copied into the
/// app's cache by Android (see ShareReceiver.kt).
class SharedFile {
  const SharedFile({required this.name, this.mime, this.size = -1, this.path, this.unreadable = false});
  final String name;
  final String? mime;
  final int size;

  /// Null when Android didn't copy it (too big, or the other app wouldn't let us read it).
  final String? path;
  final bool unreadable;

  factory SharedFile.fromMap(Map<Object?, Object?> m) => SharedFile(
        name: (m['name'] as String?) ?? 'Shared file',
        mime: m['mime'] as String?,
        size: (m['size'] as num?)?.toInt() ?? -1,
        path: m['path'] as String?,
        unreadable: m['unreadable'] == true,
      );
}

class ShareBatch {
  const ShareBatch(this.files, {this.skipped = 0});
  final List<SharedFile> files;

  /// Files over the 10-file limit, left out.
  final int skipped;
  bool get isEmpty => files.isEmpty && skipped == 0;
}

/// Files shared to Warrantra, waiting to be added. Android keeps them until the
/// app takes them, so a share that arrives while signed out waits for sign-in.
class ShareInbox {
  ShareInbox._();
  static ShareInbox instance = ShareInbox._();

  @visibleForTesting
  ShareInbox.forTest(this._channel) : _test = true;
  bool _test = false;

  MethodChannel _channel = const MethodChannel('warrantra/share');
  bool _listening = false;

  /// Ticks whenever Android has new shared files ready.
  final arrivals = ValueNotifier<int>(0);

  bool get supported => _test || (!kIsWeb && Platform.isAndroid);

  void listen() {
    if (_listening || !supported) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') arrivals.value++;
    });
  }

  /// How many shared files are waiting (or still being copied).
  Future<int> pending() async {
    if (!supported) return 0;
    try {
      return await _channel.invokeMethod<int>('pending') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Takes the waiting files; Android forgets them.
  Future<ShareBatch> take() async {
    if (!supported) return const ShareBatch([]);
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('take');
      final files = [for (final f in (r?['files'] as List?) ?? const []) SharedFile.fromMap(f as Map<Object?, Object?>)];
      return ShareBatch(files, skipped: (r?['skipped'] as num?)?.toInt() ?? 0);
    } catch (e) {
      debugPrint('share take failed: $e');
      return const ShareBatch([]);
    }
  }
}
