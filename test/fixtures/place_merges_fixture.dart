// Respuesta de ejemplo de GET /v1/admin/place-merges con la forma que arma el motor
// (recolector/agente-pleno d8917b7, fusiones.public_group y lugar; nota compartida §B). Es para pruebas y la vista previa: los pares salen del plan del
// Recolector (6-dic: MODO a 14 m; Galería de Historia y Museo del Caracol a 2 m), pero los demás
// datos (direcciones, campos, señales, `valores`) son de ejemplo, no del catálogo. `valores` es el
// contrato propuesto en §G; el grupo del Caracol no los trae, como el motor de hoy.
import 'package:othli_front/services/place_merges_service.dart';

const Map<String, dynamic> kMergesExample = {
  'status': 'ok',
  'pendientes': 3,
  'por_confianza': {'seguro': 2, 'quiza': 1},
  'grupos': [
    {
      'id': 'dup_modo',
      'status': 'pendiente',
      'confianza': 'seguro',
      'motivo': 'nombre_parecido',
      'detalle': 'Nombre parecido a 14 m, misma categoría y una palabra propia en común.',
      'propuesto_por': 'recolector',
      'propuesto_el': '2026-12-06T18:00:00Z',
      'propuestas': [
        {'agente': 'recolector', 'motivo': 'nombre_parecido', 'detalle': 'Nombre parecido a 14 m, misma categoría y una palabra propia en común.', 'veces': 1, 'el': '2026-12-06T18:00:00Z'},
      ],
      'sugerido_queda': 'sic_museo_1469',
      'parecido_nombre': 0.91,
      'distancias_m': [
        {'a': 'sic_museo_1469', 'b': 'osm_2133330366', 'm': 14.2},
      ],
      'en_alternativas': 1,
      'lugares': [
        {
          'poi_id': 'sic_museo_1469',
          'name': 'Museo del Objeto del Objeto (MODO)',
          'category': 'museum',
          'source': 'sic',
          'alcaldia': 'Cuauhtémoc',
          'address': 'Colima 145, Roma Norte',
          'location': {'lat': 19.4187, 'lng': -99.1601},
          'verificado': false,
          'retro': 6,
          'excluido': false,
          'datos': ['opening_hours', 'cultural_description', 'photo_url'],
          'valores': {
            'name': 'Museo del Objeto del Objeto (MODO)',
            'address': 'Colima 145, Roma Norte',
            'location': {'lat': 19.4187, 'lng': -99.1601},
            'opening_hours': 'Tu-Su 10:00-18:00; Mo off',
            'photo_url': 'https://ejemplo.org/fotos/modo.jpg',
            'cultural_description': 'Descripción de ejemplo, con fuente.',
          },
          'fuentes': {'opening_hours': 'google_places', 'photo_url': 'https://commons.wikimedia.org/wiki/File:Ejemplo.jpg'},
        },
        {
          'poi_id': 'osm_2133330366',
          'name': 'MODO',
          'category': 'museum',
          'source': 'osm',
          'alcaldia': 'Cuauhtémoc',
          'location': {'lat': 19.4188, 'lng': -99.1602},
          'wikidata': 'Q5966302',
          'retro': 0,
          'excluido': false,
          'datos': ['wikidata', 'website'],
          'valores': {
            'name': 'MODO',
            'location': {'lat': 19.4188, 'lng': -99.1602},
            'website': 'https://ejemplo.org/modo',
            'phone': null,
          },
          'fuentes': {},
        },
      ],
    },
    {
      'id': 'dup_caracol',
      'status': 'pendiente',
      'confianza': 'quiza',
      'motivo': 'mismo_punto',
      'detalle': 'Mismo punto (2 m) entre museos; la regla los separa porque uno dice «museo» y el otro «galería».',
      'propuesto_por': 'recolector',
      'propuesto_el': '2026-12-06T18:00:00Z',
      'propuestas': [
        {'agente': 'recolector', 'motivo': 'mismo_punto', 'detalle': 'Mismo punto (2 m) entre museos; la regla los separa porque uno dice «museo» y el otro «galería».', 'veces': 1},
        {'agente': 'evaluador', 'motivo': 'en_una_alternativa', 'detalle': 'El juez los vio juntos en una alternativa y dice que son el mismo museo.', 'veces': 2},
      ],
      'distancias_m': [
        {'a': 'sic_museo_212', 'b': 'osm_457000001', 'm': 2.0},
      ],
      'en_alternativas': 2,
      'lugares': [
        {
          'poi_id': 'sic_museo_212',
          'name': 'Galería de Historia, Museo del Caracol',
          'category': 'museum',
          'source': 'sic',
          'alcaldia': 'Miguel Hidalgo',
          'location': {'lat': 19.4205, 'lng': -99.1825},
          'datos': ['opening_hours', 'price_mxn_avg'],
        },
        {
          'poi_id': 'osm_457000001',
          'name': 'Museo del Caracol',
          'category': 'museum',
          'source': 'osm',
          'alcaldia': 'Miguel Hidalgo',
          'location': {'lat': 19.4205, 'lng': -99.1825},
          'datos': ['photo_url'],
        },
      ],
    },
    {
      'id': 'dup_mercado',
      'status': 'pendiente',
      'confianza': 'seguro',
      'motivo': 'nombre_parecido',
      'detalle': 'Tres registros del mismo mercado: se fusiona por grupo, no por pares.',
      'propuesto_por': 'recolector',
      'sugerido_queda': 'osm_mercado_a',
      'parecido_nombre': 0.88,
      'distancias_m': [
        {'a': 'osm_mercado_a', 'b': 'osm_mercado_b', 'm': 18.0},
        {'a': 'osm_mercado_a', 'b': 'denue_mercado_c', 'm': 41.0},
        {'a': 'osm_mercado_b', 'b': 'denue_mercado_c', 'm': 35.0},
      ],
      'lugares': [
        {
          'poi_id': 'osm_mercado_a',
          'name': 'Mercado Hidalgo',
          'category': 'marketplace',
          'source': 'osm',
          'datos': ['opening_hours'],
          'valores': {
            'name': 'Mercado Hidalgo',
            'location': {'lat': 19.4301, 'lng': -99.1530},
            'opening_hours': 'Mo-Su 07:00-18:00',
          },
        },
        {
          'poi_id': 'osm_mercado_b',
          'name': 'Mercado Hidalgo',
          'category': 'marketplace',
          'source': 'osm',
          'datos': [],
          'valores': {
            'name': 'Mercado  hidalgo ',
            'location': {'lat': 19.4302, 'lng': -99.1531},
          },
        },
        {
          'poi_id': 'denue_mercado_c',
          'name': 'Mercado Público Hidalgo',
          'category': 'marketplace',
          'source': 'denue',
          'datos': ['phone', 'address'],
          'valores': {
            'name': 'Mercado Público Hidalgo',
            'address': 'Calle de ejemplo 12',
            'phone': '55 0000 0000',
            'opening_hours': 'Mo-Sa 08:00-17:00',
          },
          'fuentes': {'opening_hours': 'inegi_denue'},
        },
      ],
    },
  ],
};

