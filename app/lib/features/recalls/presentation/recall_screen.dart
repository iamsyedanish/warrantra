import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/text.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/scaffold.dart';
import '../../home/presentation/home_providers.dart';
import '../domain/recalls.dart';
import 'recalls_providers.dart';

/// One recall that may affect one of the person's items: what the notice
/// says, and whether it's theirs.
class RecallScreen extends ConsumerWidget {
  const RecallScreen({super.key, required this.matchId});
  final String matchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final match = ref.watch(recallMatchProvider(matchId));
    return WScreen(
      title: 'Safety recall',
      children: [
        AsyncBody<RecallMatch>(
          value: match,
          onRetry: () => ref.invalidate(recallMatchProvider(matchId)),
          data: (m) => _Body(m),
        ),
      ],
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body(this.m);
  final RecallMatch m;
  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  String? _saving;

  Future<void> _decide(String state) async {
    final m = widget.m;
    setState(() => _saving = state);
    try {
      await ref.read(recallsRepositoryProvider).decide(m.id, state);
      ref
        ..invalidate(recallMatchProvider(m.id))
        ..invalidate(itemRecallsProvider(m.itemId))
        ..invalidate(actionCenterProvider);
      if (!mounted) return;
      // Undo after the screen has closed: keep what it needs.
      final repo = ref.read(recallsRepositoryProvider);
      final container = ProviderScope.containerOf(context, listen: false);
      Future<void> undo() async {
        try {
          await repo.decide(m.id, 'open');
        } catch (_) {
          return;
        }
        container
          ..invalidate(recallMatchProvider(m.id))
          ..invalidate(itemRecallsProvider(m.itemId))
          ..invalidate(actionCenterProvider);
      }
      switch (state) {
        case 'mine':
          showToast(context, 'Marked as yours. It stays on Home until it’s sorted.');
        case 'not_mine':
          showToast(context, 'Got it. This recall won’t show for this item again.', actionLabel: 'Undo', onAction: undo);
          if (context.canPop()) context.pop();
        case 'resolved':
          showToast(context, 'Marked as sorted.', actionLabel: 'Undo', onAction: undo);
          if (context.canPop()) context.pop();
        case 'open':
          showToast(context, 'It’s back on Home and on the item.');
      }
    } catch (_) {
      if (mounted) showToast(context, 'Couldn’t save that. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final m = widget.m;
    final r = m.recall;
    final settled = !m.open && !m.confirmed;
    final status = m.state == 'resolved'
        ? 'You marked this as sorted. It no longer shows on Home or on the item.'
        : m.state == 'not_mine'
            ? 'You said this isn’t your model. It no longer shows on Home or on the item.'
            : m.confirmed
        ? 'You said this is yours. Follow the steps from the notice below.'
        : m.likely
            ? 'The model number on your item matches this notice. Check that yours is affected.'
            : 'Same brand and kind of product, but the model isn’t confirmed. Compare the model on your item with the notice.';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: settled ? c.surfaceRaised : c.dangerSoft, borderRadius: BorderRadius.circular(16)),
          child: Icon(settled ? PhosphorIconsRegular.checkCircle : PhosphorIconsRegular.warning, color: settled ? c.textMuted : c.danger, size: 28),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '${tr(m.state == 'resolved' ? 'Sorted' : m.state == 'not_mine' ? 'Not your model' : m.confirmed ? 'Recalled' : m.likely ? 'Likely affected' : 'Possibly affected').toUpperCase()} · ${r.region == 'US' ? tr('US recall') : tr('EU alert')}',
              style: TextStyle(fontSize: 10.5, letterSpacing: 1, fontWeight: FontWeight.w600, color: settled ? c.textMuted : c.danger),
            ),
            const SizedBox(height: 4),
            // The notice's own words (published in English).
            Text(r.title, style: context.t.titleLarge),
          ]),
        ),
      ]),
      const SizedBox(height: 14),
      WCard(
        onTap: () => context.push('/items/${m.itemId}'),
        child: Row(children: [
          const Icon(PhosphorIconsRegular.package, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your item', style: TextStyle(fontSize: 12, color: c.textMuted)),
              Text(m.itemName, style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
              if ((m.itemBrand ?? '').isNotEmpty || (m.itemModel ?? '').isNotEmpty)
                Text(
                  [m.itemBrand, if ((m.itemModel ?? '').isNotEmpty) '${tr('Model')} ${m.itemModel}'].whereType<String>().where((x) => x.isNotEmpty).join(' · '),
                  style: TextStyle(fontSize: 13, color: c.textMuted),
                ),
            ]),
          ),
          Icon(PhosphorIconsRegular.caretRight, size: 16, color: c.textSubtle),
        ]),
      ),
      const SizedBox(height: 10),
      WNote(status,
          icon: settled ? PhosphorIconsRegular.checkCircle : m.likely || m.confirmed ? PhosphorIconsRegular.warningCircle : PhosphorIconsRegular.question,
          emphasis: !settled),
      if ((r.imageUrl ?? '').isNotEmpty) ...[
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(WRadius.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: Image.network(
              r.imageUrl!,
              fit: BoxFit.contain,
              semanticLabel: tr('Photo from the recall notice'),
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ],
      const WSectionHeader('Affected models'),
      Text(
        r.models.isEmpty ? tr('The notice doesn’t list model numbers. Check the product name, photos and dates in the official notice.') : r.models.join('\n'),
        style: TextStyle(fontSize: 14.5, height: 1.45, color: r.models.isEmpty ? c.textMuted : c.text),
      ),
      if ((r.hazard ?? '').isNotEmpty) ...[
        const WSectionHeader('The hazard'),
        Text(r.hazard!, style: TextStyle(fontSize: 14.5, height: 1.45, color: c.text)),
      ],
      if ((r.remedy ?? '').isNotEmpty) ...[
        const WSectionHeader('What to do'),
        Text(r.remedy!, style: TextStyle(fontSize: 14.5, height: 1.45, color: c.text)),
      ],
      const SizedBox(height: 12),
      Text(
        [
          tr('Issued by {0}').replaceAll('{0}', tr(r.authority)),
          if (r.publishedOn != null) fmtDate(r.publishedOn),
          if ((r.riskLevel ?? '').isNotEmpty) r.riskLevel!,
        ].join(' · '),
        style: TextStyle(fontSize: 12.5, color: c.textSubtle),
      ),
      const SizedBox(height: 2),
      Text('Recall notices are published in English.', style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
      const SizedBox(height: 18),
      if ((r.url ?? '').isNotEmpty) ...[
        WButton.secondary('Open the official notice', icon: PhosphorIconsRegular.arrowSquareOut,
            onPressed: () => unawaited(launchUrl(Uri.parse(r.url!), mode: LaunchMode.externalApplication))),
        const SizedBox(height: 10),
      ],
      if (m.open) ...[
        WButton('Yes, this is mine', icon: PhosphorIconsRegular.checkCircle, loading: _saving == 'mine', onPressed: _saving == null ? () => _decide('mine') : null),
        const SizedBox(height: 8),
        WButton.secondary('Not my model', loading: _saving == 'not_mine', onPressed: _saving == null ? () => _decide('not_mine') : null),
      ] else if (m.confirmed) ...[
        WButton('Sorted: repaired, replaced or refunded', icon: PhosphorIconsRegular.checkCircle, loading: _saving == 'resolved',
            onPressed: _saving == null ? () => _decide('resolved') : null),
        const SizedBox(height: 6),
        Center(child: WButton.ghost('Not mine after all', onPressed: _saving == null ? () => _decide('not_mine') : null)),
      ] else
        // Answered earlier ("sorted" or "not my model") and opened again, from
        // an old notification say: the answer can be undone.
        Center(child: WButton.ghost('Show it again', loading: _saving == 'open', onPressed: _saving == null ? () => _decide('open') : null)),
    ]);
  }
}
