import 'place_candidates_service.dart' show humanizeKey, kCandidateCategories;
import 'poi_suggestion_service.dart';

/// Posibles duplicados del catálogo: el Agente Recolector propone grupos de lugares que podrían ser
/// el mismo (nodo y polígono de OSM, el mismo museo en SIC y en OSM…) y el administrador decide en
/// Ohtli cuál se queda o si no son el mismo.
///
/// Contrato con el motor (acordado con el Recolector; nota compartida front-senales-contratos.md §B):
///   GET  /v1/admin/place-merges?status=pendiente|fusionado|distintos
///   GET  /v1/admin/place-merges/count
///   POST /v1/admin/place-merges/{id}/decide
/// Todo con require_superuser. Lo que no llega queda sin dato: el panel no lo muestra ni lo rellena.

const String kMergePending = 'pendiente';
const String kMergeMerged = 'fusionado';
const String kMergeDistinct = 'distintos';

const String kMergeActionMerge = 'fusionar';
const String kMergeActionDistinct = 'distintos';

/// Por qué el motor cree que son el mismo lugar (claves del motor → etiqueta corta).
const Map<String, String> kMergeReasons = {
  'nombre_parecido': 'Nombre parecido',
  'mismo_wikidata': 'Mismo Wikidata',
  'mismo_punto': 'Mismo punto',
  'en_una_alternativa': 'Juntos en una alternativa',
};

/// Fuente de cada lugar (prefijo del poi_id u origen del catálogo).
const Map<String, String> kMergeSources = {
  'osm': 'OpenStreetMap',
  'sic': 'SIC · Cultura',
  'denue': 'DENUE · INEGI',
  'alta_denue': 'Alta DENUE',
  'cdmx': 'Datos CDMX',
  'google': 'Google',
  'overture': 'Overture',
};

/// Nombre corto de cada dato que puede tener un lugar (lo que ganaría el que se queda).
const Map<String, String> kMergeFieldLabels = {
  'opening_hours': 'horario',
  'price_mxn_avg': 'precio',
  'price_range_mxn': 'rango de precio',
  'price_level': 'nivel de precio',
  'cultural_description': 'descripción con fuente',
  'editorial_summary': 'resumen',
  'wikidata': 'Wikidata',
  'photo_url': 'foto',
  'website': 'sitio web',
  'phone': 'teléfono',
  'address': 'dirección',
  'operational_status': 'estado',
  'wheelchair_level': 'accesibilidad',
  'musica_en_vivo_nivel': 'música en vivo',
  'musica_generos': 'géneros de música',
  'rating': 'calificación',
};

/// Categorías del catálogo en español (las del alta más las que suelen duplicarse).
const Map<String, String> kMergeCategoryLabels = {
  ...kCandidateCategories,
  'marketplace': 'Mercado',
  'gallery': 'Galería',
  'park': 'Parque',
  'garden': 'Jardín',
  'monument': 'Monumento',
  'historic': 'Sitio histórico',
  'place_of_worship': 'Templo',
  'artwork': 'Obra de arte',
  'library': 'Biblioteca',
  'cantina': 'Cantina',
  'pulqueria': 'Pulquería',
  'music_venue': 'Foro de música',
  'viewpoint': 'Mirador',
  'food_court': 'Zona de comida',
  'pub': 'Pub',
};

String mergeCategoryLabel(String key) => kMergeCategoryLabels[key] ?? humanizeKey(key);
String mergeReasonLabel(String key) => kMergeReasons[key] ?? humanizeKey(key);
String mergeSourceLabel(String key) => kMergeSources[key] ?? (key.isEmpty ? '' : humanizeKey(key));
String mergeFieldLabel(String key) => kMergeFieldLabels[key] ?? humanizeKey(key).toLowerCase();

String _s(Object? v) => (v ?? '').toString().trim();
double? _d(Object? v) => v is num ? v.toDouble() : double.tryParse(_s(v));
int? _i(Object? v) => v is num ? v.toInt() : int.tryParse(_s(v));
bool? _b(Object? v) => v is bool ? v : null;

/// Un lugar del grupo, con lo que tiene. Los campos opcionales quedan en null sin dato.
class MergePlace {
  final String poiId;
  final String name;
  final String category;
  final String source;
  final String sourceUrl;
  final String address;
  final String alcaldia;
  final double? lat;
  final double? lng;
  final String wikidata;
  final String photoUrl;

  /// Verificado por una persona; null sin dato.
  final bool? verified;

  /// Eventos de retroalimentación del lugar; null sin dato.
  final int? feedback;

  /// Datos que sí tiene (claves de la ficha).
  final List<String> fields;

  const MergePlace({
    required this.poiId,
    required this.name,
    this.category = '',
    this.source = '',
    this.sourceUrl = '',
    this.address = '',
    this.alcaldia = '',
    this.lat,
    this.lng,
    this.wikidata = '',
    this.photoUrl = '',
    this.verified,
    this.feedback,
    this.fields = const [],
  });

  bool get hasLocation => lat != null && lng != null;

  /// Fuente: la que manda el motor o, sin ella, el prefijo del id (osm_…, sic_…).
  String get sourceKey {
    if (source.isNotEmpty) return source;
    final i = poiId.indexOf('_');
    return i > 0 ? poiId.substring(0, i) : '';
  }

  factory MergePlace.fromJson(Map<String, dynamic> j) {
    final loc = j['location'] is Map ? Map<String, dynamic>.from(j['location'] as Map) : const <String, dynamic>{};
    return MergePlace(
      poiId: _s(j['poi_id']),
      name: _s(j['name']),
      category: _s(j['category']),
      source: _s(j['source']),
      sourceUrl: _s(j['source_url']),
      address: _s(j['address']),
      alcaldia: _s(j['alcaldia']),
      lat: _d(loc['lat']),
      lng: _d(loc['lng']),
      wikidata: _s(j['wikidata']),
      photoUrl: _s(j['photo_url']),
      verified: _b(j['verificado']),
      feedback: _i(j['retro']),
      fields: [for (final f in (j['datos'] is List ? j['datos'] as List : const [])) if (_s(f).isNotEmpty) _s(f)],
    );
  }
}

