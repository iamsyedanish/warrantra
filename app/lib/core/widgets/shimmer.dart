import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Makes its child shimmer: a soft band of light sweeps across the grey
/// placeholder shapes while the real content loads.
class WShimmer extends StatefulWidget {
  const WShimmer({super.key, required this.child});
  final Widget child;
  @override
  State<WShimmer> createState() => _WShimmerState();
}

class _WShimmerState extends State<WShimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = context.w;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? Colors.white.withValues(alpha: 0.07) : w.text.withValues(alpha: 0.07);
    final shine = dark ? Colors.white.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.9);
    // Tests pump frames forever with a repeating animation; keep it still there.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return ColorFiltered(colorFilter: ColorFilter.mode(base, BlendMode.srcIn), child: widget.child);
    }
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [base, base, shine, base, base],
            stops: [0, (t - 0.25).clamp(0.0, 1.0), t.clamp(0.0, 1.0), (t + 0.25).clamp(0.0, 1.0), 1],
            transform: const GradientRotation(0.25),
          ).createShader(Rect.fromLTWH(-rect.width * 0.5, 0, rect.width * 2, rect.height)),
          child: child,
        );
      },
    );
  }
}

/// One rounded placeholder block. Inside [WShimmer] it takes the shimmer.
class WBone extends StatelessWidget {
  const WBone({super.key, this.width, this.height = 12, this.radius = 6});
  final double? width;
  final double height, radius;
  @override
  Widget build(BuildContext context) =>
      Container(width: width, height: height, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radius)));
}

/// A card-shaped placeholder: icon tile, title line, sub line.
class WSkeletonRow extends StatelessWidget {
  const WSkeletonRow({super.key, this.lines = 2});
  final int lines;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(WRadius.lg), border: Border.all(color: Colors.white, width: 1.2)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const WBone(width: 40, height: 40, radius: 12),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const FractionallySizedBox(widthFactor: 0.62, child: WBone(height: 14)),
            for (var i = 1; i < lines; i++) ...[
              const SizedBox(height: 9),
              FractionallySizedBox(widthFactor: i.isOdd ? 0.85 : 0.45, child: const WBone(height: 10)),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// The default loading state for lists and detail bodies.
class WSkeletonList extends StatelessWidget {
  const WSkeletonList({super.key, this.rows = 4, this.header = false});
  final int rows;
  final bool header;
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      // Short spaces (landscape, small phones) just show fewer rows.
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        primary: false,
        child: WShimmer(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (header) ...[
            const WBone(height: 120, radius: 20),
            const SizedBox(height: 18),
            const FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: 0.3, child: WBone(height: 10)),
            const SizedBox(height: 12),
          ],
          for (var i = 0; i < rows; i++) WSkeletonRow(lines: i.isEven ? 3 : 2),
          ]),
        ),
      ),
    );
  }
}

/// A whole screen still loading: app bar space plus a shimmering body.
class WLoadingPage extends StatelessWidget {
  const WLoadingPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            WShimmer(
              child: Row(children: const [
                WBone(width: 28, height: 28, radius: 8),
                Spacer(),
                WBone(width: 120, height: 14),
                Spacer(),
                WBone(width: 28, height: 28, radius: 14),
              ]),
            ),
            const SizedBox(height: 22),
            const WSkeletonList(rows: 4, header: true),
          ]),
        ),
      ),
    );
  }
}
