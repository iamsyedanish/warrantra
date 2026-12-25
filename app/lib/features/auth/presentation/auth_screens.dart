import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/errors/failure.dart';
import '../../../core/storage/secure_store.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/password.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/inputs.dart';
import '../../../core/widgets/scaffold.dart';
import '../domain/auth_repository.dart';
import 'session_controller.dart';
import 'package:warrantra/core/l10n/text.dart';
import '../../../core/widgets/legal_links.dart';
import '../../../core/widgets/responsive.dart';
import '../../capture/presentation/share_flow.dart' show SharedWaitingNote;
import 'package:warrantra/core/l10n/l10n.dart';

const _tagline = 'Keep the proof. Know the deadline. Be ready when something goes wrong.';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

/// Logo pops in with a glowing pulse, the name and tagline rise into place,
/// three short promises appear one by one, and a dotted "Restoring" line runs
/// while the session loads.
class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  @override
  void initState() {
    super.initState();
    // Tell the session check the splash is on screen (its minimum time starts now).
    WidgetsBinding.instance.addPostFrameCallback((_) => WidgetsBinding.instance.endOfFrame.then((_) => SessionController.splashPainted()));
  }

  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..forward();
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat();

  @override
  void dispose() {
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  /// 0→1 for the part of the intro between [from] and [to].
  double _part(double from, double to) => Curves.easeOutCubic.transform(
    ((_intro.value - from) / (to - from)).clamp(0.0, 1.0),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Scaffold(
      body: AnimatedBuilder(
        animation: Listenable.merge([_intro, _loop]),
        builder: (context, _) {
          final logo = _part(0, 0.45),
              name = _part(0.25, 0.6),
              tag = _part(0.4, 0.75),
              pills = _part(0.6, 1);
          final pulse = _loop.value;
          Widget rise(double t, Widget child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, 18 * (1 - t)),
              child: child,
            ),
          );
          return Stack(
            children: [
              // Slowly drifting glows in the background.
              Positioned.fill(
                child: CustomPaint(
                  painter: _SplashGlow(accent: c.accent, bg: c.bg, t: pulse),
                ),
              ),
              SafeArea(
                // Centred when it fits; scrolls on short screens (landscape).
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Logo with an expanding ring.
                            SizedBox(
                              width: 132,
                              height: 132,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Opacity(
                                    opacity: (1 - pulse) * 0.5 * logo,
                                    child: Container(
                                      width: 100 + pulse * 32,
                                      height: 100 + pulse * 32,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: c.accent,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Transform.scale(
                                    scale: 0.6 + 0.4 * logo,
                                    child: Opacity(
                                      opacity: logo,
                                      child: const WLogo(size: 108),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            rise(
                              name,
                              Text(
                                'Warrantra',
                                style: context.t.displaySmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.5,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            rise(
                              tag,
                              Text(
                                _tagline,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.5,
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                            const SizedBox(height: 22),
                            rise(
                              pills,
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final (icon, label) in const [
                                    (
                                      PhosphorIconsRegular.receipt,
                                      'Receipts kept',
                                    ),
                                    (
                                      PhosphorIconsRegular.bellRinging,
                                      'Deadlines remembered',
                                    ),
                                    (
                                      PhosphorIconsRegular.shieldCheck,
                                      'Claims made easy',
                                    ),
                                  ])
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.surface.withValues(alpha: 0.7),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: c.divider),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(icon, size: 14, color: c.accent),
                                          const SizedBox(width: 6),
                                          Text(
                                            label,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: c.text,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 32),
                            Opacity(
                              opacity: pills,
                              child: Row(
                                children: [
                                  for (var i = 0; i < 3; i++)
                                    Container(
                                      width: 7,
                                      height: 7,
                                      margin: const EdgeInsets.only(right: 5),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: c.accent.withValues(
                                          alpha:
                                              0.3 +
                                              0.7 *
                                                  (0.5 +
                                                      0.5 *
                                                          math.sin(
                                                            (pulse *
                                                                    2 *
                                                                    math.pi) -
                                                                i * 0.9,
                                                          )),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Restoring your session',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: c.textSubtle,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SplashGlow extends CustomPainter {
  _SplashGlow({required this.accent, required this.bg, required this.t});
  final Color accent, bg;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final a = t * 2 * math.pi;
    for (final (cx, cy, r, alpha, phase) in [
      (0.1, 0.25, 0.75, 0.22, 0.0),
      (0.95, 0.85, 0.6, 0.16, 2.1),
    ]) {
      final center = Offset(
        size.width * (cx + 0.04 * math.cos(a + phase)),
        size.height * (cy + 0.03 * math.sin(a + phase)),
      );
      final radius = size.width * r;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accent.withValues(alpha: alpha),
              accent.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SplashGlow old) =>
      old.t != t || old.accent != accent || old.bg != bg;
}

// ---------------------------------------------------------------------------- onboarding
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  static const seenKey = 'onboarding_seen';
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingState();
}

class _OnboardingState extends ConsumerState<OnboardingScreen> {
  final _page = PageController();
  int _i = 0;

  /// "Get started" leads new users to Create account; "Skip" goes to Sign in.
  Future<void> _finish({bool signUp = false}) async {
    await ref.read(sharedPrefsProvider).setBool(OnboardingScreen.seenKey, true);
    if (!mounted) return;
    context.go('/signin');
    if (signUp) context.push('/signup');
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final pages = [
      // 1 · Capture
      _ObPage(
        step: 'Capture',
        title: 'Snap it once.\nWe do the typing.',
        body: 'Add a purchase in seconds from a photo, a PDF or a receipt shared from your email.',
        fragment: _Fragment(
          children: [
            Row(children: [
              Icon(PhosphorIconsRegular.sparkle, size: 14, color: c.accent),
              const SizedBox(width: 6),
              Flexible(child: Text('Read from your receipt. Check, then save.', style: TextStyle(fontSize: 12, color: c.textSubtle))),
            ]),
            const SizedBox(height: 8),
            const _Field('Store', 'Best Buy'),
            const _Field('Date', 'Nov 2, 2026'),
            const _Field('Total', r'$1,249.98'),
            const SizedBox(height: 8),
            const Wrap(spacing: 6, runSpacing: 6, children: [
              WTag('Sony 65" TV', icon: PhosphorIconsRegular.television, kind: WTagKind.accent),
              WTag('Wall mount', icon: PhosphorIconsRegular.wrench, kind: WTagKind.accent),
            ]),
          ],
        ),
        points: const [
          _Point(PhosphorIconsRegular.camera, 'Photo, PDF or share-in', 'Originals are kept, so the proof is always there'),
          _Point(PhosphorIconsRegular.checkCircle, 'You confirm every field', 'Anything unclear is left empty, never guessed'),
          _Point(PhosphorIconsRegular.stack, 'One receipt, many items', 'Track the TV and the mount separately'),
        ],
      ),
      // 2 · Deadlines
      _ObPage(
        step: 'Deadlines',
        title: 'Never miss a return\nor warranty date.',
        body: 'Every item gets its dates worked out, and you get a nudge before each one passes.',
        fragment: _Fragment(
          children: [
            _ObRow('Return to Best Buy', 'Closes Nov 17', const WTag('5 days left', kind: WTagKind.urgent, icon: PhosphorIconsRegular.clock)),
            _ObRow('Sony warranty', 'Until Nov 2, 2027', const CertBadge('estimated')),
            _ObRow('Register the TV', 'Unlocks the extra year', const CertBadge('user_confirmed')),
            _ObRow('Mount coverage', 'No terms found yet', const CertBadge('unknown')),
          ],
        ),
        points: const [
          _Point(PhosphorIconsRegular.bell, 'Reminders before each date', 'At the time you pick, in your time zone'),
          _Point(PhosphorIconsRegular.sealCheck, 'Confirmed, estimated or unknown', "We never assume a 30-day return policy"),
          _Point(PhosphorIconsRegular.calendarCheck, 'A monthly digest', "What's ending soon and what's still missing"),
        ],
      ),
      // 3 · Claims
      _ObPage(
        step: 'Claims',
        title: 'Something broke?\nYou are ready.',
        body: 'Turn what you saved into a claim pack you can send to the store or the maker.',
        fragment: _Fragment(
          children: [
            Text('Claim pack', style: TextStyle(fontSize: 12, color: c.textSubtle)),
            const SizedBox(height: 4),
            Text('Sony 65" TV · screen flicker', style: TextStyle(fontWeight: FontWeight.w500, color: c.text)),
            const SizedBox(height: 8),
            for (final l in ['Model, serial and purchase date', 'Receipt and warranty terms', 'Your photos and what happened'])
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(children: [
                  Icon(PhosphorIconsBold.check, size: 14, color: c.accent),
                  const SizedBox(width: 6),
                  Flexible(child: Text(l, style: TextStyle(color: c.textMuted, fontSize: 13.5))),
                ]),
              ),
          ],
        ),
        points: const [
          _Point(PhosphorIconsRegular.firstAidKit, 'Claim pack in a tap', 'All the proof in one PDF; you review and send it'),
          _Point(PhosphorIconsRegular.chatCircleText, 'Track every claim', 'Who you contacted, what they said, what happened'),
          _Point(PhosphorIconsRegular.trophy, 'See what you got back', 'Refunds, repairs and replacements add up in Outcomes'),
        ],
        note: "Warrantra isn't insurance and can't guarantee a claim.",
      ),
      // 4 · Privacy & plans
      _ObPage(
        step: 'Your data',
        title: 'Private, and free\nto start.',
        body: 'Your receipts stay in your account. Upgrade only if you need more.',
        fragment: _Fragment(
          children: [
            const _Plan('Free', '5 items · 20 MB · reminders · export · 3 AI receipt reads to try'),
            Divider(height: 18, color: c.divider),
            const _Plan('Pro', '500 items · 1 GB · 20 AI reads a month · full claim packs', accent: true),
          ],
        ),
        points: const [
          _Point(PhosphorIconsRegular.lockSimple, 'Private to your account', 'Documents are never shared or sold'),
          _Point(PhosphorIconsRegular.shieldCheck, 'AI only with your OK', 'Turn receipt reading on or off in Settings'),
          _Point(PhosphorIconsRegular.export, 'Export any time, free', 'Take your items and files with you'),
        ],
      ),
    ];
    final last = _i == pages.length - 1;
    return Scaffold(
      body: SafeArea(
        // Tablets: a centred, readable column; phones unchanged.
        child: WMaxWidth(child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
              child: Row(children: [
                const WLogo(size: 34),
                const SizedBox(width: 8),
                Text('Warrantra', style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
                const Spacer(),
                // Keep Skip's space on the last page so the header doesn't jump.
                Visibility(
                  visible: !last,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: WButton.ghost('Skip', onPressed: last ? null : _finish),
                ),
              ]),
            ),
            Expanded(
              child: PageView(controller: _page, onPageChanged: (i) => setState(() => _i = i), children: pages),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var d = 0; d < pages.length; d++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: d == _i ? 20 : 6,
                    height: 6,
                    decoration: BoxDecoration(color: d == _i ? c.accent : c.divider, borderRadius: BorderRadius.circular(3)),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: WButton(
                last ? 'Get started, free' : 'Next',
                onPressed: () => last ? _finish(signUp: true) : _page.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut),
              ),
            ),
          ],
        )),
      ),
    );
  }
}

class _ObPage extends StatelessWidget {
  const _ObPage({required this.step, required this.title, required this.body, required this.fragment, required this.points, this.note});
  final String step, title, body;
  final String? note;
  final Widget fragment;
  final List<_Point> points;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(step.toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600, color: c.accent)),
              const SizedBox(height: 6),
              Text(title, style: context.t.headlineMedium),
              const SizedBox(height: 8),
              Text(body, style: TextStyle(fontSize: 15, height: 1.45, color: c.textMuted)),
              const SizedBox(height: 18),
              fragment,
              const SizedBox(height: 18),
              ...points,
              if (note != null) Text(note!, style: TextStyle(fontSize: 12, color: c.textSubtle)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.title, this.sub);
  final IconData icon;
  final String title, sub;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconTile(icon, size: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 1),
            Text(sub, style: TextStyle(fontSize: 13, height: 1.35, color: c.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

class _Fragment extends StatelessWidget {
  const _Fragment({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => WCard(
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );
}

/// A read-from-receipt field with its "found" check.
class _Field extends StatelessWidget {
  const _Field(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 56, child: Text(label, style: TextStyle(fontSize: 13, color: c.textSubtle))),
        Expanded(child: Text(value, style: TextStyle(fontWeight: FontWeight.w500, color: c.text))),
        Icon(PhosphorIconsBold.check, size: 14, color: c.accent),
      ]),
    );
  }
}

class _Plan extends StatelessWidget {
  const _Plan(this.name, this.detail, {this.accent = false});
  final String name, detail;
  final bool accent;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 52, child: WTag(name, kind: accent ? WTagKind.accent : WTagKind.outline)),
      const SizedBox(width: 10),
      Expanded(child: Text(detail, style: TextStyle(fontSize: 13, height: 1.4, color: c.textMuted))),
    ]);
  }
}

class _ObRow extends StatelessWidget {
  const _ObRow(this.title, this.sub, this.badge);
  final String title, sub;
  final Widget badge;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontWeight: FontWeight.w500, color: context.w.text)),
              Text(sub, style: TextStyle(fontSize: 12.5, color: context.w.textMuted)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        badge,
      ],
    ),
  );
}

// ---------------------------------------------------------------------------- sign in
bool get _appleAvailable => AppConfig.appleSignInEnabled && defaultTargetPlatform == TargetPlatform.iOS;
bool get _googleAvailable => AppConfig.googleServerClientId.isNotEmpty;

/// Continue with Google/Apple, used by Sign in and Create account. A new email
/// gets a new account. If the email already has a Warrantra account without
/// this sign-in method, its password is confirmed once and the method added.
Future<void> continueWithProvider(BuildContext context, WidgetRef ref, SocialProvider provider, {bool signUp = false}) async {
  final repo = ref.read(authRepositoryProvider);
  try {
    await repo.signInWithProvider(provider, signUp: signUp);
  } on AccountLinkRequired catch (link) {
    if (!context.mounted) return;
    final password = await _askLinkPassword(context, link);
    if (password == null) throw const Failure('cancelled', '');
    await repo.signInAndLink(link, password);
    final name = provider == SocialProvider.google ? 'Google' : 'Apple';
    if (context.mounted) showToast(context, '$name added. Next time, Continue with $name signs you straight in.');
  }
}

Future<String?> _askLinkPassword(BuildContext context, AccountLinkRequired link) async {
  final name = link.provider == SocialProvider.google ? 'Google' : 'Apple';
  final pw = TextEditingController();
  final ok = await showWSheet<bool>(context, builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('You already have an account', style: ctx.t.titleLarge),
        const SizedBox(height: 6),
        Text('${link.email} already has a Warrantra account. Enter its password once to add $name to it. '
            'After that, Continue with $name signs you straight in.',
            style: TextStyle(fontSize: 14, height: 1.4, color: ctx.w.textMuted)),
        const SizedBox(height: 10),
        WField(label: 'Password', controller: pw, obscure: true, autofillHints: const [AutofillHints.password]),
        WButton('Add $name and sign in', onPressed: () => Navigator.pop(ctx, true)),
        const SizedBox(height: 4),
        WButton.ghost('Forgot password?', onPressed: () {
          Navigator.pop(ctx, false);
          context.push('/forgot');
        }),
      ]));
  return ok == true && pw.text.isNotEmpty ? pw.text : null;
}

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});
  @override
  ConsumerState<SignInScreen> createState() => _SignInState();
}

