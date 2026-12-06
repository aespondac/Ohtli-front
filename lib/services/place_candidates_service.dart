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

/// Alcaldías que acepta el motor al corregir (revision.py → ALCALDIAS).
const List<String> kCdmxAlcaldias = [
  'Álvaro Obregón', 'Azcapotzalco', 'Benito Juárez', 'Coyoacán', 'Cuajimalpa de Morelos', 'Cuauhtémoc',
  'Gustavo A. Madero', 'Iztacalco', 'Iztapalapa', 'La Magdalena Contreras', 'Miguel Hidalgo', 'Milpa Alta',
  'Tláhuac', 'Tlalpan', 'Venustiano Carranza', 'Xochimilco',
];

/// Estados que se pueden elegir al aprobar (revision.py → STATUSES).
const Map<String, String> kCandidateStatuses = {
  'operational': 'Operando',
  'closed_temporarily': 'Cerrado temporalmente',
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

  /// Lo que dice cada fuente de cada dato (revision.py → to_verify): nombre, categoria, ubicacion,
  /// direccion, estado y por_revisar (el dato que lo mandó a revisión).
  final Map<String, dynamic> verify;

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
    this.verify = const {},
  });

  bool get hasLocation => lat != null && lng != null;

  /// Lo que dice cada fuente de un dato (vacío si no hay).
  Map<String, dynamic> sources(String field) => _map(verify[field]) ?? const {};

  /// El dato que hizo caer el lugar a revisión: nombre, duplicado, estado o categoria.
  String get flagged => (verify['por_revisar'] ?? '').toString();

  /// Estado con el que entraría si se aprueba sin tocarlo (Google dijo que cerró temporalmente).
  String get initialStatus => reason == 'cerrado_temporal' ? 'closed_temporarily' : 'operational';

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
      verify: _map(j['verificar']) ?? const {},
    );
  }
}

class PlaceCandidatesResult {
  final List<PlaceCandidate> places;
  final Map<String, int> byReason;
  final Map<String, String> reasonTexts;
  const PlaceCandidatesResult({required this.places, required this.byReason, required this.reasonTexts});
}

class CandidatePreview {
  final Map<String, dynamic> place;
  final Map<String, dynamic> changes;
  const CandidatePreview({required this.place, required this.changes});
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

  /// La ficha que se crearía al aprobar, con las correcciones encima (la arma el motor y la guarda).
  static Future<CandidatePreview> preview(String id, {Map<String, dynamic> fields = const {}}) async {
    final res = await PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/preview', {'fields': fields});
    return CandidatePreview(
      place: res['place'] is Map ? Map<String, dynamic>.from(res['place'] as Map) : const {},
      changes: res['correcciones'] is Map ? Map<String, dynamic>.from(res['correcciones'] as Map) : const {},
    );
  }

  /// Da de alta el lugar con las correcciones (solo los campos que cambiaron).
  static Future<Map<String, dynamic>> approve(String id, {Map<String, dynamic> fields = const {}, String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/approve', {
        'fields': fields,
        'note': note,
      });

  static Future<Map<String, dynamic>> reject(String id, {String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/reject', {'note': note});
}
