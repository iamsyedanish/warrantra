// Two-factor authentication: the code step after signing in, setup with an
// authenticator app, backup codes, and the Settings page.
//
// Layout: every screen uses WScreen (centred reading width on tablets). Setup
// puts the QR code beside the steps when there is room (tablets, landscape),
// and stacks them on phones. Backup codes fill as many columns as fit.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/errors/failure.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/l10n/text.dart';
import '../../../core/router/app_router.dart' show rootNavigatorKey;
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/inputs.dart';
import '../../../core/widgets/responsive.dart';
import '../../../core/widgets/scaffold.dart';
import '../../account/presentation/account_providers.dart';
import '../domain/auth_repository.dart';
import 'session_controller.dart';

/// Width of the form column inside a screen (phones use the full width).
const double _formWidth = 460;

Widget _narrow(Widget child) => Center(
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: _formWidth),
    child: child,
  ),
);

/* -------------------------------------------------------------------------- */
/* The code step                                                              */
/* -------------------------------------------------------------------------- */

Completer<bool>? _prompting;

/// Shows the code step over the whole app (single-flight). True once passed,
/// or once a backup code turned 2FA off.
Future<bool> promptMfaCode() async {
  if (_prompting != null) return _prompting!.future;
  final c = _prompting = Completer<bool>();
  try {
    final nav = rootNavigatorKey.currentState;
    if (nav == null) {
      c.complete(false);
    } else {
      final result = await nav.push<_CodeResult>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const MfaCodeScreen()));
      c.complete(result != null && result != _CodeResult.cancelled);
      if (result == _CodeResult.backupCodeUsed) unawaited(_offerSetupAgain());
    }
  } catch (_) {
    if (!c.isCompleted) c.complete(false);
  } finally {
    _prompting = null;
  }
  return c.future;
}

enum _CodeResult { verified, backupCodeUsed, cancelled }

/// After a backup code: 2FA is off now, so offer to set it up on the new phone.
Future<void> _offerSetupAgain() async {
  // Let the sign-in land on Home first.
  await Future<void>.delayed(const Duration(milliseconds: 700));
  final ctx = rootNavigatorKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  final again = await confirmDialog(
    ctx,
    icon: PhosphorIconsRegular.shieldWarning,
    title: 'Two-factor authentication is off',
    message: 'You used a backup code, so two-factor authentication was turned off and your other backup codes stopped working. Set it up again on your new phone to keep your account protected.',
    confirm: 'Set up now',
  );
  final ctx2 = rootNavigatorKey.currentContext;
  if (again && ctx2 != null && ctx2.mounted) unawaited(GoRouter.of(ctx2).push('/settings/two-factor'));
}

class MfaCodeScreen extends ConsumerStatefulWidget {
  const MfaCodeScreen({super.key});
  @override
  ConsumerState<MfaCodeScreen> createState() => _MfaCodeScreenState();
}

