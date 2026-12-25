import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../core/offline/offline_store.dart';
import '../../core/offline/outbox.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/display.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/scaffold.dart';
import '../account/domain/account.dart';
import '../account/presentation/account_providers.dart';
import '../../core/router/app_router.dart';
import 'offline_sync.dart';
import '../guide/guide_spotlight.dart';
import 'package:warrantra/core/l10n/text.dart';
import 'package:warrantra/core/l10n/l10n.dart';

final _offlineUsageProvider = FutureProvider.autoDispose((ref) => ref.watch(offlineStoreProvider).usage());

String savedAtLabel(DateTime at) {
  final now = DateTime.now();
  final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
  // With its preposition, so it reads right after "Saved …" and "made …".
  if (L10n.lang != AppLang.en) {
    final time = fmtClock(at.hour, at.minute);
    return sameDay ? trf('today at {0}', [time]) : trf('on {0} at {1}', [DateFormat.MMMd().format(at), time]);
  }
  return sameDay ? 'today at ${DateFormat.jm().format(at)}' : DateFormat("MMM d 'at' h:mm a").format(at);
}

class OfflineScreen extends ConsumerStatefulWidget {
  const OfflineScreen({super.key});
  @override
  ConsumerState<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends ConsumerState<OfflineScreen> {
  // Any save, including the automatic ones, refreshes the file count when it ends.
  late final _status = ref.read(offlineSyncProvider).status;
  void _onStatus() {
    if (_status.value == null && mounted) ref.invalidate(_offlineUsageProvider);
  }

  @override
  void initState() {
    super.initState();
    _status.addListener(_onStatus);
  }

  @override
  void dispose() {
    _status.removeListener(_onStatus);
    super.dispose();
  }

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
          child: GuideTarget(id: 'offline.switch', child: WSwitchRow(title: 'Keep a copy on this phone', subtitle: 'Items, coverage, reminders, claims, cards and household', value: on, onChanged: (v) => _turn(v, m))),
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GuideTarget(id: 'offline.files', child: WSwitchRow(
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
            )),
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
                // While saving the count is out of date; the status line says what's happening.
                if (usage != null && busy == null) ...[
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
        const _WaitingChanges(),
        const SizedBox(height: 12),
        Text(
          'While offline you can edit items and coverage, add return windows, registrations, maintenance, '
          'service records and cards, and update claims. They are saved on this phone and sent when you are back online. '
          'Deleting, uploading files, AI reads and new purchases need a connection. '
          'The copy is private to this app and is removed if you sign out or Pro ends.',
          style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textMuted),
        ),
      ],
    ]);
  }
}

/// Changes made offline that are waiting, or that the server refused.
class _WaitingChanges extends ConsumerWidget {
  const _WaitingChanges();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(offlineStoreProvider);
    return ValueListenableBuilder<List<OutboxEntry>>(
      valueListenable: store.outbox.entries,
      builder: (context, list, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        final c = context.w;
        return WCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Changes on this phone', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 4),
            Text('Sent in order as soon as you are back online.', style: TextStyle(fontSize: 13, color: c.textMuted)),
            const SizedBox(height: 8),
            for (final e in list)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(e.failed ? PhosphorIconsRegular.warningCircle : PhosphorIconsRegular.clockCountdown, size: 18, color: e.failed ? c.danger : c.textMuted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.text)),
                      Text(e.failed ? "Couldn't be saved: ${e.error}" : 'Waiting · made ${savedAtLabel(e.at)}',
                          style: TextStyle(fontSize: 12.5, height: 1.35, color: e.failed ? c.danger : c.textMuted)),
                    ]),
                  ),
                  if (e.failed)
                    TextButton(
                      onPressed: () async {
                        await store.outbox.remove(e.id);
                        if (context.mounted) showToast(context, 'Change discarded.');
                      },
                      child: const Text('Discard'),
                    ),
                ]),
              ),
            if (store.outbox.pending > 0) ...[
              const SizedBox(height: 6),
              WButton.ghost('Send now', icon: PhosphorIconsRegular.paperPlaneTilt, onPressed: () async {
                await ref.read(offlineReconnectProvider).flush();
                if (!context.mounted) return;
                showToast(context, store.outbox.pending == 0 ? 'All changes sent.' : "Still offline. They'll go when you're back online.");
              }),
            ],
          ]),
        );
      },
    );
  }
}

