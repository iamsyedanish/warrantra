/// A public safety recall (US CPSC or EU Safety Gate).
class Recall {
  const Recall({
    required this.source,
    required this.region,
    required this.title,
    this.publishedOn,
    this.brand,
    this.productName,
    this.productType,
    this.models = const [],
    this.hazard,
    this.remedy,
    this.riskLevel,
    this.url,
    this.imageUrl,
  });
  final String source, region, title;
  final String? publishedOn, brand, productName, productType, hazard, remedy, riskLevel, url, imageUrl;
  final List<String> models;

  String get authority => region == 'US' ? 'US Consumer Product Safety Commission' : 'EU Safety Gate';
}

/// One of the person's items that a recall may affect.
class RecallMatch {
  const RecallMatch({
    required this.id,
    required this.itemId,
    required this.itemName,
    this.itemBrand,
    this.itemModel,
    required this.strength,
    required this.state,
    required this.recall,
  });
  final String id, itemId, itemName, strength, state;
  final String? itemBrand, itemModel;
  final Recall recall;

  /// The model number or barcode matches; otherwise only brand and product.
  bool get likely => strength == 'model';
  bool get confirmed => state == 'mine';
  bool get open => state == 'open';
}

abstract interface class RecallsRepository {
  /// Open and confirmed matches; for one item when [itemId] is given.
  Future<List<RecallMatch>> list({String? itemId});
  Future<RecallMatch> get(String id);

  /// 'mine', 'not_mine', 'resolved' or back to 'open'.
  Future<void> decide(String id, String state);
}