/// API falso: devuelve el ejemplo y guarda lo que se decidió.
class FakeMergesApi implements PlaceMergesApi {
  final Map<String, dynamic> response;
  final List<(String, Map<String, dynamic>)> decided = [];
  Object? failWith;

  /// Respuesta de decide (por omisión, la del motor sin grupos cerrados).
  Map<String, dynamic>? decideResult;

  FakeMergesApi([this.response = kMergesExample]);

  @override
  Future<PlaceMergesResult> list({String status = kMergePending}) async {
    if (failWith != null) throw failWith!;
    return PlaceMergesService.parseList(response);
  }

  /// Lo que se pidió restaurar (grupo, poi_id).
  final List<(String, String)> restored = [];

  @override
  Future<Map<String, dynamic>> restore(String id, String poiId, {String note = ''}) async {
    restored.add((id, poiId));
    return {'status': 'ok', 'ok': true, 'restaurado': poiId, 'excluido': false, 'front': null};
  }

  @override
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision) async {
    decided.add((id, decision.toJson()));
    return decideResult ??
        {
          'status': 'ok',
          'ok': true,
          'estado': switch (decision.action) {
            kMergeActionMerge => kMergeMerged,
            kMergeActionDiscard => kMergeDiscarded,
            _ => kMergeDistinct,
          },
          'excluidos': decision.merge,
          'grupos_cerrados': <String>[],
          'campos_copiados': decision.fields.keys.toList(),
          'descartados': decision.discard,
        };
  }
}