class _MfaCodeScreenState extends ConsumerState<MfaCodeScreen> {
  final _code = TextEditingController();
  bool _backup = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (_busy || code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(authRepositoryProvider);
    try {
      if (_backup) {
        await repo.useBackupCode(code);
        if (mounted) Navigator.of(context).pop(_CodeResult.backupCodeUsed);
      } else {
        await repo.verifyMfa(code);
        if (mounted) Navigator.of(context).pop(_CodeResult.verified);
      }
    } on Failure catch (e) {
      if (!mounted) return;
      setState(() => _error = _codeError(e));
      _code.clear();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle() => setState(() {
    _backup = !_backup;
    _error = null;
    _code.clear();
  });

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_CodeResult.cancelled);
      },
      child: WScreen(
        title: 'Two-factor authentication',
        close: true,
        onBack: () => Navigator.of(context).pop(_CodeResult.cancelled),
        children: [
          _narrow(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                Center(child: _Badge(icon: _backup ? PhosphorIconsRegular.key : PhosphorIconsRegular.deviceMobile)),
                const SizedBox(height: 16),
                Text(_backup ? 'Enter a backup code' : 'Enter your code', textAlign: TextAlign.center, style: context.t.titleLarge),
                const SizedBox(height: 8),
                Text(
                  _backup
                      ? 'Use one of the backup codes you saved when you set up two-factor authentication. This signs you in and turns two-factor authentication off, so you can set it up on a new phone.'
                      : 'Open your authenticator app and enter the 6-digit code for Warrantra.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14.5, height: 1.45, color: c.textMuted),
                ),
                const SizedBox(height: 20),
                _CodeField(controller: _code, backup: _backup, error: _error, onComplete: _submit),
                const SizedBox(height: 4),
                WButton(_backup ? 'Use backup code' : 'Verify', loading: _busy, onPressed: _busy ? null : _submit),
                const SizedBox(height: 8),
                Center(child: WButton.ghost(_backup ? 'Use my authenticator app' : 'Use a backup code', onPressed: _busy ? null : _toggle)),
                const SizedBox(height: 16),
                Text(
                  'Lost your phone and your backup codes? Contact support@warrantra.com from your account email.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.4, color: c.textSubtle),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Words for a refused code, with what's left before the pause.
String _codeError(Failure e) {
  switch (e.code) {
    case 'mfa_code_invalid':
      final left = (e.details?['attempts_left'] as num?)?.toInt();
      final base = tr("That code didn't work. Check the time on your phone and try the newest code.");
      return left != null && left <= 3 ? '$base ${tr('$left tries left before a 15-minute pause.')}' : base;
    case 'mfa_code_used':
      return tr('That code was already used. Wait for the next code in your app.');
    case 'mfa_locked':
      return tr('Too many wrong codes. Try again in 15 minutes.');
    case 'rate_limited':
      return tr('Too many attempts. Try again in 15 minutes.');
    case 'validation_failed':
      return tr('Enter the 6-digit code');
    default:
      return tr(e.message);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon});
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(20)),
      child: Icon(icon, size: 30, color: c.accentSoftText),
    );
  }
}

/// One large field for a 6-digit code (sent as soon as it's complete) or a backup code.
class _CodeField extends StatelessWidget {
  const _CodeField({required this.controller, required this.backup, required this.onComplete, this.error, this.autoSubmit = true});
  final TextEditingController controller;
  final bool backup;
  final String? error;
  final VoidCallback onComplete;

  /// Sends as soon as 6 digits are in. Off where a button confirms a change.
  final bool autoSubmit;

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: ValueKey(backup),
            controller: controller,
            autofocus: true,
            textAlign: TextAlign.center,
            keyboardType: backup ? TextInputType.visiblePassword : TextInputType.number,
            textCapitalization: backup ? TextCapitalization.characters : TextCapitalization.none,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: backup ? null : const [AutofillHints.oneTimeCode],
            inputFormatters: backup
                ? [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\- ]')), LengthLimitingTextInputFormatter(16)]
                : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => onComplete(),
            onChanged: (v) {
              if (autoSubmit && !backup && v.length == 6) onComplete();
            },
            style: TextStyle(fontSize: backup ? 22 : 30, fontWeight: FontWeight.w600, letterSpacing: backup ? 2 : 10, fontFamily: 'monospace', color: c.text),
            decoration: InputDecoration(
              hintText: backup ? 'XXXXX-XXXXX' : '000000',
              hintStyle: TextStyle(color: c.textSubtle.withValues(alpha: 0.5)),
              semanticCounterText: '',
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: c.danger),
            ),
          ],
        ],
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Settings → Two-factor authentication                                       */
/* -------------------------------------------------------------------------- */

final mfaStatusProvider = FutureProvider.autoDispose<MfaStatus>((ref) {
  ref.watch(sessionEpochProvider);
  return ref.watch(authRepositoryProvider).mfaStatus();
});

