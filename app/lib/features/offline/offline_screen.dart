import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../core/offline/offline_store.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/display.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/scaffold.dart';
import '../account/domain/account.dart';
import '../account/presentation/account_providers.dart';
import 'offline_sync.dart';

final _offlineUsageProvider = FutureProvider.autoDispose((ref) => ref.watch(offlineStoreProvider).usage());

String savedAtLabel(DateTime at) {
  final now = DateTime.now();
  final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
  return sameDay ? 'today at ${DateFormat.jm().format(at)}' : DateFormat("MMM d 'at' h:mm a").format(at);
}

class OfflineScreen extends ConsumerStatefulWidget {
  const OfflineScreen({super.key});
  @override
  ConsumerState<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends ConsumerState<OfflineScreen> {
  OfflineStore get _store => ref.read(offlineStoreProvider);
  OfflineSync get _sync => ref.read(offlineSyncProvider);

  Future<void> _update({required Me me}) async {
    await _store.confirmPlan(userId: me.profile.id, isPro: me.plan.isPro);
    await _sync.run(force: true);
    if (!mounted) return;
    ref.invalidate(_offlineUsageProvider);
    setState(() {});
    final at = _store.syncedAt;
    showToast(context, at != null && DateTime.now().difference(at).inMinutes < 2 ? 'Offline copy is up to date.' : "Couldn't update. Check your connection.");
  }

  Future<void> _turn(bool on, Me me) async {
    await _store.setEnabled(on);
    setState(() {});
    if (on) {
      await _update(me: me);
    } else {
      ref.invalidate(_offlineUsageProvider);
      if (mounted) showToast(context, 'Offline copy removed from this phone.');
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove offline copy?'),
        content: const Text('This removes the saved copy from this phone only. Nothing in your account is deleted. Offline access turns off.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await _store.setEnabled(false);
    ref.invalidate(_offlineUsageProvider);
    if (mounted) {
      setState(() {});
      showToast(context, 'Offline copy removed from this phone.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    return WScreen(
      title: 'Offline access',
      children: [
        AsyncBody<Me>(
          value: me,
          onRetry: () => ref.invalidate(meProvider),
          data: (m) => m.plan.isPro ? _pro(context, m) : _free(context),
        ),
      ],
    );
  }

  Widget _intro(BuildContext context) {
    final c = context.w;
    return WCard(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const WTintIcon(PhosphorIconsRegular.cloudSlash, WTint.violet),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Your records, even without signal', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 4),
            Text(
              'Keep a private copy of your items, coverage, return dates, claims and receipts on this phone. '
              'Handy at a store counter or service desk with no connection.',
              style: TextStyle(fontSize: 13.5, height: 1.45, color: c.textMuted),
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
      Text('Offline access is part of Pro.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: context.w.textMuted)),
    ]);
  }

  Widget _pro(BuildContext context, Me m) {
    final c = context.w;
    final store = ref.watch(offlineStoreProvider);
    final sync = ref.watch(offlineSyncProvider);
    final on = store.enabled;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _intro(context),
      const SizedBox(height: 12),
      WGroup(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: WSwitchRow(title: 'Keep a copy on this phone', subtitle: 'Items, coverage, reminders, claims, cards and household', value: on, onChanged: (v) => _turn(v, m)),
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: WSwitchRow(
              title: 'Also keep receipts and documents',
              subtitle: 'Originals open without a connection. Uses more space; best on Wi-Fi.',
              value: store.keepFiles,
              onChanged: (v) async {
                await store.setKeepFiles(v);
                setState(() {});
                if (v) {
                  await _update(me: m);
                } else {
                  ref.invalidate(_offlineUsageProvider);
                }
              },
            ),
          ),
      ]),
      if (on) ...[
        const SizedBox(height: 12),
        ValueListenableBuilder<String?>(
          valueListenable: sync.status,
          builder: (context, busy, _) {
            final usage = ref.watch(_offlineUsageProvider).value;
            final at = store.syncedAt;
            return WCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(busy != null ? PhosphorIconsRegular.arrowsClockwise : PhosphorIconsFill.checkCircle, size: 20, color: busy != null ? c.accent : c.success),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      busy ?? (at == null ? 'Not saved yet' : 'Saved ${savedAtLabel(at)}'),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text),
                    ),
                  ),
                ]),
                if (busy != null) ...[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(minHeight: 3),
                ],
                if (usage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${usage.files} ${usage.files == 1 ? 'file' : 'files'} · ${fmtBytes(usage.bytes)} on this phone',
                    style: TextStyle(fontSize: 13, color: c.textMuted),
                  ),
                ],
                const SizedBox(height: 6),
                Text('Updates by itself when you open the app, every few hours.', style: TextStyle(fontSize: 13, color: c.textMuted)),
                const SizedBox(height: 12),
                Row(children: [
                  WButton.ghost('Update now', icon: PhosphorIconsRegular.arrowsClockwise, onPressed: busy != null ? null : () => _update(me: m)),
                  const Spacer(),
                  WButton.ghost('Remove copy', icon: PhosphorIconsRegular.trash, onPressed: busy != null ? null : _remove),
                ]),
              ]),
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          "While offline you can look things up, not change them. Adding or editing needs a connection. "
          'The copy is private to this app and is removed if you sign out or Pro ends.',
          style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textMuted),
        ),
      ],
    ]);
  }
}

/// The slim bar at the top while screens show the saved copy.
class OfflineBar extends ConsumerWidget {
  const OfflineBar({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(offlineStoreProvider);
    return ValueListenableBuilder<DateTime?>(
      valueListenable: store.showingSavedCopy,
      builder: (context, at, _) {
        if (at == null) return child;
        final c = context.w;
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Column(children: [
          // Soft accent tint in either theme, with status-bar icons that stay
          // readable on it.
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
            child: Material(
              color: c.accentSoft,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: Row(children: [
                    Icon(PhosphorIconsRegular.cloudSlash, size: 16, color: c.accentSoftText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Offline · showing your copy saved ${savedAtLabel(at)}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.accentSoftText)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
        ]);
      },
    );
  }
}
