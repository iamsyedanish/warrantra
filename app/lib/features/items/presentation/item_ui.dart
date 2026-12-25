import 'package:flutter/widgets.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/utils/format.dart';
import '../domain/items.dart';

/// Icon for an item, from its category or name (prototype uses product-like icons).
IconData itemIcon({String? category, String? name}) {
  final n = (name ?? '').toLowerCase();
  bool has(List<String> w) => w.any(n.contains);
  if (has(['airpod', 'headphone', 'earbud', 'speaker', 'soundbar'])) return PhosphorIconsRegular.headphones;
  if (has(['tv', 'television', 'monitor', 'display'])) return PhosphorIconsRegular.television;
  if (has(['washer', 'washing'])) return PhosphorIconsRegular.washingMachine;
  if (has(['dryer'])) return PhosphorIconsRegular.wind;
  if (has(['vacuum', 'dyson', 'broom'])) return PhosphorIconsRegular.broom;
  if (has(['laptop', 'macbook', 'computer', 'pc'])) return PhosphorIconsRegular.laptop;
  if (has(['phone', 'iphone', 'pixel', 'galaxy'])) return PhosphorIconsRegular.deviceMobile;
  if (has(['tablet', 'ipad'])) return PhosphorIconsRegular.deviceTablet;
  if (has(['watch'])) return PhosphorIconsRegular.watch;
  if (has(['camera'])) return PhosphorIconsRegular.camera;
  if (has(['drill', 'saw', 'tool', 'dewalt', 'makita', 'milwaukee', 'ryobi'])) return PhosphorIconsRegular.wrench;
  if (has(['mixer', 'blender', 'kettle', 'espresso', 'coffee', 'toaster', 'oven', 'microwave', 'fryer', 'airfryer', 'air fryer', 'cooker'])) return PhosphorIconsRegular.cookingPot;
  if (has(['fridge', 'refrigerator', 'freezer'])) return PhosphorIconsRegular.snowflake;
  if (has(['console', 'playstation', 'xbox', 'switch'])) return PhosphorIconsRegular.gameController;
  return switch (category) {
    'audio' => PhosphorIconsRegular.headphones,
    'appliances' => PhosphorIconsRegular.washingMachine,
    'computers' => PhosphorIconsRegular.laptop,
    'phones_tablets' => PhosphorIconsRegular.deviceMobile,
    'gaming' => PhosphorIconsRegular.gameController,
    'cameras' => PhosphorIconsRegular.camera,
    'furniture' => PhosphorIconsRegular.armchair,
    'tools' => PhosphorIconsRegular.wrench,
    'automotive' => PhosphorIconsRegular.car,
    'kitchen' => PhosphorIconsRegular.cookingPot,
    'wearables' => PhosphorIconsRegular.watch,
    'electronics' => PhosphorIconsRegular.plug,
    'home' => PhosphorIconsRegular.house,
    _ => PhosphorIconsRegular.package,
  };
}

IconData docIcon(String? fileType, String? mime) {
  if (mime == 'application/pdf') return PhosphorIconsRegular.filePdf;
  return switch (fileType) {
    'receipt' => PhosphorIconsRegular.receipt,
    'warranty_card' => PhosphorIconsRegular.certificate,
    'manual' => PhosphorIconsRegular.bookOpen,
    'product_photo' => PhosphorIconsRegular.image,
    'claim_evidence' => PhosphorIconsRegular.camera,
    'registration' => PhosphorIconsRegular.clipboardText,
    _ => PhosphorIconsRegular.file,
  };
}

/// A category's name in the app language. Looked up as "Category: Home" so it
/// can't be confused with the Home tab or with names people typed.
String categoryLabel(String name) {
  final key = 'Category: $name';
  final t = tr(key);
  return t == key ? name : t;
}

/// Timeline lines come from the server in English, built around the store or
/// provider name.
String timelineLabel(TimelineEvent e) {
  for (final (prefix, suffix) in const [('Purchased at ', ''), ('Bought at ', ''), ('', ' coverage starts'), ('', ' coverage ends'), ('', ' added')]) {
    if (e.label.length <= prefix.length + suffix.length || !e.label.startsWith(prefix) || !e.label.endsWith(suffix)) continue;
    return trf('$prefix{0}$suffix', [tr(e.label.substring(prefix.length, e.label.length - suffix.length))]);
  }
  // "Repair — Bosch Service"
  final dash = e.label.indexOf(' — ');
  if (e.kind == 'service' && dash > 0) return '${tr(e.label.substring(0, dash))}${e.label.substring(dash)}';
  return tr(e.label);
}

