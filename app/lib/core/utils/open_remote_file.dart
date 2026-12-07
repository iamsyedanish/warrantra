import 'dart:io';

import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Opens a file behind a short-lived link (a report, a claim pack, a document)
/// in the phone's own viewer. An in-app browser tab can't show a PDF: it stays
/// empty and downloads the file instead. With no viewer for the type, the
/// share sheet opens, so the file can still be saved or sent.
Future<void> openRemoteFile(String url, {required String fileName, String? mime = 'application/pdf'}) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/${safeFileName(fileName)}');
  await Dio().download(url, file.path);
  await openLocalFile(file, mime: mime);
}

/// Opens a file already on the phone, with the share sheet as the fallback.
/// Without a type, the viewer goes by the file's extension.
Future<void> openLocalFile(File file, {required String? mime}) async {
  final r = await OpenFilex.open(file.path, type: mime);
  if (r.type == ResultType.done) return;
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mime)]));
}

/// A file name without path separators or characters file systems refuse.
String safeFileName(String name) {
  final s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  return s.isEmpty || s == '.' || s == '..' ? 'document' : s;
}
