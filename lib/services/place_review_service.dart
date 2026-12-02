import 'poi_suggestion_service.dart';

/// Lugar cuya retroalimentación colectiva el motor congeló por una ráfaga de señales negativas,
/// sobre todo de cuentas nuevas (protección contra review bombing).
class PlaceUnderReview {
  final String poiId;
  final String name;
  final int recentNegatives;
  final double baseline;
  final double newAccountsShare;
  final double boost;
  final double stableBoost;

  const PlaceUnderReview({
    required this.poiId,
    required this.name,
    required this.recentNegatives,
    required this.baseline,
    required this.newAccountsShare,
    required this.boost,
    required this.stableBoost,
  });

  factory PlaceUnderReview.fromJson(Map<String, dynamic> j) {
    double d(Object? v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;
    return PlaceUnderReview(
      poiId: (j['poi_id'] ?? '').toString(),
      name: (j['name'] ?? '').toString().trim().isEmpty ? (j['poi_id'] ?? '').toString() : j['name'].toString(),
      recentNegatives: (j['neg_recent'] as num?)?.toInt() ?? 0,
      baseline: d(j['neg_baseline']),
      newAccountsShare: d(j['neg_recent_new_share']),
      boost: d(j['feedback_boost'], 1),
      stableBoost: d(j['feedback_stable_boost'], 1),
    );
  }
}

class PlaceReviewService {
  static Future<List<PlaceUnderReview>> list() async {
    final res = await PoiSuggestionService.getAdmin('/v1/admin/place-reviews');
    final rows = res['places'];
    if (rows is! List) return const [];
    return [
      for (final r in rows)
        if (r is Map) PlaceUnderReview.fromJson(Map<String, dynamic>.from(r)),
    ];
  }

  /// Las señales eran legítimas: cuentan normalmente desde el próximo recálculo.
  static Future<void> release(String poiId) => PoiSuggestionService.postAdmin('/v1/admin/place-reviews/$poiId', const {'decision': 'release'});

  /// Era un ataque: se descartan las señales negativas recientes de cuentas nuevas.
  static Future<int> discard(String poiId) async {
    final res = await PoiSuggestionService.postAdmin('/v1/admin/place-reviews/$poiId', const {'decision': 'discard'});
    return (res['discarded_events'] as num?)?.toInt() ?? 0;
  }
}
