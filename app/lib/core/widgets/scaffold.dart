import 'package:flutter/material.dart' hide Text;

import 'shimmer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../errors/failure.dart';
import '../theme/tokens.dart';
import 'buttons.dart';
import 'display.dart';
import 'responsive.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/l10n/text.dart';

/// Standard pushed screen: back/close button, title, optional actions,
/// scrollable body and a pinned bottom action area.
class WScreen extends StatelessWidget {
  const WScreen({
    super.key,
    this.title,
    required this.children,
    this.bottom,
    this.actions = const [],
    this.close = false,
    this.padding,
    this.onBack,
    this.scroll = true,
    this.showBack = true,
    this.wide = false,
  });

  final String? title;
  final List<Widget> children;
  final Widget? bottom;
  final List<Widget> actions;
  final bool close;
  final EdgeInsets? padding;
  final VoidCallback? onBack;
  final bool scroll;
  final bool showBack;

  /// On tablets: use the wider main-tab width instead of reading width.
  final bool wide;

  /// Builds the guide (help) button shown on the right of every screen header.
  /// Set once at startup by the app; null hides it.
  static Widget? Function(BuildContext context)? guideButton;

  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final body = Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    // Tablets: header, content and bottom bar share one centred width.
    final maxW = wide ? WBreak.wide : WBreak.reading;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            WMaxWidth(
              maxWidth: maxW,
              child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                children: [
                  if (showBack)
                    WIconButton(
                      close ? PhosphorIconsRegular.x : PhosphorIconsRegular.caretLeft,
                      tooltip: tr(close ? 'Close' : 'Back'),
                      onPressed: onBack ?? () => context.canPop() ? context.pop() : context.go('/home'),
                    ),
                  Expanded(
                    child: Text(
                      title ?? '',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: c.text),
                    ),
                  ),
                  ...() {
                    final guide = WScreen.guideButton?.call(context);
                    if (actions.isEmpty) return [if (guide != null) guide else if (showBack) const SizedBox(width: 40)];
                    // Natural size on the right; shrinks only when it can't fit
                    // (very large text on a small phone), never drifts inward.
                    return [
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.6),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [...actions, ?guide]),
                        ),
                      ),
                    ];
                  }(),
                ],
              ),
            ),
            ),
            Expanded(child: scroll ? SingleChildScrollView(child: WMaxWidth(maxWidth: maxW, child: body)) : WMaxWidth(maxWidth: maxW, child: body)),
            if (bottom != null)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                decoration: BoxDecoration(
                  color: c.bg,
                  border: Border(top: BorderSide(color: c.divider)),
                ),
                child: WMaxWidth(maxWidth: maxW, child: bottom!),
              ),
          ],
        ),
      ),
    );
  }
}

/// Big heading block used at the top of most screens.
class WHeading extends StatelessWidget {
  const WHeading(this.title, {super.key, this.overline, this.subtitle, this.large = false});
  final String title;
  final String? overline;
  final String? subtitle;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (overline != null) ...[Text(overline!, style: TextStyle(fontSize: 13, color: c.textMuted)), const SizedBox(height: 4)],
          Text(title, style: large ? context.t.headlineMedium : context.t.headlineSmall),
          if (subtitle != null) ...[const SizedBox(height: 6), Text(subtitle!, style: TextStyle(fontSize: 14.5, height: 1.5, color: c.textMuted))],
        ],
      ),
    );
  }
}

/// Renders an AsyncValue with consistent loading / error (with retry) states.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.data, this.onRetry, this.loading});
  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final VoidCallback? onRetry;
  final Widget? loading;

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: data,
      // Shimmering placeholders instead of a spinner.
      loading: () => loading ?? const WSkeletonList(),
      error: (e, _) => ErrorView(failure: e is Failure ? e : Failure.unknown, onRetry: onRetry),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.failure, this.onRetry});
  final Failure failure;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) {
    return WEmpty(
      icon: failure.isOffline ? PhosphorIconsRegular.cloudSlash : PhosphorIconsRegular.warningCircle,
      title: failure.isOffline ? "You're offline" : "Couldn't load this",
      message: failure.message,
      action: onRetry == null ? null : WButton.secondary('Try again', onPressed: onRetry, expand: false),
    );
  }
}

/// Feedback helpers.
/// [actionLabel] adds a button (like "Undo") that runs [onAction].
void showToast(BuildContext context, String message, {String? actionLabel, VoidCallback? onAction}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      action: actionLabel == null || onAction == null ? null : SnackBarAction(label: tr(actionLabel), onPressed: onAction),
      duration: Duration(seconds: actionLabel == null ? 4 : 6),
      // A snack bar with a button would otherwise stay until tapped, covering
      // the buttons at the bottom of the screen.
      persist: false,
    ));
}

void showFailure(BuildContext context, Object error) {
  showToast(context, error is Failure ? error.message : Failure.unknown.message);
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool destructive = false,
  IconData? icon,
}) async {
  final c = context.w;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: icon == null ? null : Icon(icon, color: c.accent),
      title: Text(title, style: ctx.t.titleLarge),
      content: Text(message, style: TextStyle(fontSize: 14.5, height: 1.5, color: c.textMuted)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text('Cancel', style: TextStyle(color: c.textMuted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            confirm,
            style: TextStyle(color: destructive ? c.danger : c.accent, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  return ok ?? false;
}

Future<T?> showWSheet<T>(BuildContext context, {required Widget Function(BuildContext) builder}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Tablets: a comfortable sheet in the middle, not stretched edge to edge.
    constraints: context.isTablet ? const BoxConstraints(maxWidth: 640) : null,
    // Over the whole app, not inside a tab: covers the tab bar and Pip's button.
    useRootNavigator: true,
    // useSafeArea only protects the top and sides. Keep the content above the
    // system navigation bar (3-button or gesture) and above the keyboard.
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      final bottom = mq.viewInsets.bottom > mq.viewPadding.bottom ? mq.viewInsets.bottom : mq.viewPadding.bottom;
      // Scrolls when taller than the screen (landscape, large text).
      return SingleChildScrollView(
        child: Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom), child: builder(ctx)),
      );
    },
  );
}

/// Caps the app at [maxWidth] and centres it on wide screens (tablets,
/// landscape). Phones are untouched. Layout inside sees the capped width.
class ResponsiveFrame extends StatelessWidget {
  const ResponsiveFrame({super.key, required this.child, this.maxWidth = 600});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Tablets get their own layout (side navigation, wider content); each
    // screen sizes itself. Phones, in either orientation, keep this cap.
    if (context.isTablet) return child;
    if (mq.size.width <= maxWidth) return child;
    final c = context.w;
    return ColoredBox(
      color: c.bg,
      child: Center(
        child: SizedBox(
          width: maxWidth,
          child: MediaQuery(data: mq.copyWith(size: Size(maxWidth, mq.size.height)), child: child),
        ),
      ),
    );
  }
}

/// A "⋯" menu entry with an icon, in the app's style.
PopupMenuItem<T> wMenuItem<T>(BuildContext context, T value, IconData icon, String label, {bool danger = false}) {
  final c = context.w;
  final color = danger ? c.danger : c.text;
  return PopupMenuItem<T>(
    value: value,
    height: 46,
    child: Row(children: [
      Icon(icon, size: 20, color: danger ? c.danger : c.textMuted),
      const SizedBox(width: 12),
      Flexible(child: Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: color))),
    ]),
  );
}