/// Distancia entre dos lugares del grupo.
class MergeDistance {
  final String a;
  final String b;
  final double meters;
  const MergeDistance(this.a, this.b, this.meters);
}

/// Grupo de lugares que podrían ser el mismo (dos o más).
class MergeGroup {
  final String id;

  /// seguro | quiza
  final String confidence;
  final String reason;
  final String detail;
  final String proposedBy;
  final String? proposedAt;
  final String? suggestedKeep;
  final double? nameSimilarity;
  final List<MergeDistance> distances;
  final int? inAlternatives;
  final List<MergePlace> places;
  final String status;

  /// Ya decidido: cuál se quedó y una nota.
  final String? kept;
  final String note;

  const MergeGroup({
    required this.id,
    required this.places,
    this.confidence = '',
    this.reason = '',
    this.detail = '',
    this.proposedBy = '',
    this.proposedAt,
    this.suggestedKeep,
    this.nameSimilarity,
    this.distances = const [],
    this.inAlternatives,
    this.status = kMergePending,
    this.kept,
    this.note = '',
  });

  bool get isSure => confidence == 'seguro';

  MergePlace? place(String poiId) {
    for (final p in places) {
      if (p.poiId == poiId) return p;
    }
    return null;
  }

  /// La mayor distancia entre lugares del grupo (null sin dato).
  double? get maxDistance =>
      distances.isEmpty ? null : distances.map((d) => d.meters).reduce((a, b) => a > b ? a : b);

  factory MergeGroup.fromJson(Map<String, dynamic> j) {
    final places = [
      for (final p in (j['lugares'] is List ? j['lugares'] as List : const []))
        if (p is Map) MergePlace.fromJson(Map<String, dynamic>.from(p)),
    ].where((p) => p.poiId.isNotEmpty).toList();
    final ids = {for (final p in places) p.poiId};
    final suggested = _s(j['sugerido_queda']);
    final kept = _s(j['queda']);
    return MergeGroup(
      id: _s(j['id']),
      places: places,
      confidence: _s(j['confianza']),
      reason: _s(j['motivo']),
      detail: _s(j['detalle']),
      proposedBy: _s(j['propuesto_por']),
      proposedAt: _s(j['propuesto_el']).isEmpty ? null : _s(j['propuesto_el']),
      // Solo si es uno de los lugares del grupo
      suggestedKeep: ids.contains(suggested) ? suggested : null,
      nameSimilarity: _d(j['parecido_nombre']),
      distances: [
        for (final d in (j['distancias_m'] is List ? j['distancias_m'] as List : const []))
          if (d is Map && _d(d['m']) != null) MergeDistance(_s(d['a']), _s(d['b']), _d(d['m'])!),
      ],
      inAlternatives: _i(j['en_alternativas']),
      status: _s(j['estado']).isEmpty ? kMergePending : _s(j['estado']),
      kept: ids.contains(kept) ? kept : null,
      note: _s(j['nota']),
    );
  }
}

class PlaceMergesResult {
  final List<MergeGroup> groups;
  final int? pending;
  const PlaceMergesResult(this.groups, {this.pending});
}

/// Lo que decidió el administrador sobre un grupo.
class MergeDecision {
  /// fusionar | distintos
  final String action;

  /// El lugar que se queda (solo al fusionar).
  final String? keep;

  /// Los que se fusionan en el que se queda (los demás del grupo quedan como distintos).
  final List<String> merge;
  final String note;

  const MergeDecision.merge({required String this.keep, required this.merge, this.note = ''})
      : action = kMergeActionMerge;

  const MergeDecision.distinct({this.note = ''})
      : action = kMergeActionDistinct,
        keep = null,
        merge = const [];

  Map<String, dynamic> toJson() => {
        'accion': action,
        if (action == kMergeActionMerge) 'queda': keep,
        if (action == kMergeActionMerge) 'fusiona': merge,
        'nota': note,
      };
}

/// Lo que la pantalla necesita del motor (inyectable para pruebas y vista previa).
abstract class PlaceMergesApi {
  Future<PlaceMergesResult> list({String status = kMergePending});
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision);
}

/// Endpoints del motor: /v1/admin/place-merges (solo superusuario).
class PlaceMergesService implements PlaceMergesApi {
  const PlaceMergesService();
  static const _base = '/v1/admin/place-merges';

  @override
  Future<PlaceMergesResult> list({String status = kMergePending}) async {
    final res = await PoiSuggestionService.getAdmin('$_base?status=${Uri.encodeQueryComponent(status)}');
    return parseList(res);
  }

  static PlaceMergesResult parseList(Map<String, dynamic> res) {
    final groups = [
      for (final g in (res['grupos'] is List ? res['grupos'] as List : const []))
        if (g is Map) MergeGroup.fromJson(Map<String, dynamic>.from(g)),
    ].where((g) => g.id.isNotEmpty && g.places.length >= 2).toList();
    return PlaceMergesResult(groups, pending: _i(res['pendientes']));
  }

  @override
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/decide', decision.toJson());

  /// Para el tablero: pendientes; sin respuesta del motor no emite nada (queda «—», no «0»).
  static Stream<int> watchPendingCount() async* {
    try {
      final res = await PoiSuggestionService.getAdmin('$_base/count');
      final n = _i(res['pendientes']);
      if (n != null) yield n;
    } catch (_) {}
  }
}
