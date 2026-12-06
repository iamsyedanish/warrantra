import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../core/errors/failure.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/text.dart';
import '../../../core/network/api_client.dart';
import '../../../core/router/app_router.dart';
import '../../../core/share/share_inbox.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/format.dart' show fmtBytes;
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/loaders.dart';
import '../../../core/widgets/scaffold.dart';
import '../../account/domain/account.dart';
import '../../account/presentation/account_providers.dart';
import 'add_sheet.dart';
import 'capture_providers.dart';
import 'upload_flow.dart';

/// A shared file Warrantra can't add, and why.
typedef ShareProblem = ({String name, String reason});

/// Shared files read into memory (and their cached copies removed), split into
/// those Warrantra can store and those it can't.
Future<(List<PickedFile>, List<ShareProblem>)> readShared(ShareBatch batch) async {
  final ok = <PickedFile>[];
  final problems = <ShareProblem>[];
  for (final s in batch.files) {
    final path = s.path;
    if (path == null) {
      problems.add((name: s.name, reason: s.unreadable ? "The app it came from didn't let Warrantra read it." : 'Larger than 10 MB.'));
      continue;
    }
    final file = File(path);
    try {
      final bytes = await file.readAsBytes();
      // Prefer the extension: some apps send "application/octet-stream".
      final mime = mimeFor(s.name) ?? (s.mime == 'image/jpg' ? 'image/jpeg' : s.mime) ?? '';
      final name = mimeFor(s.name) == null && mime.isNotEmpty ? _withExtension(s.name, mime) : s.name;
      ok.add(validatePicked(PickedFile(bytes, name, mime)));
    } on Failure catch (e) {
      problems.add((name: s.name, reason: e.code == 'file_too_large' ? 'Larger than 10 MB.' : 'Not a photo or PDF Warrantra can store.'));
    } catch (_) {
      problems.add((name: s.name, reason: "Couldn't be read."));
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }
  if (batch.skipped > 0) problems.add((name: tr('{0} more').replaceAll('{0}', '${batch.skipped}'), reason: 'Up to 10 files at a time.'));
  return (ok, problems);
}

String _withExtension(String name, String mime) {
  final ext = switch (mime) {
    'image/jpeg' => '.jpg',
    'image/png' => '.png',
    'image/webp' => '.webp',
    'image/heic' => '.heic',
    'image/heif' => '.heif',
    'application/pdf' => '.pdf',
    _ => '',
  };
  return name.contains('.') ? name : '$name$ext';
}

/// Takes what was shared to Warrantra and offers to add it.
Future<void> handleShareBatch(BuildContext context, ProviderContainer container, ShareBatch batch) async {
  if (batch.isEmpty) return;
  final (files, problems) = await readShared(batch);
  if (!context.mounted) return;
  if (files.isEmpty) {
    await showWSheet<void>(context, builder: (ctx) => _ProblemsSheet(problems: problems));
    return;
  }
  if (files.length == 1) {
    await _single(context, container, files.single, problems);
  } else {
    await _many(context, container, files, problems);
  }
}

enum _Choice { ai, manual, draft }

Future<void> _single(BuildContext context, ProviderContainer container, PickedFile f, List<ShareProblem> problems) async {
  final choice = await showWSheet<_Choice>(context, builder: (ctx) => SharedFileSheet(file: f, problems: problems));
  if (choice == null || !context.mounted) return;
  Me? me;
  try {
    me = await container.read(meProvider.future);
  } catch (_) {}
  if (!context.mounted) return;
  switch (choice) {
    case _Choice.draft:
      await _saveDrafts(context, container, [f], autoScan: 0);
    case _Choice.manual:
      final up = await uploadPicked(context, container, f);
      final nav = rootNavigatorKey.currentContext ?? context;
      if (up != null && nav.mounted) nav.push('/capture/manual?attachment=${up.attachmentId}');
    case _Choice.ai:
      if (me != null && !me.profile.aiConsent) {
        context.push('/capture/ai-consent?mode=upload', extra: f);
      } else if (me != null && (me.profile.aiSuspended || me.usage.aiLeft <= 0)) {
        final up = await uploadPicked(context, container, f);
        final nav = rootNavigatorKey.currentContext ?? context;
        if (up != null && nav.mounted) nav.push('/capture/ai-limit?attachment=${up.attachmentId}');
      } else {
        await pickUploadAndScan(context, container, CaptureMode.upload, aiAllowed: true, file: f);
      }
  }
}

Future<void> _many(BuildContext context, ProviderContainer container, List<PickedFile> files, List<ShareProblem> problems) async {
  final ok = await showWSheet<bool>(context, builder: (ctx) => SharedFilesSheet(files: files, problems: problems));
  if (ok != true || !context.mounted) return;
  Me? me;
  try {
    me = await container.read(meProvider.future);
  } catch (_) {}
  if (!context.mounted) return;
  final reads = me != null && me.profile.aiConsent && !me.profile.aiSuspended ? me.usage.aiLeft : 0;
  await _saveDrafts(context, container, files, autoScan: reads);
}

/// Uploads each file into its own draft (Settings › Drafts to review). The
/// first [autoScan] are read by AI straight away.
Future<void> _saveDrafts(BuildContext context, ProviderContainer container, List<PickedFile> files, {required int autoScan}) async {
  final repo = container.read(captureRepositoryProvider);
  final close = showBusyDialog(
    context,
    title: 'Saving to Drafts',
    subtitle: files.length == 1 ? 'Encrypted on the way to your private Vault.' : tr('{0} files').replaceAll('{0}', '${files.length}'),
    icon: PhosphorIconsFill.lockKey,
  );
  var saved = 0;
  Object? lastError;
  for (final (i, f) in files.indexed) {
    try {
      final up = await repo.upload(bytes: f.bytes, filename: f.name, mime: f.mime, fileType: 'receipt', idempotencyKey: ApiClient.newIdempotencyKey());
      final heic = f.mime == 'image/heic' || f.mime == 'image/heif';
      await repo.createDraft(source: 'share_extension', attachmentIds: [up.attachmentId], title: f.name, autoScan: i < autoScan && !heic);
      saved++;
    } catch (e) {
      lastError = e;
    }
  }
  close();
  container.invalidate(captureDraftsProvider);
  final nav = rootNavigatorKey.currentContext ?? context;
  if (!nav.mounted) return;
  if (saved == 0) {
    showUploadIssue(nav, lastError ?? Failure.unknown);
    return;
  }
  final failed = files.length - saved;
  showToast(
    nav,
    failed > 0
        ? tr("Saved {0} to Drafts. {1} couldn't be uploaded.").replaceAll('{0}', '$saved').replaceAll('{1}', '$failed')
        : saved == 1
            ? 'Saved to Drafts.'
            : tr('Saved {0} to Drafts.').replaceAll('{0}', '$saved'),
    actionLabel: tr('View'),
    onAction: () => nav.push('/drafts'),
  );
}

/// One shared photo or PDF: read it with AI, type it in, or keep it for later.
class SharedFileSheet extends ConsumerWidget {
  const SharedFileSheet({super.key, required this.file, this.problems = const []});
  final PickedFile file;
  final List<ShareProblem> problems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.w;
    final me = ref.watch(meProvider).value;
    final paused = me?.usage.additionsPaused ?? false;
    final consent = me?.profile.aiConsent ?? true;
    final reads = me?.usage.aiLeft;
    final noReads = me != null && consent && (me.profile.aiSuspended || (reads ?? 1) <= 0);
    final isImage = file.mime.startsWith('image/') && file.mime != 'image/heic' && file.mime != 'image/heif';
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Add this purchase?', style: context.t.titleLarge),
      const SizedBox(height: 4),
      Text('Shared with Warrantra. Nothing is saved to your items until you check it.', style: TextStyle(fontSize: 13.5, color: c.textMuted)),
      const SizedBox(height: 14),
      ClipRRect(
        borderRadius: BorderRadius.circular(WRadius.md),
        child: Container(
          height: 180,
          color: c.surface,
          child: isImage
              ? Image.memory(file.bytes, fit: BoxFit.contain, semanticLabel: file.name, errorBuilder: (_, _, _) => _FileName(file: file))
              : _FileName(file: file),
        ),
      ),
      if (isImage) ...[
        const SizedBox(height: 6),
        Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
      ],
      if (problems.isNotEmpty) ...[const SizedBox(height: 10), _ProblemList(problems: problems)],
      const SizedBox(height: 14),
      if (paused && me != null) ...[
        WNote(tr("You've reached {0} items on Free. Keep the file in Drafts and add it when you have room, or upgrade.").replaceAll('{0}', '${me.usage.itemsLimit}'), icon: PhosphorIconsRegular.lockSimple),
        const SizedBox(height: 12),
        WButton('Save to Drafts', icon: PhosphorIconsRegular.tray, onPressed: () => Navigator.pop(context, _Choice.draft)),
        const SizedBox(height: 8),
        WButton.secondary('See Pro', onPressed: () {
          Navigator.pop(context);
          context.push('/settings/paywall');
        }),
      ] else ...[
        if (!noReads)
          WButton(
            consent && reads != null ? tr('Read it with AI · {0} left').replaceAll('{0}', '$reads') : 'Read it with AI',
            icon: PhosphorIconsRegular.sparkle,
            onPressed: () => Navigator.pop(context, _Choice.ai),
          )
        else ...[
          WNote(me.profile.aiSuspended ? 'AI reading is paused on your account. You can still type it in.' : 'No AI reads left this month. You can still type it in.'),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 8),
        (noReads ? WButton.new : WButton.secondary)('Type it in myself', icon: PhosphorIconsRegular.pencilSimpleLine, onPressed: () => Navigator.pop(context, _Choice.manual)),
        const SizedBox(height: 4),
        Center(child: WButton.ghost('Save to Drafts for later', icon: PhosphorIconsRegular.tray, onPressed: () => Navigator.pop(context, _Choice.draft))),
      ],
    ]);
  }
}

