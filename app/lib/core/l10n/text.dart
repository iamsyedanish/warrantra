/// Flutter's [Text], translated as it is drawn.
///
/// Files import `package:flutter/material.dart` with `hide Text` and use this
/// one, so every label in the app follows the chosen language without each
/// string being wrapped by hand. Still usable as `const Text('…')`.
library;

import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart';

import 'l10n.dart';

class Text extends StatelessWidget {
  const Text(
    String this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
    this.textScaler,
  }) : textSpan = null;

  const Text.rich(
    InlineSpan this.textSpan, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
    this.textScaler,
  }) : data = null;

  final String? data;
  final InlineSpan? textSpan;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final String? semanticsLabel;
  final TextScaler? textScaler;

  @override
  Widget build(BuildContext context) {
    final span = textSpan;
    if (span != null) {
      return m.Text.rich(_translate(span), style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow, softWrap: softWrap, semanticsLabel: semanticsLabel, textScaler: textScaler);
    }
    return m.Text(tr(data!), style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow, softWrap: softWrap, semanticsLabel: semanticsLabel, textScaler: textScaler);
  }

  static InlineSpan _translate(InlineSpan s) {
    if (s is! TextSpan) return s;
    return TextSpan(
      text: s.text == null ? null : tr(s.text!),
      style: s.style,
      recognizer: s.recognizer,
      semanticsLabel: s.semanticsLabel,
      children: s.children?.map(_translate).toList(),
    );
  }
}