class _SignInState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _busy;

  Future<void> _run(String key, Future<void> Function() action) async {
    setState(() => _busy = key);
    try {
      await action();
      ref.read(sessionProvider.notifier).markSignedIn();
    } catch (e) {
      // Closing the Google account picker isn't an error.
      if (!mounted) return;
      if (e is Failure && e.code == 'email_not_confirmed') {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CheckEmailView(email: _email.text.trim(), justSent: false)));
        return;
      }
      if (!(e is Failure && e.code == 'cancelled')) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final repo = ref.read(authRepositoryProvider);
    return WScreen(
      showBack: false,
      children: [
        const SizedBox(height: 20),
        const Align(alignment: Alignment.centerLeft, child: WLogo(size: 76)),
        const WHeading('Sign in', subtitle: 'Your purchases and documents stay private to your account.', large: true),
        const SharedWaitingNote(),
        // Apple sign-in is native on iOS only; Google needs its client ID in env/dev.json.
        if (_appleAvailable) ...[
          WButton.secondary(
            'Continue with Apple',
            icon: PhosphorIconsFill.appleLogo,
            loading: _busy == 'apple',
            onPressed: _busy != null ? null : () => _run('apple', () => continueWithProvider(context, ref, SocialProvider.apple)),
          ),
          const SizedBox(height: 10),
        ],
        if (_googleAvailable)
          WButton.secondary(
            'Continue with Google',
            icon: PhosphorIconsBold.googleLogo,
            loading: _busy == 'google',
            onPressed: _busy != null ? null : () => _run('google', () => continueWithProvider(context, ref, SocialProvider.google)),
          ),
        if (_appleAvailable || _googleAvailable)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Row(
              children: [
                Expanded(child: Divider(color: c.divider)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text('or with email', style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
                ),
                Expanded(child: Divider(color: c.divider)),
              ],
            ),
          ),
        AutofillGroup(
          child: Column(
            children: [
              WField(
                label: 'Email',
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
              ),
              WField(label: 'Password', controller: _password, obscure: true, autofillHints: const [AutofillHints.password]),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: WButton.ghost('Forgot password?', onPressed: () => context.push('/forgot')),
        ),
        const SizedBox(height: 8),
        WButton(
          'Sign in',
          loading: _busy == 'email',
          onPressed: _busy != null
              ? null
              : () {
                  if (_email.text.trim().isEmpty || _password.text.isEmpty) {
                    showToast(context, 'Enter your email and password.');
                    return;
                  }
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim())) {
                    showToast(context, 'Enter a valid email address.');
                    return;
                  }
                  _run('email', () => repo.signIn(email: _email.text.trim(), password: _password.text));
                },
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('New to Warrantra?', style: TextStyle(color: c.textMuted)),
            WButton.ghost('Create account', onPressed: () => context.push('/signup')),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Accounts are never merged just because two sign-in methods share an email.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: c.textSubtle),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------- sign up
class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});
  @override
  ConsumerState<SignUpScreen> createState() => _SignUpState();
}