/// Several shared files: each becomes a draft to check later.
class SharedFilesSheet extends ConsumerWidget {
  const SharedFilesSheet({super.key, required this.files, this.problems = const []});
  final List<PickedFile> files;
  final List<ShareProblem> problems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.w;
    final me = ref.watch(meProvider).value;
    final reads = me != null && me.profile.aiConsent && !me.profile.aiSuspended ? me.usage.aiLeft : 0;
    final n = files.length;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Add {0} files?').replaceAll('{0}', '$n'), style: context.t.titleLarge),
      const SizedBox(height: 4),
      Text('Each one becomes a draft. Check them in Drafts to review and save them as purchases.', style: TextStyle(fontSize: 13.5, height: 1.4, color: c.textMuted)),
      const SizedBox(height: 12),
      WGroup(children: [
        for (final f in files)
          WListRow(
            icon: f.mime == 'application/pdf' ? PhosphorIconsRegular.filePdf : PhosphorIconsRegular.image,
            title: f.name,
            subtitle: fmtBytes(f.bytes.length),
            caret: false,
          ),
      ]),
      if (problems.isNotEmpty) ...[const SizedBox(height: 10), _ProblemList(problems: problems)],
      const SizedBox(height: 12),
      if (reads > 0)
        WNote(
          reads >= n
              ? tr('AI reads each one now, using {0} of your {1} remaining AI reads.').replaceAll('{0}', '$n').replaceAll('{1}', '$reads')
              : tr('AI reads the first {0} now. Read the rest from Drafts later.').replaceAll('{0}', '$reads'),
          icon: PhosphorIconsRegular.sparkle,
          emphasis: true,
        ),
      const SizedBox(height: 14),
      WButton(tr('Save {0} to Drafts').replaceAll('{0}', '$n'), icon: PhosphorIconsRegular.tray, onPressed: () => Navigator.pop(context, true)),
      const SizedBox(height: 6),
      Center(child: WButton.ghost('Cancel', onPressed: () => Navigator.pop(context, false))),
    ]);
  }
}

