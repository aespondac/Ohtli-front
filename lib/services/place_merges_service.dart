import 'dart:convert' show jsonEncode;

import '../models/poi_model.dart' show Poi;
import '../utils/opening_hours.dart';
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
///   POST /v1/admin/place-merges/{id}/restaurar   {poi_id, nota}
/// Todo con require_superuser. Lo que no llega queda sin dato: el panel no lo muestra ni lo rellena.
/// Implementado en el motor en recolector/agente-pleno d8917b7 (api/admin_merges.py y
/// agents/recolector/fusiones.py: public_group, lugar y decide).
///
/// §G (pedido del usuario, 6-dic; en el motor en recolector/duplicado-comunidad 1f3d54c): cada lugar
/// trae `valores` {campo: valor} y `fuentes` {campo: fuente} para elegir dato por dato qué se queda;
/// decide acepta `campos` {campo: poi_id} y `descarta` [poi_id] (salen del catálogo completos, no como
/// duplicados), y la acción `descartar` (todos salen). `restaurar` devuelve un descartado al catálogo.
/// Mientras el motor no mande `valores`, el panel no ofrece elegir datos.

const String kMergePending = 'pendiente';
const String kMergeMerged = 'fusionado';
const String kMergeDistinct = 'distintos';
const String kMergeDiscarded = 'descartado';

const String kMergeActionMerge = 'fusionar';
const String kMergeActionDistinct = 'distintos';
const String kMergeActionDiscard = 'descartar';

/// Por qué el motor cree que son el mismo lugar (claves del motor → etiqueta corta).
const Map<String, String> kMergeReasons = {
  'nombre_parecido': 'Nombre parecido',
  'mismo_wikidata': 'Mismo Wikidata',
  'mismo_punto': 'Mismo punto',
  'en_una_alternativa': 'Juntos en una alternativa',
  'reporte_comunidad': 'Lo reportó una persona',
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
  // Fuentes de un dato (opening_hours_source, photo_source…)
  'google_places': 'Google',
  'inegi_denue': 'DENUE · INEGI',
  'overture_maps': 'Overture',
  'cdmx_open_data': 'Datos CDMX',
  'wikidata': 'Wikidata',
  'wikipedia': 'Wikipedia',
  'wikimedia_commons': 'Wikimedia Commons',
};

/// Nombre corto de cada dato que puede tener un lugar (lo que ganaría el que se queda).
const Map<String, String> kMergeFieldLabels = {
  'name': 'nombre',
  'location': 'ubicación',
  'opening_hours': 'horario',
  'price_mxn_avg': 'precio',
  'price_range_mxn': 'rango de precio',
  'price_level': 'nivel de precio',
  'cultural_description': 'descripción con fuente',
  'description': 'descripción',
  'editorial_summary': 'resumen',
  'wikidata': 'Wikidata',
  'photo_url': 'foto',
  'website': 'sitio web',
  'phone': 'teléfono',
  'address': 'dirección',
  'operational_status': 'estado',
  'wheelchair_level': 'accesibilidad',
  'musica_en_vivo': 'música en vivo',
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
  'museum_shop': 'Tienda del museo',
};

/// Sin etiqueta propia se usa la de la ficha (nunca la clave cruda).
String mergeCategoryLabel(String key) => kMergeCategoryLabels[key] ?? Poi.categoryLabel(key);
String mergeReasonLabel(String key) => kMergeReasons[key] ?? humanizeKey(key);
String mergeSourceLabel(String key) => kMergeSources[key] ?? (key.isEmpty ? '' : humanizeKey(key));

/// La fuente de un dato (`fuentes`): la etiqueta de la fuente o, si es un enlace, su sitio.
String mergeValueSourceLabel(String raw) {
  final s = raw.trim();
  final uri = Uri.tryParse(s);
  if (uri != null && uri.scheme.startsWith('http') && uri.host.isNotEmpty) {
    return uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
  }
  return mergeSourceLabel(s.toLowerCase());
}
String mergeFieldLabel(String key) => kMergeFieldLabels[key] ?? humanizeKey(key).toLowerCase();