class _SignUpState extends ConsumerState<SignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  bool _checkEmail = false;
  bool _show = false;
  bool _tried = false; // show problems only after the first attempt

  String? _provider; // which "Continue with" button is busy

  bool get _emailOk => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());
  List<String> get _problems => passwordProblems(_password.text, email: _email.text);
  bool get _matches => _password.text == _repeat.text;

  Future<void> _withProvider(SocialProvider p) async {
    setState(() => _provider = p.name);
    try {
      await continueWithProvider(context, ref, p, signUp: true);
      ref.read(sessionProvider.notifier).markSignedIn();
    } catch (e) {
      if (mounted && !(e is Failure && e.code == 'cancelled')) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _provider = null);
    }
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    if (!_emailOk) return showToast(context, 'Enter a valid email address.');
    final problems = _problems;
    if (problems.isNotEmpty) return showToast(context, '${problems.first}.');
    if (!_matches) return showToast(context, "The passwords don't match.");
    setState(() => _busy = true);
    try {
      final r = await ref.read(authRepositoryProvider).signUp(email: _email.text.trim(), password: _password.text, displayName: _name.text.trim());
      if (r.signedIn) {
        ref.read(sessionProvider.notifier).markSignedIn();
      } else {
        setState(() => _checkEmail = true);
      }
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    for (final t in [_name, _email, _password, _repeat]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    if (_checkEmail) {
      return CheckEmailView(
        email: _email.text.trim(),
        onChangeEmail: () => setState(() {
          _checkEmail = false;
          _repeat.clear();
          _password.clear();
          _tried = false;
        }),
      );
    }
    final rules = PasswordRules(_password.text);
    final extra = _password.text.isEmpty ? <String>[] : _problems.where((p) => !p.startsWith('Use at') && !p.startsWith('Include')).toList();
    final eye = IconButton(
      tooltip: tr(_show ? 'Hide password' : 'Show password'),
      icon: Icon(_show ? PhosphorIconsRegular.eyeSlash : PhosphorIconsRegular.eye, size: 20, color: c.textMuted),
      onPressed: () => setState(() => _show = !_show),
    );
    return WScreen(
      children: [
        const WHeading('Create your account', subtitle: 'Free includes 5 items, reminders, original files and export.'),
        if (_appleAvailable) ...[
          WButton.secondary(
            'Continue with Apple',
            icon: PhosphorIconsFill.appleLogo,
            loading: _provider == 'apple',
            onPressed: _busy || _provider != null ? null : () => _withProvider(SocialProvider.apple),
          ),
          const SizedBox(height: 10),
        ],
        if (_googleAvailable)
          WButton.secondary(
            'Continue with Google',
            icon: PhosphorIconsBold.googleLogo,
            loading: _provider == 'google',
            onPressed: _busy || _provider != null ? null : () => _withProvider(SocialProvider.google),
          ),
        if (_appleAvailable || _googleAvailable)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Row(children: [
              Expanded(child: Divider(color: c.divider)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text('or with email', style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
              ),
              Expanded(child: Divider(color: c.divider)),
            ]),
          ),
        AutofillGroup(
          child: Column(children: [
            WField(label: 'Name (optional)', controller: _name, autofillHints: const [AutofillHints.name], textInputAction: TextInputAction.next),
            WField(
              label: 'Email',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              error: _tried && !_emailOk ? 'Enter a valid email address' : null,
            ),
            WField(
              label: 'Password',
              controller: _password,
              obscure: !_show,
              suffix: eye,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              autofillHints: const [AutofillHints.newPassword],
            ),
          ]),
        ),
        _Rules(rules: rules, extra: extra),
        const SizedBox(height: 10),
        WField(
          label: 'Repeat password',
          controller: _repeat,
          obscure: !_show,
          onChanged: (_) => setState(() {}),
          autofillHints: const [AutofillHints.newPassword],
          error: _repeat.text.isNotEmpty && !_matches ? "Passwords don't match" : null,
          helper: _repeat.text.isNotEmpty && _matches && rules.all ? '✓ Passwords match' : null,
        ),
        const SizedBox(height: 6),
        WButton('Create account', loading: _busy, onPressed: _busy || _provider != null ? null : _submit),
        const SizedBox(height: 14),
        Text(
          "By continuing you agree to the Terms and Privacy Policy. Warrantra stores proof and dates; it isn't insurance and doesn't guarantee claims.",
          style: TextStyle(fontSize: 12, height: 1.45, color: c.textSubtle),
        ),
        const LegalLinks(imprint: false),
      ],
    );
  }
}