class _FileName extends StatelessWidget {
  const _FileName({required this.file});
  final PickedFile file;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(file.mime == 'application/pdf' ? PhosphorIconsRegular.filePdf : PhosphorIconsRegular.image, size: 40, color: c.accent),
          const SizedBox(height: 6),
          Text(file.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text)),
          Text(fmtBytes(file.bytes.length), style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
        ]),
      ),
    );
  }
}

class _ProblemList extends StatelessWidget {
  const _ProblemList({required this.problems});
  final List<ShareProblem> problems;
  @override
  Widget build(BuildContext context) {
    final head = problems.length == 1 ? "1 file can't be added:" : tr("{0} files can't be added:").replaceAll('{0}', '${problems.length}');
    return WNote('${tr(head)}\n${problems.map((p) => '• ${p.name}: ${tr(p.reason)}').join('\n')}', icon: PhosphorIconsRegular.warningCircle);
  }
}

class _ProblemsSheet extends StatelessWidget {
  const _ProblemsSheet({required this.problems});
  final List<ShareProblem> problems;
  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(problems.length == 1 ? "This file can't be added" : "These files can't be added", style: context.t.titleLarge),
      const SizedBox(height: 6),
      Text('Warrantra stores photos (JPEG, PNG, WebP, HEIC) and PDFs up to 10 MB each.', style: TextStyle(fontSize: 13.5, height: 1.4, color: context.w.textMuted)),
      const SizedBox(height: 12),
      _ProblemList(problems: problems),
      const SizedBox(height: 14),
      WButton('OK', onPressed: () => Navigator.pop(context)),
    ]);
  }
}

/// On the sign-in screen: files shared to Warrantra wait for sign-in.
class SharedWaitingNote extends StatefulWidget {
  const SharedWaitingNote({super.key});
  @override
  State<SharedWaitingNote> createState() => _SharedWaitingNoteState();
}

class _SharedWaitingNoteState extends State<SharedWaitingNote> {
  int _waiting = 0;

  @override
  void initState() {
    super.initState();
    ShareInbox.instance.arrivals.addListener(_check);
    _check();
  }

  Future<void> _check() async {
    final n = await ShareInbox.instance.pending();
    if (mounted) setState(() => _waiting = n);
  }

  @override
  void dispose() {
    ShareInbox.instance.arrivals.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_waiting == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: WNote(
        _waiting == 1 ? 'Sign in to add the file you shared. It waits here until you do.' : tr('Sign in to add the {0} files you shared. They wait here until you do.').replaceAll('{0}', '$_waiting'),
        icon: PhosphorIconsRegular.tray,
        emphasis: true,
      ),
    );
  }
}
