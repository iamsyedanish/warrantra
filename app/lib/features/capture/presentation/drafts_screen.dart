import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../core/errors/failure.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/loaders.dart';
import '../../../core/widgets/scaffold.dart';
import '../domain/capture.dart';
import '../../account/presentation/account_providers.dart';
import '../../vault/presentation/vault_providers.dart';
import 'capture_providers.dart';
import '../../guide/guide_spotlight.dart';
import 'package:warrantra/core/l10n/text.dart';
import 'package:warrantra/core/l10n/l10n.dart';

/// Drafts from the share sheet, uploads and email forwards, waiting for review.
class DraftsScreen extends ConsumerStatefulWidget {
  const DraftsScreen({super.key, this.openId});

  /// A draft to open straight away (from a notification or the forwarding log).
  final String? openId;
  @override
  ConsumerState<DraftsScreen> createState() => _DraftsScreenState();
}

class _DraftsScreenState extends ConsumerState<DraftsScreen> {
  bool _opened = false;

  void _maybeOpen(List<CaptureDraftSummary> list) {
    if (_opened || widget.openId == null) return;
    final d = list.where((x) => x.id == widget.openId).firstOrNull;
    if (d == null) return;
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openDraft(context, ref, d);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final drafts = ref.watch(captureDraftsProvider);
    return WScreen(title: 'Drafts to review', children: [
      Text('Nothing here is saved to your items until you review it.', style: TextStyle(color: c.textMuted)),
      const SizedBox(height: 12),
      AsyncBody<List<CaptureDraftSummary>>(
        value: drafts,
        onRetry: () => ref.invalidate(captureDraftsProvider),
        data: (list) {
          final open = list.where((d) => d.state != 'discarded' && d.state != 'converted').toList();
          _maybeOpen(open);
          if (open.isEmpty) return const WEmpty(icon: PhosphorIconsRegular.tray, title: 'No drafts', message: 'Files you share to Warrantra or forward by email appear here.');
          return Column(children: [
            for (final (i, d) in open.indexed)
              GuideTarget(id: i == 0 ? 'drafts.first' : 'drafts.$i', child: WListRow(
                icon: d.source == 'email_forward' ? PhosphorIconsRegular.envelopeSimple : PhosphorIconsRegular.shareNetwork,
                title: d.title ?? 'Shared document',
                subtitle: '${d.source == 'email_forward' ? 'From email' : 'Shared'} · ${_draftState(d.state)} · ${fmtDateTime(d.createdAt)}',
                onTap: () => openDraft(context, ref, d),
                trailing: IconButton(
                  icon: const Icon(PhosphorIconsRegular.x, size: 18),
                  tooltip: tr('Discard draft'),
                  onPressed: () async {
                    final ok = await confirmDialog(context,
                        title: 'Discard this draft?',
                        message: "It won't be saved to your items. Its file stays in your Vault.",
                        confirm: 'Discard',
                        destructive: true);
                    if (!ok) return;
                    await ref.read(captureRepositoryProvider).discardDraft(d.id);
                    ref.invalidate(captureDraftsProvider);
                  },
                ),
              )),
          ]);
        },
      ),
    ]);
  }
}

/// Opens a draft the right way for where it is: review, progress or choices.
void openDraft(BuildContext context, WidgetRef ref, CaptureDraftSummary d) {
  final att = d.attachmentIds.isEmpty ? '' : '?attachment=${d.attachmentIds.first}';
  if (d.scanJobId != null && d.state == 'ready_for_review') {
    context.push('/capture/review/${d.scanJobId}$att');
  } else if (d.scanJobId != null && (d.state == 'processing' || d.state == 'pending')) {
    // Still being read: show its progress.
    context.push('/capture/scan/${d.scanJobId}$att');
  } else if (d.attachmentIds.isNotEmpty) {
    // Not read yet: show the file and let the person choose.
    showDraftChoices(context, ref, d);
  } else {
    context.push('/capture/manual');
  }
}