/// Live checklist under a new password.
class _Rules extends StatelessWidget {
  const _Rules({required this.rules, this.extra = const []});
  final PasswordRules rules;
  final List<String> extra;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    Widget row(bool ok, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Icon(ok ? PhosphorIconsFill.checkCircle : PhosphorIconsRegular.circle, size: 16, color: ok ? c.success : c.textSubtle),
            const SizedBox(width: 8),
            Text(text, style: TextStyle(fontSize: 13, color: ok ? c.text : c.textMuted)),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(left: 2, top: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        row(rules.length, 'At least $passwordMin characters'),
        row(rules.letter, 'A letter'),
        row(rules.digit, 'A number'),
        for (final e in extra)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Icon(PhosphorIconsRegular.warningCircle, size: 16, color: c.danger),
              const SizedBox(width: 8),
              Expanded(child: Text(e, style: TextStyle(fontSize: 13, color: c.danger))),
            ]),
          ),
      ]),
    );
  }
}

/// "Confirm your email" after sign-up (or a sign-in with an unconfirmed email):
/// resend the link, with a short wait between sends.
class CheckEmailView extends ConsumerStatefulWidget {
  const CheckEmailView({super.key, required this.email, this.onChangeEmail, this.justSent = true});
  final String email;
  final VoidCallback? onChangeEmail;
  /// False when reached from sign-in: nothing was sent just now, so no wait.
  final bool justSent;
  @override
  ConsumerState<CheckEmailView> createState() => _CheckEmailState();
}