/// Orden de los datos al elegir qué se queda; los que no están aquí van después, como lleguen.
const List<String> kMergeValueOrder = [
  'name',
  'address',
  'location',
  'opening_hours',
  'price_mxn_avg',
  'phone',
  'website',
  'photo_url',
  'description',
  'cultural_description',
];

/// Un valor de `valores` en texto para comparar: horario en español, precio en pesos, el pin con
/// sus coordenadas. Los textos largos se recortan en la vista, no aquí.
String mergeValueText(String field, Object? v) {
  if (v == null) return '';
  if (field == 'opening_hours' && v is String) {
    final h = formatOpeningHours(v);
    return h.isEmpty ? v.trim() : h;
  }
  if (field == 'price_mxn_avg' && v is num) return '\$${v.round()} en promedio';
  if (field == 'location' && v is Map) {
    final lat = _d(v['lat']), lng = _d(v['lng']);
    return lat == null || lng == null ? '' : '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
  }
  if (v is bool) return v ? 'Sí' : 'No';
  if (v is num) return v % 1 == 0 ? v.toInt().toString() : v.toString();
  if (v is String) return v.trim();
  return jsonEncode(v);
}

/// Para saber si dos lugares dicen lo mismo: sin mayúsculas ni espacios de más; el pin, a ~1 m.
String _sameKey(String field, Object? v) {
  if (field == 'location' && v is Map) {
    final lat = _d(v['lat']), lng = _d(v['lng']);
    return lat == null || lng == null ? '' : '${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';
  }
  return mergeValueText(field, v).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Si [a] y [b] dicen lo mismo (sin mayúsculas ni espacios de más; el pin, a ~1 m).
bool mergeSameValue(String field, Object? a, Object? b) => a != null && b != null && _sameKey(field, a) == _sameKey(field, b);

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

  /// Ya no está en el catálogo (el motor manda solo el poi_id con `falta: true`).
  final bool missing;

  /// Ya salió del catálogo (excluido por otra fusión o a mano); null sin dato.
  final bool? excluded;

  /// Otros usos del recinto (categorías del catálogo); sin dato, vacío.
  final List<String> usos;

  /// poi_id del recinto que lo contiene (el restaurante del MUAC dentro del MUAC); sin dato, ''.
  final String dentroDe;

  /// Valores de los datos que se pueden elegir al fusionar (§G), solo los que tienen dato. null si
  /// el motor no los manda: entonces no se ofrece elegir.
  final Map<String, Object>? values;

  /// De dónde viene cada valor (solo los que guardan fuente: horario, precio, foto, descripción).
  final Map<String, String> valueSources;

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
    this.missing = false,
    this.excluded,
    this.usos = const [],
    this.dentroDe = '',
    this.values,
    this.valueSources = const {},
  });

  bool get hasLocation => lat != null && lng != null;

  /// El valor de [field] si lo tiene (con texto que mostrar).
  Object? valueOf(String field) {
    final v = values?[field];
    return v == null || mergeValueText(field, v).isEmpty ? null : v;
  }

  /// No puede quedarse ni fusionarse: el motor lo rechaza (409).
  bool get isOut => missing || excluded == true;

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
      missing: j['falta'] == true,
      excluded: _b(j['excluido']),
      usos: Poi.usosFrom(j['usos'], _s(j['category'])),
      dentroDe: _s(j['dentro_de']),
      values: j['valores'] is Map
          ? {
              for (final e in (j['valores'] as Map).entries)
                if (e.value != null && _s(e.key).isNotEmpty && mergeValueText(_s(e.key), e.value).isNotEmpty)
                  _s(e.key): e.value as Object,
            }
          : null,
      valueSources: {
        if (j['fuentes'] is Map)
          for (final e in (j['fuentes'] as Map).entries)
            if (_s(e.key).isNotEmpty && _s(e.value).isNotEmpty) _s(e.key): _s(e.value),
      },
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

/// Quién propuso el grupo y por qué (un grupo junta las propuestas de varios agentes).
class MergeProposal {
  final String agent;
  final String reason;
  final String detail;

