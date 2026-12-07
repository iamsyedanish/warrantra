import '../../../core/network/api_client.dart';
import '../../../core/utils/format.dart';
import '../domain/recalls.dart';

class RecallsRepositoryImpl implements RecallsRepository {
  RecallsRepositoryImpl(this._api);
  final ApiClient _api;

  static RecallMatch fromJson(Json j) {
    final r = j.m('product_recalls');
    final i = j.m('items');
    return RecallMatch(
      id: j.str('id'),
      itemId: j.str('item_id'),
      itemName: i.str('name'),
      itemBrand: i.s('brand'),
      itemModel: i.s('model_number'),
      strength: j.str('strength', 'name'),
      state: j.str('state', 'open'),
      recall: Recall(
        source: r.str('source'),
        region: r.str('region', 'US'),
        title: r.str('title'),
        publishedOn: r.s('published_on'),
        brand: r.s('brand'),
        productName: r.s('product_name'),
        productType: r.s('product_type'),
        models: [for (final m in (r['models'] is List ? r['models'] as List : const [])) '$m'],
        hazard: r.s('hazard'),
        remedy: r.s('remedy'),
        riskLevel: r.s('risk_level'),
        url: r.s('url'),
        imageUrl: r.s('image_url'),
      ),
    );
  }

  @override
  Future<List<RecallMatch>> list({String? itemId}) async {
    final rows = await _api.get<dynamic>('/recalls', query: {'item_id': ?itemId});
    return (rows is List ? rows : const []).whereType<Map>().map((m) => fromJson(Map<String, dynamic>.from(m))).toList();
  }

  @override
  Future<RecallMatch> get(String id) async => fromJson(await _api.get<Json>('/recalls/$id'));

  @override
  Future<void> decide(String id, String state) async {
    await _api.post<Json>('/recalls/$id/decision', body: {'state': state});
  }
}