class _CheckEmailState extends ConsumerState<CheckEmailView> {
  static const _wait = 60;
  late int _left = widget.justSent ? _wait : 0;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (_left > 0) _tick();
  }

  void _tick() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _left = math.max(0, _left - 1));
      if (_left == 0) t.cancel();
    });
  }

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).resendConfirmation(widget.email);
      if (!mounted) return;
      showToast(context, 'Sent. Check your inbox and spam folder.');
      setState(() => _left = _wait);
      _tick();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return WScreen(
      children: [
        const SizedBox(height: 40),
        WEmpty(
          icon: PhosphorIconsRegular.envelopeSimple,
          title: 'Confirm your email',
          message: widget.justSent
              ? 'We sent a link to ${widget.email}. Open it on any device, then come back and sign in.'
              : '${widget.email} isn\'t confirmed yet. Open the link we emailed you, or send a new one.',
        ),
        const SizedBox(height: 8),
        WButton('Go to sign in', onPressed: () => context.go('/signin')),
        const SizedBox(height: 10),
        WButton.secondary(
          _left > 0 ? 'Send again in ${_left}s' : 'Send a new link',
          loading: _busy,
          onPressed: _left > 0 || _busy ? null : _resend,
        ),
        if (widget.onChangeEmail != null) ...[
          const SizedBox(height: 4),
          Center(child: WButton.ghost('Use a different email', onPressed: widget.onChangeEmail)),
        ],
        const SizedBox(height: 14),
        Text(
          "Can't find it? Check spam or promotions. The link works once and expires after 24 hours.",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textSubtle),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------- email links
/// Opened by the links in Warrantra's emails (api.warrantra.com/auth/…).
/// A sign-up link confirms the email and signs in; a reset link signs in and
/// asks for a new password.
class EmailLinkScreen extends ConsumerStatefulWidget {
  const EmailLinkScreen({super.key, required this.tokenHash, required this.type});
  final String? tokenHash;
  final String type; // signup | email | recovery
  @override
  ConsumerState<EmailLinkScreen> createState() => _EmailLinkState();
}

class _EmailLinkState extends ConsumerState<EmailLinkScreen> {
  String? _error;
  bool _verified = false;
  bool _busy = false;
  bool _show = false;
  bool _done = false;
  final _password = TextEditingController();
  final _repeat = TextEditingController();

  bool get _reset => widget.type == 'recovery';

  @override
  void initState() {
    super.initState();
    _verify();
  }

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final t = widget.tokenHash;
    if (t == null || t.isEmpty) {
      setState(() => _error = 'This link is incomplete. Open it again from the email.');
      return;
    }
    setState(() => _error = null);
    try {
      await ref.read(authRepositoryProvider).verifyEmailLink(t, widget.type);
      if (mounted) setState(() => _verified = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is Failure && e.message.isNotEmpty ? e.message : "This link didn't work. Request a new one from the app.");
    }
  }

  Future<void> _savePassword() async {
    final problems = passwordProblems(_password.text);
    if (problems.isNotEmpty) return showToast(context, '${problems.first}.');
    if (_password.text != _repeat.text) return showToast(context, "The passwords don't match.");
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).setPassword(_password.text);
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _continue() {
    ref.read(sessionProvider.notifier).markSignedIn();
    // Link screens are left alone by the router's sign-in redirect, so move on here.
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    if (_error != null) {
      return WScreen(showBack: false, children: [
        const SizedBox(height: 40),
        WEmpty(
          icon: PhosphorIconsRegular.linkBreak,
          title: "This link didn't work",
          message: _error!,
        ),
        const SizedBox(height: 8),
        WButton(_reset ? 'Request a new link' : 'Go to sign in', onPressed: () => context.go(_reset ? '/forgot' : '/signin')),
      ]);
    }
    if (!_verified) {
      return WScreen(showBack: false, children: [
        const SizedBox(height: 120),
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 16),
        Center(child: Text(_reset ? 'Opening your reset link…' : 'Confirming your email…', style: TextStyle(color: c.textMuted))),
      ]);
    }
    if (!_reset || _done) {
      return WScreen(showBack: false, children: [
        const SizedBox(height: 40),
        WEmpty(
          icon: PhosphorIconsRegular.checkCircle,
          title: _done ? 'Password changed' : 'Your email is confirmed',
          message: _done ? "You're signed in with your new password." : "You're signed in and ready to go.",
        ),
        const SizedBox(height: 8),
        WButton('Continue', onPressed: _continue),
      ]);
    }
    final rules = PasswordRules(_password.text);
    final eye = IconButton(
      tooltip: tr(_show ? 'Hide password' : 'Show password'),
      icon: Icon(_show ? PhosphorIconsRegular.eyeSlash : PhosphorIconsRegular.eye, size: 20, color: c.textMuted),
      onPressed: () => setState(() => _show = !_show),
    );
    final matches = _password.text == _repeat.text;
    return WScreen(showBack: false, children: [
      const WHeading('Set a new password', subtitle: "Choose a password you don't use anywhere else."),
      AutofillGroup(
        child: Column(children: [
          WField(
            label: 'New password',
            controller: _password,
            obscure: !_show,
            suffix: eye,
            onChanged: (_) => setState(() {}),
            autofillHints: const [AutofillHints.newPassword],
          ),
        ]),
      ),
      _Rules(rules: rules),
      const SizedBox(height: 10),
      WField(
        label: 'Repeat new password',
        controller: _repeat,
        obscure: !_show,
        onChanged: (_) => setState(() {}),
        error: _repeat.text.isNotEmpty && !matches ? "Passwords don't match" : null,
        helper: _repeat.text.isNotEmpty && matches && rules.all ? '✓ Passwords match' : null,
      ),
      const SizedBox(height: 6),
      WButton('Save new password', loading: _busy, onPressed: _busy ? null : _savePassword),
    ]);
  }
}

