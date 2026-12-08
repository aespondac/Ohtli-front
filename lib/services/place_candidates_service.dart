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
  // Tiendas del chip «Compras» (revision.py → SHOP_CATEGORIES)
  'music_store': 'Discos',
  'antiques': 'Antigüedades',
  'crafts': 'Artesanías',
  'art_design': 'Arte y diseño',
  'bazaar': 'Bazar',
};

/// Por qué un candidato quedó en revisión (claves del motor → etiqueta corta).
const Map<String, String> kCandidateReasons = {
  'probable': 'Probable',
  'posible_duplicado': 'Posible duplicado',
  'cerrado_temporal': 'Cerrado temporalmente',
  'revisar_tipo': 'Otro tipo de lugar',
  // Overture o las reseñas lo dan como solo para adultos; nunca se marca solo (agents/recolector/solo_adultos.py)
  'posible_solo_adultos': 'Posible solo para adultos',
  // Un reporte de la app que el administrador mandó desde «Reportes de lugares» (api/admin_places.send_report_to_review)
  'reporte_comunidad': 'Reporte de la comunidad',
};

/// Alcaldías que acepta el motor al corregir (revision.py → ALCALDIAS).
const List<String> kCdmxAlcaldias = [
  'Álvaro Obregón',
  'Azcapotzalco',
  'Benito Juárez',
  'Coyoacán',
  'Cuajimalpa de Morelos',
  'Cuauhtémoc',
  'Gustavo A. Madero',
  'Iztacalco',
  'Iztapalapa',
  'La Magdalena Contreras',
  'Miguel Hidalgo',
  'Milpa Alta',
  'Tláhuac',
  'Tlalpan',
  'Venustiano Carranza',
  'Xochimilco',
];

/// Estados que se pueden elegir al aprobar un candidato del alta (revision.py → STATUSES).
const Map<String, String> kCandidateStatuses = {
  'operational': 'Operando',
  'closed_temporarily': 'Cerrado temporalmente',
};

/// Etiquetas de los valores fijos de la ficha (ficha.py): estado, accesibilidad y música en vivo.
const Map<String, String> kFieldOptionLabels = {
  'operational': 'Operando',
  'closed_temporarily': 'Cerrado temporalmente',
  'closed_permanently': 'Cerrado para siempre',
  'si': 'Sí',
  'limitado': 'Limitado',
  'no': 'No',
  'sin_dato': 'Sin dato',
};

/// Tipo de lugar en la cola: candidato del alta de DENUE o lugar que ya está en el catálogo.
const String kKindNew = 'alta';
const String kKindExisting = 'existente';

/// Nombre de cada agente del SMA (revision_humana.py → AGENTS); el motor manda la lista al día.
const Map<String, String> kAgentNames = {
  'recolector': 'Recolector',
  'curador': 'Curador',
  'comparador': 'Comparador',
  'generador': 'Generador',
  'evaluador': 'Evaluador',
  'critico': 'Crítico',
  'interprete': 'Intérprete',
  'orquestador': 'Orquestador',
  'recomendador': 'Recomendador',
  // Quien reportó en la app; el administrador lo manda desde «Reportes de lugares»
  'comunidad': 'Comunidad',
};

/// Nombre corto de los datos que más sugieren los agentes (el panel usa las etiquetas del motor).
const Map<String, String> kFieldShortLabels = {
  'name': 'nombre',
  'category': 'categoría',
  'address': 'dirección',
  'location': 'ubicación',
  'operational_status': 'estado',
  'opening_hours': 'horario',
  'price_level': 'nivel de precio',
  'price_mxn_avg': 'precio promedio',
  'price_range_mxn': 'rango de precio',
  'musica_en_vivo_nivel': 'música en vivo',
  'musica_generos': 'géneros de música',
  'wheelchair_level': 'accesibilidad',
  'solo_adultos_nivel': 'solo para adultos (+18)',
  'resenas': 'reseñas',
  'editorial_summary': 'resumen',
  'semantic_description': 'receta OEP',
  'photo_url': 'foto',
};

/// Categorías de Overture que avisan que un lugar puede ser solo para adultos (solo_adultos.py →
/// OVERTURE_CATEGORIES). Tienen ruido: solo piden revisión.
const Map<String, String> kAdultOvertureCategories = {
  'adult_entertainment_venue': 'entretenimiento para adultos',
  'adult_store': 'tienda para adultos',
  'strip_club': 'club de striptease',
};

