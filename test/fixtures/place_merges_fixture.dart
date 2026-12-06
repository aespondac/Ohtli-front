// Respuesta de ejemplo de GET /v1/admin/place-merges con la forma que arma el motor
// (recolector/agente-pleno d8917b7, fusiones.public_group y lugar; nota compartida §B). Es para pruebas y la vista previa: los pares salen del plan del
// Recolector (6-dic: MODO a 14 m; Galería de Historia y Museo del Caracol a 2 m), pero los demás
// datos (direcciones, campos, señales) son de ejemplo, no del catálogo.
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
        {'poi_id': 'osm_mercado_a', 'name': 'Mercado Hidalgo', 'category': 'marketplace', 'source': 'osm', 'datos': ['opening_hours']},
        {'poi_id': 'osm_mercado_b', 'name': 'Mercado Hidalgo', 'category': 'marketplace', 'source': 'osm', 'datos': []},
        {'poi_id': 'denue_mercado_c', 'name': 'Mercado Público Hidalgo', 'category': 'marketplace', 'source': 'denue', 'datos': ['phone']},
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

  @override
  Future<Map<String, dynamic>> decide(String id, MergeDecision decision) async {
    decided.add((id, decision.toJson()));
    return decideResult ??
        {
          'status': 'ok',
          'ok': true,
          'estado': decision.action == kMergeActionMerge ? kMergeMerged : kMergeDistinct,
          'excluidos': decision.merge,
          'grupos_cerrados': <String>[],
        };
  }
}