String _changes(int n) => n == 1 ? '1 change' : '$n changes';

/// The slim bar at the top: offline (and how many changes wait on this
/// phone), sending them once back, a short "back online", or changes the
/// server refused, which open Offline access to review.
class OfflineBar extends ConsumerWidget {
  const OfflineBar({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(offlineStoreProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([store.showingSavedCopy, store.connection, store.outbox.entries]),
      builder: (context, _) {
        final c = context.w;
        final at = store.showingSavedCopy.value;
        final state = store.connection.value;
        final waiting = store.outbox.pending, refused = store.outbox.failedCount;
        final (IconData, String, Color, Color)? bar = switch (true) {
          _ when state == 'syncing' => (PhosphorIconsRegular.arrowsClockwise, 'Back online · sending ${_changes(waiting)}…', c.accentSoft, c.accentSoftText),
          _ when at != null => (
              PhosphorIconsRegular.cloudSlash,
              waiting > 0 ? 'Offline · ${_changes(waiting)} saved on this phone' : 'Offline · showing your copy saved ${savedAtLabel(at)}',
              c.accentSoft,
              c.accentSoftText,
            ),
          _ when refused > 0 => (PhosphorIconsRegular.warningCircle, "${_changes(refused)} couldn't be saved · Review", c.dangerSoft, c.danger),
          _ when state == 'back' => (PhosphorIconsRegular.checkCircle, 'Back online · everything is up to date', c.success.withValues(alpha: 0.16), c.text),
          _ => null,
        };
        if (bar == null) return child;
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Column(children: [
          // Soft tint in either theme, with status-bar icons that stay readable.
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
            child: Material(
              color: bar.$3,
              child: InkWell(
                onTap: refused > 0 && at == null && state == null ? () => ref.read(routerProvider).push('/settings/offline') : null,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                    child: Row(children: [
                      Icon(bar.$1, size: 16, color: bar.$4),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(bar.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: bar.$4)),
                      ),
                    ]),
                  ),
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

/// Additions made offline that haven't reached the server yet, shown where
/// they belong (an item, cards, maintenance) so they don't seem lost.
class WaitingAdditions extends ConsumerWidget {
  const WaitingAdditions({super.key, required this.where});
  final bool Function(OutboxEntry e) where;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(offlineStoreProvider);
    return ValueListenableBuilder<List<OutboxEntry>>(
      valueListenable: store.outbox.entries,
      builder: (context, list, _) {
        final mine = list.where((e) => e.method == 'POST' && where(e)).toList();
        if (mine.isEmpty) return const SizedBox.shrink();
        final c = context.w;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final e in mine)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: e.failed ? c.dangerSoft : c.accentSoft,
                  borderRadius: BorderRadius.circular(WRadius.md),
                ),
                child: Row(children: [
                  Icon(e.failed ? PhosphorIconsRegular.warningCircle : PhosphorIconsRegular.clockCountdown, size: 18, color: e.failed ? c.danger : c.accentSoftText),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: e.failed ? c.danger : c.accentSoftText)),
                      Text(e.failed ? "Couldn't be saved. Review it in Offline access." : 'Saved on this phone · waiting to sync',
                          style: TextStyle(fontSize: 12.5, color: e.failed ? c.danger : c.accentSoftText)),
                    ]),
                  ),
                ]),
              ),
          ]),
        );
      },
    );
  }
}

/// Whether a waiting change belongs to the item [itemId].
bool outboxForItem(OutboxEntry e, String itemId) {
  if (e.path.startsWith('/items/$itemId/')) return true;
  final b = e.body;
  return b is Map && b['item_id'] == itemId;
}