  /// Cuántas veces lo propuso ese agente por ese motivo.
  final int times;
  final String? at;
  const MergeProposal({required this.agent, this.reason = '', this.detail = '', this.times = 1, this.at});

  factory MergeProposal.fromJson(Map<String, dynamic> j) => MergeProposal(
        agent: _s(j['agente']),
        reason: _s(j['motivo']),
        detail: _s(j['detalle']),
        times: (_i(j['veces']) ?? 1).clamp(1, 1 << 20),
        at: _s(j['el']).isEmpty ? null : _s(j['el']),
      );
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
  final List<MergeProposal> proposals;

  /// El mismo recinto con usos de distinto tipo (la galería y el restaurante del Lago Algo): al
  /// fusionar, el que se queda conserva los usos de los dos.
  final bool severalUses;

  /// Ya decidido (`decision` del motor): cuál se quedó, una nota y cuándo.
  final String? kept;
  final String note;
  final String? decidedAt;

  /// Usos con que quedó el que se quedó (null sin dato).
  final List<String>? keptUses;

  /// Ya decidido: de qué lugar se tomó cada dato (`decision.campos`), los que salieron completos
  /// (`decision.descartados`) y los que después volvieron al catálogo (`decision.restaurados`). Vacíos
  /// sin dato.
  final Map<String, String> copiedFields;
  final List<String> discarded;
  final List<String> restored;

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
    this.proposals = const [],
    this.severalUses = false,
    this.kept,
    this.note = '',
    this.decidedAt,
    this.keptUses,
    this.copiedFields = const {},
    this.discarded = const [],
    this.restored = const [],
  });

  /// Lugares que siguen en el catálogo (los únicos que pueden quedarse o fusionarse).
  List<MergePlace> get alive => [for (final p in places) if (!p.isOut) p];

  /// Uno está dentro del otro (recinto y su restaurante): son lugares distintos, no se fusionan.
  bool nested(String a, String b) => a != b && (place(a)?.dentroDe == b || place(b)?.dentroDe == a);

  /// Ningún par de los que siguen en el catálogo se puede fusionar: todos son recinto y lo de adentro.
  bool get onlyNested {
    final ids = [for (final p in alive) p.poiId];
    for (var i = 0; i < ids.length; i++) {
      for (var j = i + 1; j < ids.length; j++) {
        if (!nested(ids[i], ids[j])) return false;
      }
    }
    return ids.length >= 2;
  }

  /// Algún lugar ya no existe. El motor lo deja fuera: «distintos» lo registra en decision.faltaban y
  /// «fusionar» solo falla si se elige quedarse con él o fusionarlo.
  bool get hasMissing => places.any((p) => p.missing);

  bool get isSure => confidence == 'seguro';

  /// El motor manda los valores de los lugares: se puede elegir dato por dato qué se queda.
  bool get hasValues => alive.any((p) => p.values != null);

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
    final aliveIds = {for (final p in places) if (!p.isOut) p.poiId};
    final suggested = _s(j['sugerido_queda']);
    final decision = j['decision'] is Map ? Map<String, dynamic>.from(j['decision'] as Map) : const <String, dynamic>{};
    final kept = _s(decision['queda']);
    final status = _s(j['status']).isNotEmpty ? _s(j['status']) : _s(j['estado']);
    return MergeGroup(
      id: _s(j['id']),
      places: places,
      confidence: _s(j['confianza']),
      reason: _s(j['motivo']),
      detail: _s(j['detalle']),
      proposedBy: _s(j['propuesto_por']),
      proposedAt: _s(j['propuesto_el']).isEmpty ? null : _s(j['propuesto_el']),
      // Solo si es uno de los lugares del grupo y sigue en el catálogo
      suggestedKeep: aliveIds.contains(suggested) ? suggested : null,
      // El motor manda 0 cuando ningún par tenía parecido (p. ej. mismo Wikidata): eso es sin dato
      nameSimilarity: (_d(j['parecido_nombre']) ?? 0) > 0 ? _d(j['parecido_nombre']) : null,
      distances: [
        for (final d in (j['distancias_m'] is List ? j['distancias_m'] as List : const []))
          if (d is Map && _d(d['m']) != null) MergeDistance(_s(d['a']), _s(d['b']), _d(d['m'])!),
      ],
      inAlternatives: _i(j['en_alternativas']),
      status: status.isEmpty ? kMergePending : status,
      proposals: [
        for (final p in (j['propuestas'] is List ? j['propuestas'] as List : const []))
          if (p is Map && _s(p['agente']).isNotEmpty) MergeProposal.fromJson(Map<String, dynamic>.from(p)),
      ],
      severalUses: j['varios_usos'] == true,
      kept: ids.contains(kept) ? kept : null,
      note: _s(decision['nota']),
      decidedAt: _s(decision['el']).isEmpty ? null : _s(decision['el']),
      keptUses: usesFrom(decision['usos_queda']),
      copiedFields: {
        if (decision['campos'] is Map)
          for (final e in (decision['campos'] as Map).entries)
            if (_s(e.key).isNotEmpty && _s(e.value).isNotEmpty) _s(e.key): _s(e.value),
      },
      discarded: [
        for (final d in (decision['descartados'] is List ? decision['descartados'] as List : const []))
          if (_s(d).isNotEmpty) _s(d),
      ],
      restored: [
        for (final r in (decision['restaurados'] is List ? decision['restaurados'] as List : const []))
          if (r is Map && _s(r['poi_id']).isNotEmpty) _s(r['poi_id']),
      ],
    );
  }
}

