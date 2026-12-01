import 'package:flutter/material.dart' hide Text;
import 'package:url_launcher/url_launcher.dart';
import 'package:warrantra/core/l10n/text.dart';

import '../config/app_config.dart';
import '../theme/tokens.dart';
import 'buttons.dart';

/// Privacy policy · Terms · Legal notice, opening the website page in the app's language.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key, this.imprint = true});

  /// The legal notice (Impressum / mentions légales); off where space is tight.
  final bool imprint;

  static void open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final dot = Text('·', style: TextStyle(color: context.w.textSubtle));
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
      WButton.ghost('Privacy policy', onPressed: () => open(AppConfig.privacyUrl)),
      dot,
      WButton.ghost('Terms', onPressed: () => open(AppConfig.termsUrl)),
      if (imprint) ...[dot, WButton.ghost('Legal notice', onPressed: () => open(AppConfig.imprintUrl))],
    ]);
  }
}