// ---------------------------------------------------------------------------- forgot password
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});
  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotState();
}

class _ForgotState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  bool _sent = false;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    if (_sent) {
      return WScreen(
        children: [
          const SizedBox(height: 40),
          WEmpty(
            icon: PhosphorIconsRegular.envelopeSimple,
            title: 'Check your email',
            message: 'If an account uses ${_email.text.trim()}, a reset link is on its way. It expires in 1 hour.',
            action: WButton.secondary('Back to sign in', onPressed: () => context.go('/signin'), expand: false),
          ),
        ],
      );
    }
    return WScreen(
      children: [
        const WHeading('Reset password', subtitle: "We'll email a link to set a new password."),
        WField(label: 'Email', controller: _email, keyboardType: TextInputType.emailAddress),
        WButton(
          'Send reset link',
          loading: _busy,
          onPressed: () async {
            if (!_email.text.contains('@')) return showToast(context, 'Enter your email address.');
            setState(() => _busy = true);
            try {
              await ref.read(authRepositoryProvider).sendPasswordReset(_email.text.trim());
            } on Failure catch (f) {
              if (f.isOffline && mounted) return showFailure(context, f);
            } finally {
              if (mounted) setState(() => _busy = false);
            }
            if (mounted) setState(() => _sent = true);
          },
        ),
      ],
    );
  }
}