/// A receipt read's own warnings, such as "line 2 amount: amount could not be
/// verified, left blank". The server writes them in English.
String readWarning(String w) {
  final colon = w.indexOf(': ');
  if (colon < 1 || L10n.lang == AppLang.en) return tr(w);
  final field = w.substring(0, colon), problem = w.substring(colon + 2);
  final known = tr(problem);
  if (known == problem) return tr(w); // the AI's own remark
  return '${tr(field[0].toUpperCase() + field.substring(1))}${L10n.lang == AppLang.fr ? ' : ' : ': '}$known';
}

const coverageTypeLabels = {
  'manufacturer': 'Manufacturer',
  'retailer': 'Retailer',
  'extended': 'Extended',
  'protection_plan': 'Protection plan',
  'credit_card': 'Card benefit',
  'statutory_note': 'Note',
  'other': 'Other',
};

String coverageTitle(Warranty w) {
  final type = coverageTypeLabels[w.coverageType] ?? 'Coverage';
  return switch (w.termKind) {
    'duration' => '${w.durationMonths ?? '?'}-month ${type.toLowerCase()} coverage',
    'fixed_date' => '$type coverage',
    'lifetime' => 'Lifetime $type coverage',
    'conditional' => 'Conditional $type coverage',
    _ => '$type coverage · terms unknown',
  };
}

String coverageTerm(Warranty w) => switch (w.termKind) {
      'duration' => 'Duration · ${w.durationMonths} month${w.durationMonths == 1 ? '' : 's'} from ${w.startAnchor == 'delivery_date' ? 'delivery' : w.startAnchor == 'custom' ? 'a set date' : 'purchase'}',
      'fixed_date' => 'Fixed end date',
      'lifetime' => 'Lifetime · no end date',
      'conditional' => w.conditions ?? 'Conditional terms',
      _ => 'No terms recorded',
    };

String coverageRange(Warranty w) {
  if (w.endDate == null) return w.termKind == 'lifetime' ? 'No end date' : 'End date unknown';
  return '${w.startDate == null ? 'Start unknown' : fmtDate(w.startDate)} → ${fmtDate(w.endDate)}';
}

/// Elapsed share of the coverage term (for the progress bar), or null.
double? coverageProgress(Warranty w) {
  final s = parseDate(w.startDate), e = parseDate(w.endDate);
  if (s == null || e == null) return null;
  final total = e.difference(s).inDays;
  if (total <= 0) return 1;
  return (DateTime.now().difference(s).inDays / total).clamp(0, 1).toDouble();
}

String returnAnchorLabel(String a) => switch (a) {
      'purchase_date' => 'purchase',
      'delivery_date' => 'delivery',
      'custom' => 'a set date',
      _ => 'an unknown date',
    };

String returnMeaning(String basis) => switch (basis) {
      'request_by' => 'Start the return by',
      'postmark_by' => 'Postmarked by',
      'merchant_receipt_by' => 'Received by the store by',
      _ => 'Deadline',
    };

String returnStateLabel(String s) => switch (s) {
      'not_started' => 'Not started',
      'initiated' => 'Return started',
      'shipped' => 'Shipped back',
      'received_by_merchant' => 'Received by store',
      'refunded' => 'Refund received',
      'rejected' => 'Rejected by store',
      _ => 'Cancelled',
    };

const lifecycleLabels = {'owned': 'Owned', 'returned': 'Returned', 'sold': 'Sold', 'gifted': 'Gifted', 'lost': 'Lost', 'disposed': 'Disposed'};

/// One-line status for an item row, most urgent first.
(String, bool) itemStatus(ItemSummary it) {
  final ret = daysUntil(it.nextReturnDeadline);
  if (ret != null && ret >= 0) return ('Return window ends ${relativeDays(ret)}', ret <= 3);
  final reg = daysUntil(it.nextRegistrationDeadline);
  if (it.registrationPending && reg != null && reg >= 0) return ('Registration due ${relativeDays(reg)}', reg <= 3);
  final cov = daysUntil(it.nearestCoverageEnd);
  if (cov != null && cov >= 0) return ('Coverage ends ${fmtDate(it.nearestCoverageEnd)}', cov <= 30);
  if (it.lifecycle != 'owned') return (lifecycleLabels[it.lifecycle] ?? it.lifecycle, false);
  if (it.coverageCount == 0) return ('Coverage unknown', false);
  if (it.hasUnconfirmedCoverage) return ('Coverage estimated', false);
  return ('No upcoming deadlines', false);
}
