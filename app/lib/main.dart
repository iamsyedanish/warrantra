import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/l10n/language.dart';
import 'core/l10n/l10n.dart';
import 'core/router/app_router.dart';
import 'core/storage/secure_store.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/scaffold.dart';
import 'demo/demo_mode.dart';
import 'features/guide/guide_sheet.dart';
import 'features/live/live_updates.dart';
import 'features/offline/offline_screen.dart';
import 'features/offline/offline_sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await initializeDateFormatting(); // month and day names in French and German
  runApp(ProviderScope(overrides: [sharedPrefsProvider.overrideWithValue(prefs), if (demoMode) ...demoOverrides], child: const WarrantraApp()));
}

class WarrantraApp extends ConsumerWidget {
  const WarrantraApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    WScreen.guideButton = guideHeaderButton; // Pip on every screen header
    ref.watch(liveUpdatesProvider); // live updates while signed in
    ref.watch(offlineReconnectProvider); // notices when the connection is back
    final lang = ref.watch(appLangProvider);
    return MaterialApp.router(
      title: 'Warrantra',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(routerProvider),
      // Tablets and landscape: keep the app a readable width, centred.
      // Rebuilt from scratch when the language changes, so every label (const ones too) is redrawn.
      builder: (context, child) => KeyedSubtree(
        key: ValueKey(lang),
        child: OfflineBar(child: ResponsiveFrame(child: child ?? const SizedBox.shrink())),
      ),
      locale: lang.locale,
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      supportedLocales: const [Locale('en'), Locale('fr'), Locale('de')],
    );
  }
}
