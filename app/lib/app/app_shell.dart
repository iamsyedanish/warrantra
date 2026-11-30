import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../core/push/push_service.dart';
import '../core/theme/tokens.dart';
import '../features/home/presentation/home_providers.dart';
import '../features/capture/presentation/add_sheet.dart';
import 'device_registration.dart';
import '../features/guide/guide_content.dart';
import '../features/guide/guide_sheet.dart';
import '../features/guide/guide_spotlight.dart';
import '../core/storage/secure_store.dart' show sharedPrefsProvider;
import '../features/household/presentation/household_providers.dart';
import '../features/capture/presentation/capture_providers.dart';
import 'package:warrantra/core/l10n/text.dart';
import '../core/l10n/l10n.dart';
import '../core/l10n/language.dart';
import '../features/account/presentation/account_providers.dart';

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
      // While the app is open Android shows nothing, so show it in the app.
      _subs.add(push.foreground.listen((m) {
        if (!mounted) return;
        ref.invalidate(actionCenterProvider);
        final title = m.notification?.title;
        if (title == null) return;
        final body = m.notification?.body;
        final itemId = m.data['item_id']?.toString() ?? '';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            duration: const Duration(seconds: 6),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (body != null && body.isNotEmpty) ...[const SizedBox(height: 2), Text(body)],
            ]),
            action: itemId.isEmpty && m.data['type'] != 'household' && m.data['type'] != 'forwarded'
                ? null
                : SnackBarAction(label: 'View', onPressed: () => _openFromNotification(m.data)),
          ));
      }));
      // Pip's welcome (and the tour, if chosen) first: registering can show
      // Android's notification prompt, which would land on top of Pip.
      _introducing = true;
      try {
        await _maybeIntroduceGuide();
      } finally {
        _introducing = false;
      }
      if (mounted) await registerDevice(ref);
    });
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
    // The phone's language changed; follow it if the app is set to.
    ref.read(languageProvider.notifier).refreshSystem();
    unawaited(_syncLanguage());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Picks up a permission granted in system settings, or the first saved item.
    if (state == AppLifecycleState.resumed && !_introducing) registerDevice(ref);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    guideTourRequests.removeListener(_runTour);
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
            Expanded(
              child: Center(
                child: GuideTarget(id: 'nav.add', child: Semantics(
                  button: true,
                  label: 'Add purchase',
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
                )),
              ),
            ),
            tab(2, PhosphorIconsRegular.vault, PhosphorIconsFill.vault, 'Vault', 'nav.vault'),
            tab(3, PhosphorIconsRegular.gear, PhosphorIconsFill.gear, 'Settings', 'nav.settings'),
          ]),
          ),
        ),
      ),
    );
  }
}