/// Por qué un alta puede ser solo para adultos (verificar.solo_adultos: {nombre, overture}), o '' si
/// ninguna fuente lo dice.
String adultHintText(Map<String, dynamic> hint) {
  final word = (hint['nombre'] ?? '').toString().trim();
  final ov = (hint['overture'] ?? '').toString().trim();
  return [
    if (word.isNotEmpty) 'El nombre dice «$word»',
    if (ov.isNotEmpty) 'Overture lo clasifica como ${kAdultOvertureCategories[ov] ?? ov}',
  ].join('; ');
}

/// «horario_dudoso» → «Horario dudoso» (motivos libres de los agentes).
String humanizeKey(String key) {
  final t = key.replaceAll('_', ' ').trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// Lo que un agente pidió revisar de un lugar (revision_humana.request_review).
class AgentRequest {
  final String agent;
  final String reason;
  final String detail;
  final Object? evidence;
  final Map<String, dynamic> suggestions;
  final String? askedAt;
  final String? lastAt;
  final int times;

  const AgentRequest({
    required this.agent,
    required this.reason,
    this.detail = '',
    this.evidence,
    this.suggestions = const {},
    this.askedAt,
    this.lastAt,
    this.times = 1,
  });

  factory AgentRequest.fromJson(Map<String, dynamic> j) => AgentRequest(
    agent: (j['agente'] ?? '').toString(),
    reason: (j['motivo'] ?? '').toString(),
    detail: (j['detalle'] ?? '').toString(),
    evidence: j['evidencia'],
    suggestions: j['sugerencias'] is Map ? Map<String, dynamic>.from(j['sugerencias'] as Map) : const {},
    askedAt: j['pedido_el']?.toString(),
    lastAt: j['ultima_vez']?.toString(),
    times: j['veces'] is num ? (j['veces'] as num).toInt() : 1,
  );
}

/// Un dato de la ficha y cómo se edita (ficha.py → FIELDS / schema).
class FieldSpec {
  final String key;
  final String label;
  final String group; // publico | interno
  final String
  type; // texto, texto_largo, url, horario, entero, numero, si_no, opcion, lista, ubicacion, rango, mapa, json
  final List<String>? options;
  final num? min;
  final num? max;
  final String? help;
  final bool editable;
  final String? whyNot;

  const FieldSpec({
    required this.key,
    required this.label,
    required this.group,
    required this.type,
    this.options,
    this.min,
    this.max,
    this.help,
    this.editable = true,
    this.whyNot,
  });

  bool get isPublic => group == 'publico';

  /// Campos que no pueden quedar vacíos.
  bool get required => key == 'name' || key == 'category' || key == 'location';

  factory FieldSpec.fromJson(Map<String, dynamic> j) => FieldSpec(
    key: (j['key'] ?? '').toString(),
    label: (j['label'] ?? j['key'] ?? '').toString(),
    group: (j['group'] ?? 'interno').toString(),
    type: (j['type'] ?? 'texto').toString(),
    options: j['options'] is List ? (j['options'] as List).map((e) => e.toString()).toList() : null,
    min: j['min'] is num ? j['min'] as num : null,
    max: j['max'] is num ? j['max'] as num : null,
    help: j['help']?.toString(),
    editable: j['editable'] != false,
    whyNot: j['why_not']?.toString(),
  );
}

const String kCandidatePending = 'pendiente';
const String kCandidateApproved = 'aprobado';
const String kCandidateRejected = 'rechazado';

/// Lugar que espera que el administrador decida (revisión humana).
///
/// Vive en `poi_review_queue/{poi_id}` del motor. Dos tipos:
///  - alta: el alta desde DENUE no lo pudo confirmar solo. Aprobarlo lo da de alta en `pois`;
///    rechazarlo lo deja fuera para siempre.
///  - existente: ya está en el catálogo y un agente pidió que lo viera una persona. Aprobarlo
///    guarda las correcciones y lo marca verificado; rechazarlo lo saca del catálogo.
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

  /// alta | existente.
  final String kind;

  /// Agentes que lo mandaron a revisión (el alta: el Recolector).
  final List<String> agents;

  /// Lo que pidió cada agente (solo lugares del catálogo).
  final List<AgentRequest> requests;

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
    this.kind = kKindNew,
    this.agents = const ['recolector'],
    this.requests = const [],
  });

  bool get isExisting => kind == kKindExisting;

  /// Todo lo que sugirieron los agentes (el más reciente gana si dos sugieren el mismo dato).
  Map<String, dynamic> get suggestions => {for (final r in requests) ...r.suggestions};

  bool get hasLocation => lat != null && lng != null;

  /// Lo que dice cada fuente de un dato (vacío si no hay).
  Map<String, dynamic> sources(String field) => _map(verify[field]) ?? const {};

  /// Lo que dice cada fuente de si es solo para adultos (alta): nombre y Overture; vacío si nada.
  Map<String, dynamic> get adultHint => sources('solo_adultos');

  /// El nombre lo dice: el alta ya trae «Solo para adultos (+18)» en «Sí».
  bool get adultByName => (adultHint['nombre'] ?? '').toString().trim().isNotEmpty;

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
      kind: (j['tipo'] ?? kKindNew).toString(),
      agents: j['agentes'] is List
          ? (j['agentes'] as List).map((e) => e.toString()).toList()
          : [(j['agente'] ?? 'recolector').toString()],
      requests: j['solicitudes'] is List
          ? (j['solicitudes'] as List)
                .whereType<Map>()
                .map((m) => AgentRequest.fromJson(Map<String, dynamic>.from(m)))
                .toList()
          : const [],
    );
  }
}

