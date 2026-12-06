import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/l10n/l10n.dart';
import '../core/l10n/text.dart';
import '../core/storage/secure_store.dart' show sharedPrefsProvider;
import '../core/theme/tokens.dart';
import '../core/widgets/buttons.dart';
import '../core/widgets/scaffold.dart';

/// What Google Play says about a newer version of the app.
class UpdateCheck {
  const UpdateCheck({
    required this.available,
    this.versionCode,
    this.priority = 0,
    this.flexibleAllowed = false,
    this.immediateAllowed = false,
    this.downloaded = false,
  });
  final bool available;
  final int? versionCode;

  /// 0–5, set per release in the Play Console. 4 and up means "important".
  final int priority;
  final bool flexibleAllowed;
  final bool immediateAllowed;

  /// An update was downloaded earlier and only needs a restart.
  final bool downloaded;

  bool get important => priority >= 4;
}

/// Talks to Google Play. Tests swap it for a fake.
abstract class UpdateSource {
  /// Null when updates can't be checked here (iOS, debug builds, not from Play).
  Future<UpdateCheck?> check();

  /// Downloads in the background while the app stays usable. True if accepted.
  Future<bool> startFlexible();

  /// Play's full-screen update. True if accepted.
  Future<bool> startImmediate();

  /// Emits once a background download has finished.
  Stream<void> get downloaded;

  /// Installs a downloaded update; the app restarts.
  Future<void> install();

  /// The app's Play Store page, for when an in-app update isn't possible.
  Future<void> openStore();
}

class PlayUpdateSource implements UpdateSource {
  @override
  Future<UpdateCheck?> check() async {
    if (!Platform.isAndroid || !kReleaseMode) return null;
    try {
      // Never holds up the start of the app (registration waits on this).
      final i = await InAppUpdate.checkForUpdate().timeout(const Duration(seconds: 8));
      return UpdateCheck(
        available: i.updateAvailability == UpdateAvailability.updateAvailable,
        versionCode: i.availableVersionCode,
        priority: i.updatePriority,
        flexibleAllowed: i.flexibleUpdateAllowed,
        immediateAllowed: i.immediateUpdateAllowed,
        downloaded: i.installStatus == InstallStatus.downloaded,
      );
    } catch (_) {
      // Not installed from Google Play (sideloaded, emulator), or Play is unavailable.
      return null;
    }
  }

  @override
  Future<bool> startFlexible() async => (await InAppUpdate.startFlexibleUpdate()) == AppUpdateResult.success;

  @override
  Future<bool> startImmediate() async => (await InAppUpdate.performImmediateUpdate()) == AppUpdateResult.success;

  @override
  Stream<void> get downloaded => InAppUpdate.installUpdateListener.where((s) => s == InstallStatus.downloaded);

  @override
  Future<void> install() => InAppUpdate.completeFlexibleUpdate();

  @override
  Future<void> openStore() async {
    final id = (await PackageInfo.fromPlatform()).packageName;
    final market = Uri.parse('market://details?id=$id');
    if (!await launchUrl(market, mode: LaunchMode.externalApplication)) {
      await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$id'), mode: LaunchMode.externalApplication);
    }
  }
}

final updateSourceProvider = Provider<UpdateSource>((ref) => PlayUpdateSource());

/// Checked again on return to the app only after this long.
const updateRecheckAfter = Duration(hours: 4);

/// "Later" hides the prompt for that version for this long (not for important updates).
const updateSnooze = Duration(days: 1);

const _lastCheckKey = 'update.last_check';
String _snoozeKey(int? code) => 'update.snoozed.${code ?? 0}';

bool _running = false;
StreamSubscription<void>? _downloadSub;

@visibleForTesting
void resetAppUpdateState() {
  _running = false;
  unawaited(_downloadSub?.cancel());
  _downloadSub = null;
}

