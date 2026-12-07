import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/inventory/inventory_screen.dart';
import '../../features/offline/offline_screen.dart';

import '../../app/app_shell.dart';
import '../../features/auth/presentation/auth_screens.dart';
import '../../features/auth/presentation/mfa_screens.dart';
import '../../features/auth/presentation/session_controller.dart';
import '../../features/capture/presentation/capture_screens.dart';
import '../../features/capture/presentation/coverage_setup_screen.dart';
import '../../features/capture/presentation/drafts_screen.dart';
import '../../features/capture/presentation/manual_screen.dart';
import '../../features/capture/presentation/product_result_screen.dart';
import '../../features/capture/presentation/review_screen.dart';
import '../../features/capture/presentation/upload_flow.dart' show PickedFile;
import '../../features/cards/presentation/cards_screen.dart';
import '../../features/claims/presentation/claim_screens.dart';
import '../../features/claims/presentation/claim_wizard_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/household/presentation/household_screens.dart';
import '../../features/recalls/presentation/recall_screen.dart';
import '../../features/items/presentation/coverage_edit_screen.dart';
import '../../features/items/presentation/edit_item_screen.dart';
import '../../features/items/presentation/item_detail_screen.dart';
import '../../features/items/presentation/items_screen.dart';
import '../../features/items/presentation/return_registration_screens.dart';
import '../../features/maintenance/presentation/maintenance_screen.dart';
import '../../features/settings/presentation/account_screens.dart';
import '../../features/settings/presentation/plan_screens.dart';
import '../../features/settings/presentation/prefs_screens.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/vault/presentation/vault_screens.dart';
import '../errors/failure.dart';
import '../storage/secure_store.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Bridges Riverpod session changes to go_router redirects.
class _RouterRefresh extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// Design-review only: open this route after sign-in (`--dart-define=DEMO_ROUTE=/items`).
const _demoRoute = String.fromEnvironment('DEMO_ROUTE');