class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key});
  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  bool _busy = false;

  Future<void> _turnOn() async {
    setState(() => _busy = true);
    final repo = ref.read(authRepositoryProvider);
    try {
      MfaEnrollment enrollment;
      try {
        enrollment = await repo.startMfaSetup();
      } on Failure catch (e) {
        if (e.code != 'reauthentication_required') rethrow;
        if (!mounted || !await confirmItsYou(context, ref)) return;
        enrollment = await repo.startMfaSetup();
      }
      if (!mounted) return;
      // Setup replaces itself with the backup codes, so they can't be skipped.
      await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => MfaSetupScreen(enrollment: enrollment)));
      ref.invalidate(mfaStatusProvider);
    } on Failure catch (e) {
      if (mounted && e.code != 'cancelled') showFailure(context, e);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newCodes() async {
    final code = await _askCode(
      context,
      title: 'New backup codes',
      message: 'Enter the 6-digit code from your authenticator app. Your current backup codes will stop working.',
      allowBackup: false,
    );
    if (code == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final codes = await ref.read(authRepositoryProvider).newBackupCodes(code.$1);
      ref.invalidate(mfaStatusProvider);
      if (mounted) await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => BackupCodesScreen(codes: codes, afterSetup: false)));
    } on Failure catch (e) {
      if (mounted) showToast(context, _codeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _turnOff() async {
    final code = await _askCode(
      context,
      title: 'Turn off two-factor authentication',
      message: 'Signing in will need only your password or Google account. Enter the 6-digit code from your authenticator app, or a backup code.',
      allowBackup: true,
      confirm: 'Turn off',
      destructive: true,
    );
    if (code == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final (value, isBackup) = code;
      await ref.read(authRepositoryProvider).disableMfa(code: isBackup ? null : value, backupCode: isBackup ? value : null);
      ref.invalidate(mfaStatusProvider);
      if (mounted) showToast(context, 'Two-factor authentication is off');
    } on Failure catch (e) {
      if (mounted) showToast(context, _codeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final status = ref.watch(mfaStatusProvider);
    return WScreen(
      title: 'Two-factor authentication',
      children: [
        Text(
          'Ask for a code from an authenticator app (like Google Authenticator, Microsoft Authenticator or 1Password) when you sign in, as well as your password or Google account. Free on every plan.',
          style: TextStyle(color: c.textMuted, height: 1.45),
        ),
        const SizedBox(height: 16),
        AsyncBody<MfaStatus>(
          value: status,
          onRetry: () => ref.invalidate(mfaStatusProvider),
          data: (s) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WGroup(
                children: [
                  WListRow(
                    icon: PhosphorIconsRegular.shieldCheck,
                    title: 'Authenticator app',
                    subtitle: s.enabled ? 'A code is needed every time you sign in' : 'Not set up',
                    caret: false,
                    trailing: s.enabled ? const WTag('On', kind: WTagKind.accent) : const WTag('Off'),
                  ),
                  if (s.enabled)
                    WListRow(
                      icon: PhosphorIconsRegular.key,
                      title: 'Backup codes',
                      subtitle: '${s.backupCodesRemaining} backup codes left',
                      onTap: _busy ? null : _newCodes,
                      trailing: Text(
                        'New codes',
                        style: TextStyle(color: c.accent, fontWeight: FontWeight.w500),
                      ),
                      caret: false,
                    ),
                ],
              ),
              const SizedBox(height: 18),
              if (!s.enabled)
                WButton('Set up two-factor authentication', icon: PhosphorIconsRegular.shieldCheck, loading: _busy, onPressed: _busy ? null : _turnOn)
              else ...[
                if (s.backupCodesRemaining <= 2) ...[
                  _Warn(
                    icon: PhosphorIconsRegular.warning,
                    text: s.backupCodesRemaining == 0
                        ? 'You have no backup codes left. Create new ones so you can still sign in if you lose your phone.'
                        : 'Only a few backup codes are left. Create new ones so you can still sign in if you lose your phone.',
                  ),
                  const SizedBox(height: 14),
                ],
                WButton.secondary('Turn off two-factor authentication', onPressed: _busy ? null : _turnOff),
                const SizedBox(height: 14),
                Text(
                  'New phone? Turn two-factor authentication off on the old phone, then set it up again on the new one.',
                  style: TextStyle(fontSize: 13, height: 1.4, color: c.textSubtle),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A warning line.
class _Warn extends StatelessWidget {
  const _Warn({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.urgentSoft, borderRadius: BorderRadius.circular(WRadius.lg)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.urgent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: c.text)),
          ),
        ],
      ),
    );
  }
}

/// Asks for an authenticator code (or, when [allowBackup], a backup code).
/// Returns (code, isBackupCode), or null when closed.
Future<(String, bool)?> _askCode(
  BuildContext context, {
  required String title,
  required String message,
  required bool allowBackup,
  String confirm = 'Continue',
  bool destructive = false,
}) {
  final ctl = TextEditingController();
  var backup = false;
  return showWSheet<(String, bool)>(
    context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setSheet) {
          void done() {
            final v = ctl.text.trim();
            if (backup ? v.length >= 10 : v.length == 6) Navigator.pop(ctx, (v, backup));
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: ctx.t.titleLarge),
              const SizedBox(height: 6),
              Text(message, style: TextStyle(fontSize: 14, height: 1.4, color: ctx.w.textMuted)),
              const SizedBox(height: 14),
              _CodeField(controller: ctl, backup: backup, onComplete: done, autoSubmit: false),
              destructive ? WButton.danger(confirm, onPressed: done) : WButton(confirm, onPressed: done),
              if (allowBackup) ...[
                const SizedBox(height: 6),
                Center(
                  child: WButton.ghost(
                    backup ? 'Use my authenticator app' : 'Use a backup code instead',
                    onPressed: () => setSheet(() {
                      backup = !backup;
                      ctl.clear();
                    }),
                  ),
                ),
              ],
            ],
          );
        },
      );
    },
  );
}