/// Usos (claves del catálogo) de una respuesta del motor; null si no vinieron.
List<String>? usesFrom(Object? raw) => raw is List ? [for (final u in raw) if (_s(u).isNotEmpty) _s(u)] : null;

/// Lista de textos de una respuesta del motor (`campos_copiados`, `descartados`); null si no vino.
List<String>? mergeListFrom(Object? raw) => usesFrom(raw);

/// Los datos que hay que elegir al fusionar [merge] en [keep]: alguno de los que se fusionan tiene
/// el dato y el que se queda no lo tiene o dice otra cosa. Si todos dicen lo mismo, no se pregunta.
List<String> mergeChoiceFields(MergeGroup g, String keep, List<String> merge) {
  final k = g.place(keep);
  if (k == null || merge.isEmpty) return const [];
  final others = [for (final id in merge) if (g.place(id) != null) g.place(id)!];
  final seen = <String>[];
  for (final p in [k, ...others]) {
    for (final f in p.values?.keys ?? const <String>[]) {
      if (!seen.contains(f)) seen.add(f);
    }
  }
  int rank(String f) {
    final i = kMergeValueOrder.indexOf(f);
    return i < 0 ? kMergeValueOrder.length : i;
  }

  final ordered = [...seen]..sort((a, b) => rank(a).compareTo(rank(b)));
  return [
    for (final f in ordered)
      if (others.any((p) => p.valueOf(f) != null && !mergeSameValue(f, p.valueOf(f), k.valueOf(f)))) f,
  ];
}

/// De dónde sale [field] si nadie elige: del que se queda si lo tiene; si no, del primero de los que
/// se fusionan que lo tenga (así no se pierde el dato).
String mergeDefaultSource(MergeGroup g, String field, String keep, List<String> merge) {
  if (g.place(keep)?.valueOf(field) != null) return keep;
  for (final id in merge) {
    if (g.place(id)?.valueOf(field) != null) return id;
  }
  return keep;
}

/// Lo que se manda en `campos`: solo los datos que vienen de otro lugar. [chosen] es lo que eligió
/// la persona (campo → poi_id); lo que ya no aplica (un lugar que dejó de fusionarse) vuelve al
/// valor por omisión.
Map<String, String> mergeFieldsToSend(MergeGroup g, String keep, List<String> merge, Map<String, String> chosen) {
  final out = <String, String>{};
  for (final f in mergeChoiceFields(g, keep, merge)) {
    final src = mergeFieldSource(g, f, keep, merge, chosen);
    if (src != keep) out[f] = src;
  }
  return out;
}