/// Offers a newer version from Google Play, if there is one.
///
/// Runs when the app opens and when it comes back after [updateRecheckAfter].
/// [manual] is the "Check for updates" link: no snooze or wait, and it says
/// so when the app is already up to date.
Future<void> checkForAppUpdate(BuildContext context, WidgetRef ref, {bool manual = false, bool onResume = false}) async {
  if (_running) return;
  _running = true;
  try {
    final prefs = ref.read(sharedPrefsProvider);
    final now = DateTime.now();
    if (onResume && !manual) {
      final last = prefs.getInt(_lastCheckKey);
      if (last != null && now.difference(DateTime.fromMillisecondsSinceEpoch(last)) < updateRecheckAfter) return;
    }
    final source = ref.read(updateSourceProvider);
    final info = await source.check();
    await prefs.setInt(_lastCheckKey, now.millisecondsSinceEpoch);
    if (!context.mounted) return;
    if (info == null) {
      if (manual) showToast(context, 'Updates come through Google Play. Open the Play Store to check.', actionLabel: tr('Open'), onAction: () => unawaited(source.openStore()));
      return;
    }
    if (info.downloaded) {
      _offerRestart(context, source);
      return;
    }
    if (!info.available) {
      if (manual) showToast(context, 'You have the latest version.');
      return;
    }
    if (!manual && !info.important && _snoozed(prefs, info.versionCode, now)) return;

    final go = await _askToUpdate(context, important: info.important);
    if (!context.mounted) return;
    if (go != true) {
      if (!info.important) await prefs.setInt(_snoozeKey(info.versionCode), now.millisecondsSinceEpoch);
      return;
    }
    await _startUpdate(context, source, info);
  } finally {
    _running = false;
  }
}

bool _snoozed(SharedPreferences prefs, int? code, DateTime now) {
  final at = prefs.getInt(_snoozeKey(code));
  return at != null && now.difference(DateTime.fromMillisecondsSinceEpoch(at)) < updateSnooze;
}

Future<void> _startUpdate(BuildContext context, UpdateSource source, UpdateCheck info) async {
  try {
    if (info.flexibleAllowed && !info.important) {
      // Watch before starting: a small update can finish very quickly.
      unawaited(_downloadSub?.cancel());
      _downloadSub = source.downloaded.take(1).listen((_) {
        if (context.mounted) _offerRestart(context, source);
      });
      if (await source.startFlexible()) {
        if (context.mounted) showToast(context, 'Downloading the update. You can keep using Warrantra.');
      } else {
        unawaited(_downloadSub?.cancel());
      }
    } else if (info.immediateAllowed) {
      await source.startImmediate();
    } else {
      await source.openStore();
    }
  } catch (_) {
    // Play couldn't start the update here: the store page always works.
    await source.openStore();
  }
}

void _offerRestart(BuildContext context, UpdateSource source) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text('The update is ready. Restart Warrantra to finish.'),
      duration: const Duration(days: 1),
      action: SnackBarAction(label: tr('Restart'), onPressed: () => unawaited(source.install())),
    ));
}

Future<bool?> _askToUpdate(BuildContext context, {required bool important}) {
  return showWSheet<bool>(
    context,
    builder: (ctx) {
      final c = ctx.w;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          Center(
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
              child: Icon(PhosphorIconsRegular.arrowCircleUp, color: c.accent, size: 28),
            ),
          ),
          const SizedBox(height: 14),
          Text(important ? 'Important update' : 'Update available', textAlign: TextAlign.center, style: ctx.t.titleLarge),
          const SizedBox(height: 6),
          Text(
            important
                ? 'This version has important fixes. Update now to keep Warrantra working as it should.'
                : 'A new version of Warrantra is ready, with the latest fixes and improvements.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, height: 1.45, color: c.textMuted),
          ),
          const SizedBox(height: 18),
          WButton('Update now', icon: PhosphorIconsRegular.downloadSimple, onPressed: () => Navigator.pop(ctx, true)),
          const SizedBox(height: 6),
          Center(child: WButton.ghost('Later', onPressed: () => Navigator.pop(ctx, false))),
        ],
      );
    },
  );
}