/// Proves a recent sign-in: the password if the account has one, otherwise Google.
/// True when done.
Future<bool> confirmItsYou(BuildContext context, WidgetRef ref) async {
  final me = ref.read(meProvider).value;
  final email = me?.profile.email ?? '';
  final auth = ref.read(authRepositoryProvider);
  List<String> ids;
  try {
    ids = await auth.identities();
  } catch (_) {
    ids = const ['email'];
  }
  if (!context.mounted) return false;
  final social = ids.contains('google')
      ? SocialProvider.google
      : ids.contains('apple')
      ? SocialProvider.apple
      : null;
  try {
    if (!ids.contains('email') && social != null) {
      final name = social == SocialProvider.google ? 'Google' : 'Apple';
      final ok = await confirmDialog(
        context,
        title: 'Confirm it’s you',
        message: 'For your security, sign in with $name again to turn on two-factor authentication. Choose $email.',
        confirm: 'Continue with $name',
      );
      if (!ok || me == null) return false;
      await auth.reauthenticateWithProvider(social, userId: me.profile.id);
      return true;
    }
    final pw = TextEditingController();
    final ok = await showWSheet<bool>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Confirm it’s you', style: ctx.t.titleLarge),
          const SizedBox(height: 6),
          Text('Enter your password for $email to turn on two-factor authentication.', style: TextStyle(fontSize: 14, height: 1.4, color: ctx.w.textMuted)),
          const SizedBox(height: 10),
          WField(label: 'Password', controller: pw, obscure: true, autofillHints: const [AutofillHints.password]),
          WButton('Continue', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || pw.text.isEmpty) return false;
    await auth.signIn(email: email, password: pw.text);
    return true;
  } on Failure catch (e) {
    if (context.mounted && e.code != 'cancelled') showFailure(context, e);
    return false;
  }
}

/* -------------------------------------------------------------------------- */
/* Setup                                                                      */
/* -------------------------------------------------------------------------- */

/// Once the first code turns 2FA on, it is replaced by the backup codes screen.
class MfaSetupScreen extends ConsumerStatefulWidget {
  const MfaSetupScreen({super.key, required this.enrollment});
  final MfaEnrollment enrollment;
  @override
  ConsumerState<MfaSetupScreen> createState() => _MfaSetupScreenState();
}

