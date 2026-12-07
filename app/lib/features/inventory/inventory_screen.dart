import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../core/errors/failure.dart';
import '../../core/l10n/l10n.dart';
import '../../core/l10n/text.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/open_remote_file.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/display.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/scaffold.dart';
import '../account/domain/account.dart';
import '../account/presentation/account_providers.dart';

/// Home inventory report (Pro): one PDF of everything the person owns, built
/// on the server, for an insurer after a theft, fire or flood.
class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});
  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  bool _receipts = true;
  bool _photos = true;
  bool _busy = false;
  InventoryReport? _last;
  DateTime? _lastAt;

  // In the phone's PDF viewer: a browser tab can't show a PDF.
  Future<void> _open(InventoryReport r) async {
    try {
      await openRemoteFile(r.url!, fileName: r.fileName);
    } catch (_) {
      if (mounted) showToast(context, 'Couldn’t open the PDF. Try again.');
    }
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      final r = await ref.read(accountRepositoryProvider).inventoryReport(receipts: _receipts, photos: _photos);
      if (!mounted) return;
      setState(() {
        _last = r;
        _lastAt = DateTime.now();
      });
      if (r.url != null) await _open(r);
    } on Failure catch (e) {
      if (!mounted) return;
      if (e.isPlanRequired) {
        await context.push('/settings/paywall');
      } else {
        showToast(context, e.isOffline ? 'You’re offline. Connect to create the report.' : 'Couldn’t create the report. Try again.');
      }
    } catch (_) {
      if (mounted) showToast(context, 'Couldn’t create the report. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    return WScreen(
      title: 'Home inventory',
      children: [
        AsyncBody<Me>(
          value: me,
          onRetry: () => ref.invalidate(meProvider),
          data: (m) => m.plan.isPro ? _pro(context) : _free(context),
        ),
      ],
    );
  }

  Widget _intro(BuildContext context) {
    final c = context.w;
    return WCard(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const WTintIcon(PhosphorIconsRegular.houseLine, WTint.violet),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Everything you own, in one PDF', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 4),
            Text(
              'Photos, serial numbers, what you paid, warranties and receipts, ready for your insurer after a theft, fire or flood.',
              style: TextStyle(fontSize: 13.5, height: 1.4, color: c.textMuted),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _free(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _intro(context),
      const SizedBox(height: 16),
      WButton('See Warrantra Pro', icon: PhosphorIconsRegular.crownSimple, onPressed: () => context.push('/settings/paywall')),
      const SizedBox(height: 10),
      Text('The home inventory report is part of Pro.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: context.w.textMuted)),
    ]);
  }

  Widget _pro(BuildContext context) {
    final c = context.w;
    final last = _last;
    // Links from the server last a few minutes; after that, make a new one.
    final fresh = last?.url != null && _lastAt != null && DateTime.now().difference(_lastAt!).inMinutes < 4;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _intro(context),
      const SizedBox(height: 12),
      WGroup(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: WSwitchRow(
            title: 'Include receipts',
            subtitle: 'Each receipt follows the list. A bigger file.',
            value: _receipts,
            onChanged: _busy ? (_) {} : (v) => setState(() => _receipts = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: WSwitchRow(
            title: 'Include photos',
            subtitle: 'A small photo next to each item',
            value: _photos,
            onChanged: _busy ? (_) {} : (v) => setState(() => _photos = v),
          ),
        ),
      ]),
      const SizedBox(height: 16),
      WButton(_busy ? 'Putting it together…' : 'Create PDF', icon: PhosphorIconsRegular.filePdf, loading: _busy, onPressed: _busy ? null : _create),
      if (last != null) ...[
        const SizedBox(height: 14),
        WCard(
          child: Row(children: [
            const IconTile(PhosphorIconsRegular.checkCircle, emphasis: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  tr('{0} items · {1} pages').replaceAll('{0}', '${last.items}').replaceAll('{1}', '${last.pages}'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text),
                ),
                if (last.receiptsAttached > 0 || last.receiptsOmitted > 0)
                  Text(
                    last.receiptsOmitted > 0
                        ? tr('{0} receipts attached, {1} left out to keep the file small').replaceAll('{0}', '${last.receiptsAttached}').replaceAll('{1}', '${last.receiptsOmitted}')
                        : tr('{0} receipts attached').replaceAll('{0}', '${last.receiptsAttached}'),
                    style: TextStyle(fontSize: 12.5, color: c.textMuted),
                  ),
              ]),
            ),
            if (fresh) WButton.ghost('Open', onPressed: () => _open(last)),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      const WNote(
        'Prices are what you paid, not what it would cost to replace. Items with a receipt, a photo and a serial number make the strongest record.',
        icon: PhosphorIconsRegular.info,
      ),
      const SizedBox(height: 8),
      Text('Keep a copy outside your home, for example in your email or cloud storage.', style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
    ]);
  }
}