String _draftState(String s) => switch (s) {
      'pending' => 'Waiting to be read',
      'processing' => 'Reading…',
      'ready_for_review' => 'Ready to review',
      'confirmed' => 'Saved',
      'discarded' => 'Discarded',
      'failed' => "Couldn't read it",
      _ => titleCase(s),
    };


/// A draft whose file hasn't been read yet (forwarded or shared): show the
/// file, then read it with AI, type it in, or open it.
Future<void> showDraftChoices(BuildContext context, WidgetRef ref, CaptureDraftSummary d) {
  final att = d.attachmentIds.first;
  return showWSheet<void>(context, builder: (ctx) => Consumer(builder: (ctx, sheetRef, _) {
        final c = ctx.w;
        final me = sheetRef.watch(meProvider).value;
        final preview = sheetRef.watch(docPreviewUrlProvider(att));
        final doc = sheetRef.watch(vaultDocProvider(att)).value;
        final reads = me == null ? null : me.usage.aiLeft;

        // Uses the Drafts screen's ref and context: the sheet is gone after pop.
        Future<void> readWithAi() async {
          Navigator.of(ctx).pop();
          final close = showBusyDialog(context, title: 'Starting the AI read', subtitle: 'One moment, then you’ll see it work.', icon: PhosphorIconsFill.sparkle);
          try {
            final job = await ref.read(captureRepositoryProvider).startScan(
                  attachmentId: att,
                  captureDraftId: d.id,
                  idempotencyKey: ApiClient.newIdempotencyKey(),
                );
            close();
            ref.invalidate(captureDraftsProvider);
            if (context.mounted) context.push('/capture/scan/${job.id}?attachment=$att');
          } on Failure catch (e) {
            close();
            if (!context.mounted) return;
            if (e.code == 'ai_consent_required') {
              showToast(context, 'Turn on “Read receipts with AI” first.', actionLabel: 'Open', onAction: () => context.push('/settings/privacy'));
            } else if (e.isQuota || e.code.startsWith('ai_')) {
              context.push('/capture/ai-limit?attachment=$att&reason=${e.code}');
            } else {
              showFailure(context, e);
            }
          } catch (e) {
            close();
            if (context.mounted) showFailure(context, e);
          }
        }

        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(d.source == 'email_forward' ? 'Forwarded receipt' : 'Shared document', style: ctx.t.titleLarge),
          const SizedBox(height: 4),
          Text('Nothing is saved to your items until you check it.', style: TextStyle(fontSize: 13.5, color: c.textMuted)),
          const SizedBox(height: 14),
          // The file itself, so you can see what arrived.
          ClipRRect(
            borderRadius: BorderRadius.circular(WRadius.md),
            child: Container(
              height: 200,
              color: c.surface,
              child: doc != null && !doc.isImage
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(PhosphorIconsRegular.filePdf, size: 40, color: c.accent),
                        const SizedBox(height: 6),
                        Text(doc.filename ?? 'PDF', style: TextStyle(color: c.text)),
                      ]),
                    )
                  : preview.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (_, _) => Center(child: Text('Preview unavailable', style: TextStyle(color: c.textMuted))),
                      data: (u) => Image.network(u, fit: BoxFit.contain, errorBuilder: (_, _, _) => Center(child: Text('Preview unavailable', style: TextStyle(color: c.textMuted)))),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          WButton(reads == null ? 'Read it with AI' : 'Read it with AI · $reads left', icon: PhosphorIconsRegular.sparkle, onPressed: (reads ?? 1) > 0 ? readWithAi : null),
          const SizedBox(height: 8),
          WButton.secondary('Type it in myself', icon: PhosphorIconsRegular.pencilSimpleLine, onPressed: () {
            Navigator.of(ctx).pop();
            context.push('/capture/manual?attachment=$att');
          }),
          WButton.ghost('Open the file', icon: PhosphorIconsRegular.arrowSquareOut, onPressed: () {
            Navigator.of(ctx).pop();
            context.push('/vault/$att');
          }),
        ]);
      }));
}
