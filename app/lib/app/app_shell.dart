import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../core/push/push_service.dart';
import '../core/share/share_inbox.dart';
import '../features/capture/presentation/share_flow.dart';
import '../core/theme/tokens.dart';
import '../features/home/presentation/home_providers.dart';
import '../features/capture/presentation/add_sheet.dart';
import 'app_update.dart';
import 'device_registration.dart';
import '../features/guide/guide_content.dart';
import '../features/guide/guide_sheet.dart';
import '../features/guide/guide_spotlight.dart';
import '../core/storage/secure_store.dart' show sharedPrefsProvider;
import '../features/household/presentation/household_providers.dart';
import '../features/capture/presentation/capture_providers.dart';
import 'package:warrantra/core/l10n/text.dart';
import '../core/l10n/l10n.dart';
import '../features/account/presentation/account_providers.dart';
import '../core/widgets/responsive.dart';
import '../core/widget/home_widget.dart';

/// Bottom tabs (Home, Items, Vault, Settings) with the center Add button.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  final _subs = <StreamSubscription<Object?>>[];
  bool _introducing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      guideTourRequests.addListener(_runTour);
      unawaited(_syncLanguage());
      final push = PushService.instance;
      // A tapped reminder opens its item (or the Action Center): from the
      // background via the stream, from closed via the launch tap.
      _subs.add(push.opened.listen(_openFromNotification));
      final launchTap = push.takeLaunchTap();
      if (launchTap != null) _openFromNotification(launchTap);
      // The home-screen widget: kept in step with Home's list; a tapped row
      // opens its screen (from closed, or while the app is open).
      ref.listenManual(actionCenterProvider, (_, next) => next.whenData(HomeWidget.show), fireImmediately: true);
      _subs.add(HomeWidget.taps.listen((route) {
        if (mounted) context.push(route);
      }));
      final widgetRoute = await HomeWidget.takeLaunchRoute();
      if (mounted && widgetRoute != null && widgetRoute != '/home') unawaited(context.push(widgetRoute));
      // While the app is open Android shows nothing, so show it in the app.
      _subs.add(push.foreground.listen((m) {
        if (!mounted) return;
        ref.invalidate(actionCenterProvider);
        final title = m.notification?.title;
        if (title == null) return;
        // The test from Settings › Reminders: show it the way a real reminder
        // looks, in the notification bar (the in-app bar would be covered by
        // the "Test sent" message anyway).
        if (m.data['type'] == 'test') {
          unawaited(push.showInBar(m));
          return;
        }
        final body = m.notification?.body;
        final itemId = m.data['item_id']?.toString() ?? '';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            duration: const Duration(seconds: 6),
            persist: false, // goes away by itself, even with a View button
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (body != null && body.isNotEmpty) ...[const SizedBox(height: 2), Text(body)],
            ]),
            action: itemId.isEmpty && m.data['type'] != 'household' && m.data['type'] != 'forwarded'
                ? null
                : SnackBarAction(label: 'View', onPressed: () => _openFromNotification(m.data)),
          ));
      }));
      // Files shared to Warrantra (from Gmail, Photos, Files…) come first:
      // that is why the app was opened. Later shares arrive while it runs.
      ShareInbox.instance.arrivals.addListener(_takeShares);
      _introducing = true;
      try {
        // Opened by a share: the shared file has the screen to itself (the AI
        // consent, the reading, the review). Pip, the update check and
        // registering wait until the app is opened or comes back next time.
        if (await _takeShares()) return;
        // Pip's welcome (and the tour, if chosen) next: registering can show
        // Android's notification prompt, which would land on top of Pip.
        await _maybeIntroduceGuide();
      } finally {
        _introducing = false;
      }
      // Then a newer version on Google Play, if any (a quick check), and only
      // after that registering, which can show Android's notification prompt:
      // one thing on screen at a time.
      if (mounted) await checkForAppUpdate(context, ref);
      if (mounted) await registerDevice(ref);
    });
  }

  bool _sharing = false;

  /// Offers whatever was shared to Warrantra, one batch at a time.
  /// True if there were shared files to handle.
  Future<bool> _takeShares() async {
    if (_sharing || !mounted) return false;
    _sharing = true;
    var handled = false;
    try {
      while (mounted) {
        final batch = await ShareInbox.instance.take();
        if (batch.isEmpty || !mounted) break;
        handled = true;
        // Over everything else, from the Home tab.
        if (widget.shell.currentIndex != 0) widget.shell.goBranch(0);
        await handleShareBatch(context, ProviderScope.containerOf(context, listen: false), batch);
      }
    } finally {
      _sharing = false;
    }
    return handled;
  }

  /// First time on this phone: Pip says hello and offers the tour.
  Future<void> _maybeIntroduceGuide() async {
    final prefs = ref.read(sharedPrefsProvider);
    if (prefs.getBool(guideIntroSeenKey) ?? false) return;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    await prefs.setBool(guideIntroSeenKey, true);
    if (!mounted) return;
    if (await showGuideIntro(context)) await _runTour();
  }

  Future<void> _runTour() async {
    if (!mounted || GuideSpotlight.running) return;
    if (widget.shell.currentIndex != 0) widget.shell.goBranch(0);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    await GuideSpotlight.run(context, guideIntroTour);
  }

  void _openFromNotification(Map<String, dynamic> data) {
    if (!mounted) return;
    ref.invalidate(actionCenterProvider);
    final itemId = data['item_id']?.toString() ?? '';
    final type = data['type']?.toString() ?? '';
    if (type == 'recall') {
      // A safety recall matched one of their items: open the notice.
      final matchId = data['match_id']?.toString() ?? '';
      context.push(matchId.isNotEmpty ? '/recalls/$matchId' : itemId.isNotEmpty ? '/items/$itemId' : '/home');
      return;
    }
    if (type == 'forwarded') {
      // A forwarded receipt arrived (or couldn't be saved): open Drafts.
      ref.invalidate(captureDraftsProvider);
      final draftId = data['draft_id']?.toString() ?? '';
      context.push(draftId.isEmpty ? '/drafts' : '/drafts?open=$draftId');
      return;
    }
    if (type.startsWith('household')) {
      // Household activity: the shared item it was about, else the household.
      ref.invalidate(workspacesProvider);
      ref.invalidate(workspaceProvider);
      if (itemId.isNotEmpty) {
        context.push('/items/$itemId');
      } else if (type == 'household') {
        context.push('/household');
      } else {
        context.go('/home');
      }
    } else if (itemId.isEmpty) {
      context.go('/home');
    } else {
      context.push('/items/$itemId');
    }
  }

  /// Saves the app language on the account, so emails and notifications use it.
  Future<void> _syncLanguage() async {
    try {
      final me = await ref.read(meProvider.future);
      final code = L10n.lang.code;
      if (me.profile.locale != code) {
        await ref.read(accountRepositoryProvider).updateProfile({'locale': code});
        ref.invalidate(meProvider);
      }
    } catch (_) {
      // Retried on the next start; nothing depends on it right now.
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    // The language controller follows the phone; save the result on the account.
    unawaited(_syncLanguage());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Picks up a permission granted in system settings, or the first saved item.
    // Leaving the app: the widget gets the latest list, in the current language.
    if (state == AppLifecycleState.paused) ref.read(actionCenterProvider).whenData(HomeWidget.show);
    if (state == AppLifecycleState.resumed && !_introducing) {
      registerDevice(ref);
      unawaited(checkForAppUpdate(context, ref, onResume: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    guideTourRequests.removeListener(_runTour);
    ShareInbox.instance.arrivals.removeListener(_takeShares);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final i = widget.shell.currentIndex;
    Widget tab(int index, IconData icon, IconData active, String label, String guideId) {
      final on = i == index;
      return Expanded(
        child: GuideTarget(id: guideId, child: InkWell(
          onTap: () => widget.shell.goBranch(index, initialLocation: index == i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            // Scales down instead of overflowing with very large text settings.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(on ? active : icon, color: on ? c.accent : c.textSubtle, size: 24),
                const SizedBox(height: 3),
                Text(label, maxLines: 1, style: TextStyle(fontSize: 11, color: on ? c.accent : c.textSubtle, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
              ]),
            ),
          ),
        )),
      );
    }

    final add = GuideTarget(id: 'nav.add', child: Semantics(
      button: true,
      label: tr('Add purchase'),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showAddSheet(context),
        child: Container(
          width: 48,
          height: 44,
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.accent, width: 1.4),
          ),
          child: Icon(PhosphorIconsRegular.plus, color: c.accentSoftText, size: 24),
        ),
      ),
    ));

    // Tablets: the tabs move to a rail on the left, the screens get the rest.
    if (context.isTablet) {
      Widget railTab(int index, IconData icon, IconData active, String label, String guideId) {
        final on = i == index;
        return GuideTarget(id: guideId, child: Semantics(
          button: true,
          selected: on,
          label: tr(label),
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => widget.shell.goBranch(index, initialLocation: index == i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 56,
                  height: 32,
                  decoration: BoxDecoration(color: on ? c.accentSoft : Colors.transparent, borderRadius: BorderRadius.circular(16)),
                  child: Icon(on ? active : icon, color: on ? c.accent : c.textSubtle, size: 24),
                ),
                const SizedBox(height: 4),
                Text(label, maxLines: 1, style: TextStyle(fontSize: 12, color: on ? c.accent : c.textSubtle, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
              ]),
            ),
          ),
        ));
      }

      return Scaffold(
        body: Row(children: [
          Container(
            width: 92,
            decoration: BoxDecoration(color: c.surface, border: Border(right: BorderSide(color: c.divider))),
            child: SafeArea(
              right: false,
              child: Column(children: [
                const SizedBox(height: 18),
                add,
                const SizedBox(height: 22),
                railTab(0, PhosphorIconsRegular.house, PhosphorIconsFill.house, 'Home', 'nav.home'),
                railTab(1, PhosphorIconsRegular.package, PhosphorIconsFill.package, 'Items', 'nav.items'),
                railTab(2, PhosphorIconsRegular.vault, PhosphorIconsFill.vault, 'Vault', 'nav.vault'),
                railTab(3, PhosphorIconsRegular.gear, PhosphorIconsFill.gear, 'Settings', 'nav.settings'),
              ]),
            ),
          ),
          Expanded(child: widget.shell),
        ]),
      );
    }

    return Scaffold(
      body: widget.shell,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.divider))),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 64,
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            tab(0, PhosphorIconsRegular.house, PhosphorIconsFill.house, 'Home', 'nav.home'),
            tab(1, PhosphorIconsRegular.package, PhosphorIconsFill.package, 'Items', 'nav.items'),
            Expanded(child: Center(child: add)),
            tab(2, PhosphorIconsRegular.vault, PhosphorIconsFill.vault, 'Vault', 'nav.vault'),
            tab(3, PhosphorIconsRegular.gear, PhosphorIconsFill.gear, 'Settings', 'nav.settings'),
          ]),
          ),
        ),
      ),
    );
  }
}
