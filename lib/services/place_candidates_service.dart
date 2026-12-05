import 'poi_suggestion_service.dart';

/// Categorías que se pueden elegir al aprobar un candidato (las mismas que acepta el motor,
/// agents/recolector/revision.py → CATEGORIES).
const Map<String, String> kCandidateCategories = {
  'restaurant': 'Restaurante',
  'cafe': 'Cafetería',
  'bakery': 'Panadería',
  'bar': 'Bar / cantina',
  'nightclub': 'Antro / club nocturno',
  'books': 'Librería',
  'museum': 'Museo',
  'theatre': 'Teatro',
  'arts_centre': 'Centro cultural',
  'cinema': 'Cine',
};

/// Por qué un candidato quedó en revisión (claves del motor → etiqueta corta).
const Map<String, String> kCandidateReasons = {
  'probable': 'Probable',
  'posible_duplicado': 'Posible duplicado',
  'cerrado_temporal': 'Cerrado temporalmente',
  'revisar_tipo': 'Otro tipo de lugar',
};

const String kCandidatePending = 'pendiente';
const String kCandidateApproved = 'aprobado';
const String kCandidateRejected = 'rechazado';

/// Lugar que el alta desde DENUE no pudo confirmar solo y espera que el administrador decida.
///
/// Vive en `poi_review_queue/{poi_id}` del motor. Aprobarlo lo da de alta en `pois` con la misma
/// ficha del alta; rechazarlo lo deja fuera para siempre.
class PlaceCandidate {
  final String id;
  final String name;
  final String category;
  final double? lat;
  final double? lng;
  final String address;
  final String alcaldia;
  final String colonia;
  final String reason;
  final String reasonText;
  final Map<String, dynamic> denue;
  final Map<String, dynamic>? google;
  final Map<String, dynamic>? overture;
  final String? checkedAt;
  final Map<String, dynamic>? similar;
  final String status;
  final String note;
  final String? decidedBy;
  final String? categoryFinal;

  const PlaceCandidate({
    required this.id,
    required this.name,
    required this.category,
    this.lat,
    this.lng,
    this.address = '',
    this.alcaldia = '',
    this.colonia = '',
    required this.reason,
    this.reasonText = '',
    this.denue = const {},
    this.google,
    this.overture,
    this.checkedAt,
    this.similar,
    this.status = kCandidatePending,
    this.note = '',
    this.decidedBy,
    this.categoryFinal,
  });

  bool get hasLocation => lat != null && lng != null;

  static Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

  factory PlaceCandidate.fromJson(Map<String, dynamic> j) {
    final loc = _map(j['location']) ?? const {};
    final ev = _map(j['evidencia']) ?? const {};
    double? toD(Object? v) => v is num ? v.toDouble() : null;
    return PlaceCandidate(
      id: (j['poi_id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      category: (j['category'] ?? '').toString(),
      lat: toD(loc['lat']),
      lng: toD(loc['lng']),
      address: (j['address'] ?? '').toString(),
      alcaldia: (j['alcaldia'] ?? '').toString(),
      colonia: (j['colonia'] ?? '').toString(),
      reason: (j['motivo'] ?? '').toString(),
      reasonText: (j['motivo_texto'] ?? '').toString(),
      denue: _map(ev['denue']) ?? const {},
      google: _map(ev['google']),
      overture: _map(ev['overture']),
      checkedAt: ev['revisado_el']?.toString(),
      similar: _map(j['parecido_a']),
      status: (j['status'] ?? kCandidatePending).toString(),
      note: (j['nota'] ?? '').toString(),
      decidedBy: j['decided_by']?.toString(),
      categoryFinal: j['category_final']?.toString(),
    );
  }
}

class PlaceCandidatesResult {
  final List<PlaceCandidate> places;
  final Map<String, int> byReason;
  final Map<String, String> reasonTexts;
  const PlaceCandidatesResult({required this.places, required this.byReason, required this.reasonTexts});
}

/// Endpoints del motor: /v1/admin/place-candidates (solo superusuario).
class PlaceCandidatesService {
  static const _base = '/v1/admin/place-candidates';

  static Future<PlaceCandidatesResult> list({String status = kCandidatePending}) async {
    final res = await PoiSuggestionService.getAdmin('$_base?status=${Uri.encodeQueryComponent(status)}');
    final places = (res['places'] is List ? res['places'] as List : const [])
        .whereType<Map>()
        .map((m) => PlaceCandidate.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    final byReason = <String, int>{};
    if (res['por_motivo'] is Map) {
      (res['por_motivo'] as Map).forEach((k, v) {
        if (v is num) byReason[k.toString()] = v.toInt();
      });
    }
    final texts = <String, String>{};
    if (res['motivos'] is Map) {
      (res['motivos'] as Map).forEach((k, v) => texts[k.toString()] = v.toString());
    }
    return PlaceCandidatesResult(places: places, byReason: byReason, reasonTexts: texts);
  }

  static Future<int> pendingCount() async {
    final res = await PoiSuggestionService.getAdmin('$_base/count');
    final n = res['pendientes'];
    return n is num ? n.toInt() : 0;
  }

  /// Para el tablero: una sola lectura (el tablero la vuelve a pedir al regresar de la página).
  static Stream<int> watchPendingCount() => Stream.fromFuture(pendingCount());

  static Future<Map<String, dynamic>> approve(String id, {String? category, String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/approve', {
        'category': ?category,
        'note': note,
      });

  static Future<Map<String, dynamic>> reject(String id, {String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/reject', {'note': note});
}