/// La fuente vigente de [field]: la elegida si sigue siendo el que se queda o uno que se fusiona y
/// tiene el dato; si no, [mergeDefaultSource].
String mergeFieldSource(MergeGroup g, String field, String keep, List<String> merge, Map<String, String> chosen) {
  final c = chosen[field];
  if (c == keep || (c != null && merge.contains(c) && g.place(c)?.valueOf(field) != null)) return c!;
  return mergeDefaultSource(g, field, keep, merge);
}

class PlaceMergesResult {
  final List<MergeGroup> groups;
  final int? pending;

  /// Grupos pendientes que el motor cerró al listar porque ya no les quedaban dos lugares.
  final List<String> closed;
  const PlaceMergesResult(this.groups, {this.pending, this.closed = const []});
}

/// Lo que decidió el administrador sobre un grupo.
class MergeDecision {
  /// fusionar | distintos | descartar
  final String action;

  /// El lugar que se queda (solo al fusionar).
  final String? keep;

  /// Los que se fusionan en el que se queda (los demás del grupo quedan como distintos).
  final List<String> merge;

  /// De qué lugar se toma cada dato que se queda (solo los que vienen de otro, no del que se queda).
  final Map<String, String> fields;

  /// Los que salen del catálogo completos (no existen o no son un lugar), no como duplicados. Al
  /// descartar el grupo, vacío es «todos».
  final List<String> discard;
  final String note;

  const MergeDecision.merge(
      {required String this.keep, required this.merge, this.fields = const {}, this.discard = const [], this.note = ''})
      : action = kMergeActionMerge;

  const MergeDecision.distinct({this.discard = const [], this.note = ''})
      : action = kMergeActionDistinct,
        keep = null,
        merge = const [],
        fields = const {};

  /// Ninguno sirve: todos los que siguen en el catálogo salen.
  const MergeDecision.discardAll({this.note = ''})
      : action = kMergeActionDiscard,
        keep = null,
        merge = const [],
        fields = const {},
        discard = const [];

  Map<String, dynamic> toJson() => {
        'accion': action,
        if (action == kMergeActionMerge) 'queda': keep,
        if (action == kMergeActionMerge) 'fusiona': merge,
        if (fields.isNotEmpty) 'campos': fields,
        if (discard.isNotEmpty) 'descarta': discard,
        'nota': note,
      };
}

/// Lo que la pantalla necesita del motor (inyectable para pruebas y vista previa).
abstract class PlaceMergesApi {
  Future<PlaceMergesResult> list({String status = kMergePending});
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision);

  /// Devuelve al catálogo un lugar que se descartó en ese grupo.
  Future<Map<String, dynamic>> restore(String id, String poiId, {String note = ''});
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
    return PlaceMergesResult(groups, pending: _i(res['pendientes']), closed: [
      for (final c in (res['cerrados'] is List ? res['cerrados'] as List : const []))
        if (_s(c).isNotEmpty) _s(c),
    ]);
  }

  /// Otros grupos pendientes que el motor cerró al fusionar (se quedaron con menos de dos lugares).
  static List<String> closedGroups(Map<String, dynamic> res) => [
        for (final g in (res['grupos_cerrados'] is List ? res['grupos_cerrados'] as List : const []))
          if (_s(g).isNotEmpty) _s(g),
      ];

  @override
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/decide', decision.toJson());

  @override
  Future<Map<String, dynamic>> restore(String id, String poiId, {String note = ''}) =>
      PoiSuggestionService.postAdmin('$_base/${Uri.encodeComponent(id)}/restaurar', {'poi_id': poiId, 'nota': note});

  /// Para el tablero: pendientes; sin respuesta del motor no emite nada (queda «—», no «0»).
  static Stream<int> watchPendingCount() async* {
    try {
      final res = await PoiSuggestionService.getAdmin('$_base/count');
      final n = _i(res['pendientes']);
      if (n != null) yield n;
    } catch (_) {}
  }
}