const _public = {'/splash', '/onboarding', '/signin', '/signup', '/forgot'};

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh();
  ref.listen(sessionProvider, (_, _) => refresh.ping());
  ref.onDispose(refresh.dispose);

  String? q(GoRouterState s, String k) => s.uri.queryParameters[k];
  GoRoute r(String path, Widget Function(GoRouterState s) b) => GoRoute(path: path, parentNavigatorKey: rootNavigatorKey, builder: (_, s) => b(s));

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final status = ref.read(sessionProvider);
      final loc = state.matchedLocation;
      // Email links (api.warrantra.com/auth/…) open straight into their screen.
      if (loc.startsWith('/auth/')) return null;
      if (status == SessionStatus.unknown) return loc == '/splash' ? null : '/splash';
      final signedIn = status == SessionStatus.signedIn;
      if (!signedIn) {
        if (_public.contains(loc) && loc != '/splash') return null;
        final seen = ref.read(sharedPrefsProvider).getBool(OnboardingScreen.seenKey) ?? false;
        return seen ? '/signin' : '/onboarding';
      }
      if (_public.contains(loc)) return _demoRoute.isNotEmpty ? _demoRoute : '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      GoRoute(path: '/signin', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/signup', builder: (_, _) => const SignUpScreen()),
      GoRoute(path: '/forgot', builder: (_, _) => const ForgotPasswordScreen()),
      // Keyed by the token: a second link opened over the first starts fresh.
      GoRoute(path: '/auth/confirmed', builder: (_, s) => EmailLinkScreen(key: ValueKey('link-${q(s, 'token_hash')}'), tokenHash: q(s, 'token_hash'), type: q(s, 'type') ?? 'signup')),
      GoRoute(path: '/auth/reset-password', builder: (_, s) => EmailLinkScreen(key: ValueKey('reset-${q(s, 'token_hash')}'), tokenHash: q(s, 'token_hash'), type: 'recovery')),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/items', builder: (_, _) => const ItemsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/vault', builder: (_, _) => const VaultScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen())]),
        ],
      ),
      // Items & coverage
      r('/items/:id', (s) => ItemDetailScreen(itemId: s.pathParameters['id']!)),
      r('/recalls/:id', (s) => RecallScreen(matchId: s.pathParameters['id']!)),
      r('/items/:id/edit', (s) => EditItemScreen(itemId: s.pathParameters['id']!)),
      r('/items/:id/coverage/new', (s) => CoverageEditScreen(itemId: s.pathParameters['id']!, suggestion: s.extra as Map<String, dynamic>?)),
      r('/items/:id/coverage/:wid', (s) => CoverageEditScreen(itemId: s.pathParameters['id']!, warrantyId: s.pathParameters['wid'])),
      r('/items/:id/return/new', (s) => ReturnEditScreen(itemId: s.pathParameters['id']!)),
      r('/items/:id/return/:rid', (s) => ReturnTrackScreen(itemId: s.pathParameters['id']!, returnId: s.pathParameters['rid']!)),
      r('/items/:id/return/:rid/edit', (s) => ReturnEditScreen(itemId: s.pathParameters['id']!, returnId: s.pathParameters['rid'])),
      r('/items/:id/registration/new', (s) => RegistrationScreen(itemId: s.pathParameters['id']!)),
      r('/items/:id/registration/:gid', (s) => RegistrationScreen(itemId: s.pathParameters['id']!, registrationId: s.pathParameters['gid'])),
      // Capture
      r('/capture/manual', (s) => ManualEntryScreen(attachmentId: q(s, 'attachment'), prefill: s.extra as ManualPrefill?)),
      r('/capture/ai-consent', (s) => AiConsentScreen(mode: q(s, 'mode'), file: s.extra is PickedFile ? s.extra as PickedFile : null)),
      r('/capture/ai-limit', (s) => AiLimitScreen(attachmentId: q(s, 'attachment'), reason: q(s, 'reason'))),
      r('/capture/upload-issue', (s) => UploadIssueScreen(failure: s.extra is Failure ? s.extra as Failure : Failure.unknown)),
      r('/capture/scan/:id', (s) => ProcessingScreen(scanId: s.pathParameters['id']!, attachmentId: q(s, 'attachment'), pending: s.extra is PendingScan ? s.extra as PendingScan : null)),
      r('/capture/failed', (s) => ScanFailedScreen(code: q(s, 'code'), attachmentId: q(s, 'attachment'))),
      r('/capture/review/:id', (s) => ReviewScreen(scanId: s.pathParameters['id']!, attachmentId: q(s, 'attachment'))),
      r('/capture/product/:id', (s) => ProductResultScreen(scanId: s.pathParameters['id']!, attachmentId: q(s, 'attachment'))),
      r('/capture/coverage', (s) => CoverageSetupScreen(args: s.extra is CoverageSetupArgs ? s.extra as CoverageSetupArgs : const CoverageSetupArgs(itemIds: []))),
      r('/drafts', (s) => DraftsScreen(openId: q(s, 'open'))),
      // Vault
      r('/vault/:id', (s) => DocViewerScreen(id: s.pathParameters['id']!)),
      // Claims & outcomes
      r('/claims', (_) => const ClaimsListScreen()),
      r('/claims/new', (s) => ClaimWizardScreen(itemId: q(s, 'item') ?? '')),
      r('/claims/:id', (s) => ClaimDetailScreen(claimId: s.pathParameters['id']!)),
      r('/claims/:id/pack', (s) => ClaimPackScreen(claimId: s.pathParameters['id']!)),
      r('/outcomes', (_) => const OutcomesScreen()),
      r('/outcomes/new', (s) => OutcomeFormScreen(claimId: q(s, 'claim'), returnId: q(s, 'return'), paid: num.tryParse(q(s, 'paid') ?? ''))),
      // Settings
      r('/settings/plan', (_) => const PlanScreen()),
      r('/settings/paywall', (_) => const PaywallScreen()),
      r('/settings/reminders', (_) => const ReminderPrefsScreen()),
      r('/settings/region', (_) => const RegionScreen()),
      r('/settings/offline', (_) => const OfflineScreen()),
      r('/settings/privacy', (_) => const PrivacyScreen()),
      r('/settings/export', (_) => const ExportScreen()),
      r('/settings/inventory', (_) => const InventoryScreen()),
      r('/settings/delete-account', (_) => const DeleteAccountScreen()),
      r('/settings/sign-in-methods', (_) => const SignInMethodsScreen()),
      r('/settings/two-factor', (_) => const TwoFactorScreen()),
      r('/settings/annual', (_) => const AnnualScreen()),
      r('/settings/digest', (_) => const DigestScreen()),
      r('/settings/support', (_) => const SupportScreen()),
      r('/settings/email-forwarding', (_) => const EmailForwardingScreen()),
      // P1/P2
      r('/household', (s) => HouseholdScreen(shareItemId: q(s, 'share'))),
      r('/portfolio', (s) => HouseholdScreen(kind: 'business', shareItemId: q(s, 'share'))),
      r('/maintenance', (s) => MaintenanceScreen(itemId: q(s, 'item'))),
      r('/cards', (_) => const CardsScreen()),
    ],
  );
});