class PlaceCandidatesResult {
  final List<PlaceCandidate> places;
  final Map<String, int> byReason;
  final Map<String, String> reasonTexts;
  final Map<String, String> agentNames;
  const PlaceCandidatesResult({
    required this.places,
    required this.byReason,
    required this.reasonTexts,
    this.agentNames = kAgentNames,
  });
}

class CandidatePreview {
  final Map<String, dynamic> place;
  final Map<String, dynamic> changes;
  final List<FieldSpec> fields;
  final String kind;
  const CandidatePreview({required this.place, required this.changes, this.fields = const [], this.kind = kKindNew});

  factory CandidatePreview.fromJson(Map<String, dynamic> res) => CandidatePreview(
    place: res['place'] is Map ? Map<String, dynamic>.from(res['place'] as Map) : const {},
    changes: res['correcciones'] is Map ? Map<String, dynamic>.from(res['correcciones'] as Map) : const {},
    fields: res['campos'] is List
        ? (res['campos'] as List).whereType<Map>().map((m) => FieldSpec.fromJson(Map<String, dynamic>.from(m))).toList()
        : const [],
    kind: (res['tipo'] ?? kKindNew).toString(),
  );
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
    final agents = <String, String>{...kAgentNames};
    if (res['agentes'] is Map) {
      (res['agentes'] as Map).forEach((k, v) => agents[k.toString()] = v.toString());
    }
    return PlaceCandidatesResult(places: places, byReason: byReason, reasonTexts: texts, agentNames: agents);
  }

  static Future<int> pendingCount() async {
    final res = await PoiSuggestionService.getAdmin('$_base/count');
    final n = res['pendientes'];
    return n is num ? n.toInt() : 0;
  }

  /// Para el tablero: una sola lectura (el tablero la vuelve a pedir al regresar de la página).
  static Stream<int> watchPendingCount() => Stream.fromFuture(pendingCount());

  /// La ficha como quedaría al aprobar, con las correcciones encima, y los datos que se pueden editar.
  /// Alta: la arma el motor y la guarda. Existente: el documento del catálogo (no escribe nada).
  static Future<CandidatePreview> preview(String id, {Map<String, dynamic> fields = const {}}) async {
    final res = await PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/preview', {'fields': fields});
    return CandidatePreview.fromJson(res);
  }

  /// Alta: lo da de alta con las correcciones. Existente: guarda las correcciones y lo marca
  /// verificado (sin correcciones también). Solo se mandan los campos que cambiaron.
  static Future<Map<String, dynamic>> approve(String id, {Map<String, dynamic> fields = const {}, String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/approve', {'fields': fields, 'note': note});

  /// Alta: lo deja fuera para siempre. Existente: lo saca del catálogo.
  static Future<Map<String, dynamic>> reject(String id, {String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/reject', {'note': note});
}