class _MfaSetupScreenState extends ConsumerState<MfaSetupScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// The key in groups of four, easier to type into another device.
  String get _groupedKey => RegExp('.{1,4}').allMatches(widget.enrollment.secret).map((m) => m.group(0)).join(' ');

  Future<void> _openApp() async {
    final ok = await launchUrl(Uri.parse(widget.enrollment.uri), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) {
      showToast(context, 'No authenticator app found on this phone. Install one (like Google Authenticator), or scan the QR code with another device.');
    }
  }

  Future<void> _copyKey() async {
    await Clipboard.setData(ClipboardData(text: widget.enrollment.secret));
    if (mounted) showToast(context, 'Key copied');
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (_busy || code.length != 6) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final codes = await ref.read(authRepositoryProvider).confirmMfaSetup(widget.enrollment.factorId, code);
      if (mounted) {
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => BackupCodesScreen(codes: codes, afterSetup: true)));
      }
    } on Failure catch (e) {
      if (!mounted) return;
      setState(() => _error = e.code == 'mfa_setup_expired' ? tr('Setup expired. Start again.') : _codeError(e));
      _code.clear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final qr = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(WRadius.lg),
        border: Border.all(color: c.divider),
      ),
      child: Semantics(label: tr('QR code for your authenticator app'), child: SvgPicture.string(widget.enrollment.qrSvg, width: 196, height: 196)),
    );
    final keyBox = Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(WRadius.md),
        border: Border.all(color: c.divider),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              _groupedKey,
              style: TextStyle(fontFamily: 'monospace', fontSize: 14.5, letterSpacing: 0.5, height: 1.4, color: c.text),
            ),
          ),
          IconButton(
            tooltip: tr('Copy key'),
            icon: Icon(PhosphorIconsRegular.copy, color: c.accent),
            onPressed: _copyKey,
          ),
        ],
      ),
    );

    final step1 = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Step(
          n: 1,
          title: 'Add Warrantra to your authenticator app',
          body: context.isTablet
              ? 'On this tablet, tap the button. On your phone, scan the QR code. Or type the key in by hand.'
              : 'On this phone, tap the button. On another device, scan the QR code. Or type the key in by hand.',
        ),
        const SizedBox(height: 12),
        WButton.secondary('Open in authenticator app', icon: PhosphorIconsRegular.arrowSquareOut, onPressed: _openApp),
        const SizedBox(height: 12),
        keyBox,
      ],
    );
    final step2 = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Step(n: 2, title: 'Enter the 6-digit code', body: 'The app shows a new code for Warrantra every 30 seconds.'),
        const SizedBox(height: 12),
        _CodeField(controller: _code, backup: false, error: _error, onComplete: _verify),
        WButton('Turn on', loading: _busy, onPressed: _busy ? null : _verify),
      ],
    );

    return PopScope(
      canPop: !_busy,
      child: WScreen(
        title: 'Set up two-factor authentication',
        children: [
          LayoutBuilder(
            builder: (context, box) {
              // Side by side on tablets and in landscape; stacked on phones.
              if (box.maxWidth >= 620) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    qr,
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [step1, const SizedBox(height: 24), step2]),
                    ),
                  ],
                );
              }
              return _narrow(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    step1,
                    const SizedBox(height: 16),
                    Center(child: qr),
                    const SizedBox(height: 24),
                    step2,
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title, required this.body});
  final int n;
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
          child: Text(
            '$n',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accentSoftText),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: c.text),
              ),
              const SizedBox(height: 4),
              Text(body, style: TextStyle(fontSize: 14, height: 1.4, color: c.textMuted)),
            ],
          ),
        ),
      ],
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Backup codes (shown once)                                                  */
/* -------------------------------------------------------------------------- */

class BackupCodesScreen extends StatefulWidget {
  const BackupCodesScreen({super.key, required this.codes, required this.afterSetup});
  final List<String> codes;
  final bool afterSetup;
  @override
  State<BackupCodesScreen> createState() => _BackupCodesScreenState();
}

class _BackupCodesScreenState extends State<BackupCodesScreen> {
  bool _saved = false;

  String get _asText => '${tr('Warrantra backup codes')}\n${tr('Each code works once.')}\n\n${widget.codes.join('\n')}';

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return PopScope(
      // Leaving without the tick would lose the only copy of these codes.
      canPop: _saved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) showToast(context, 'Save your backup codes, then tick the box.');
      },
      child: WScreen(
        title: 'Backup codes',
        showBack: false,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WCheckRow(value: _saved, onChanged: (v) => setState(() => _saved = v), title: 'I saved these codes somewhere safe'),
            const SizedBox(height: 4),
            WButton('Done', onPressed: _saved ? () => Navigator.of(context).pop() : null),
          ],
        ),
        children: [
          if (widget.afterSetup) ...[
            Center(child: _Badge(icon: PhosphorIconsRegular.shieldCheck)),
            const SizedBox(height: 12),
            Text('Two-factor authentication is on', textAlign: TextAlign.center, style: context.t.titleLarge),
            const SizedBox(height: 8),
          ],
          Text(
            'If you lose your phone, each of these codes signs you in once. Keep them somewhere safe, like a password manager or on paper. You won’t see them again.',
            textAlign: widget.afterSetup ? TextAlign.center : TextAlign.start,
            style: TextStyle(fontSize: 14.5, height: 1.45, color: c.textMuted),
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, box) {
              final cols = (box.maxWidth / 170).floor().clamp(2, 4);
              final w = (box.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final code in widget.codes)
                    Container(
                      width: w,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(WRadius.md),
                        border: Border.all(color: c.divider),
                      ),
                      child: SelectableText(
                        code,
                        style: TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 1, color: c.text),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: WButton.secondary(
                  'Copy',
                  icon: PhosphorIconsRegular.copy,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _asText));
                    if (context.mounted) showToast(context, 'Backup codes copied');
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: WButton.secondary(
                  'Share',
                  icon: PhosphorIconsRegular.shareNetwork,
                  onPressed: () => SharePlus.instance.share(ShareParams(text: _asText, subject: tr('Warrantra backup codes'))),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
