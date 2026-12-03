import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Tablet layout helpers. Phones (including phones in landscape) keep the
/// exact phone layout: a device counts as a tablet only when its *shorter*
/// side is at least 600 dp, the usual Android/iPad split.
class WBreak {
  const WBreak._();

  /// Shorter side at or above this: a tablet.
  static const tablet = 600.0;

  /// Readable width for forms, details and settings on a tablet.
  static const reading = 760.0;

  /// Width for the main tabs (Home, Items, Vault) on a tablet.
  static const wide = 1180.0;
}

extension WResponsive on BuildContext {
  /// True on tablets in either orientation; false on every phone.
  bool get isTablet => MediaQuery.sizeOf(this).shortestSide >= WBreak.tablet;
}

/// Centres its child and caps its width on tablets. On phones it does nothing.
class WMaxWidth extends StatelessWidget {
  const WMaxWidth({super.key, required this.child, this.maxWidth = WBreak.reading});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (!context.isTablet) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
    );
  }
}

/// Cards side by side when there's room (tablets), one per row otherwise.
/// On phones it is exactly a Column, so phone layouts don't change.
class WGrid extends StatelessWidget {
  const WGrid({super.key, required this.children, this.minTileWidth = 340, this.spacing = 12, this.runSpacing = 12});
  final List<Widget> children;
  final double minTileWidth, spacing, runSpacing;

  @override
  Widget build(BuildContext context) {
    Widget stacked() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: runSpacing), children[i]],
        ]);
    if (!context.isTablet || children.isEmpty) return stacked();
    return LayoutBuilder(builder: (context, box) {
      final cols = math.max(1, ((box.maxWidth + spacing) / (minTileWidth + spacing)).floor());
      if (cols == 1) return stacked();
      final tile = (box.maxWidth - spacing * (cols - 1)) / cols;
      // Rows of equal-height tiles, so cards line up neatly.
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        final slice = children.sublist(i, math.min(i + cols, children.length));
        rows.add(Padding(
          padding: EdgeInsets.only(bottom: i + cols < children.length ? runSpacing : 0),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var j = 0; j < cols; j++) ...[
                if (j > 0) SizedBox(width: spacing),
                SizedBox(width: tile, child: j < slice.length ? slice[j] : const SizedBox.shrink()),
              ],
            ]),
          ),
        ));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
    });
  }
}

/// Two columns side by side on a wide tablet screen, stacked otherwise.
class WTwoColumns extends StatelessWidget {
  const WTwoColumns({super.key, required this.left, required this.right, this.minWidth = 880, this.gap = 24});
  final List<Widget> left, right;
  final double minWidth, gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      if (!context.isTablet || box.maxWidth < minWidth) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
        SizedBox(width: gap),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
      ]);
    });
  }
}
