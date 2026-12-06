import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/screens/admin/place_candidate_review.dart';
import 'package:othli_front/screens/admin/place_fields_editor.dart';
import 'package:othli_front/services/place_candidates_service.dart';

void main() {
  test('lee un candidato del motor con su evidencia', () {
    final p = PlaceCandidate.fromJson({
      'poi_id': 'denue_1',
      'name': 'La Reina de la Roma',
      'category': 'restaurant',
      'location': {'lat': 19.41, 'lng': -99.1633},
      'address': 'CAMPECHE 106',
      'alcaldia': 'Cuauhtémoc',
      'colonia': 'Roma Sur',
      'motivo': 'posible_duplicado',
      'motivo_texto': 'Google lo confirma, pero…',
      'evidencia': {
        'denue': {'actividad': 'Restaurantes', 'tamano': '6 a 10 personas'},
        'google': {'status': 'OPERATIONAL', 'place_id': 'g1', 'distance_m': 1},
        'overture': null,
        'revisado_el': '2026-12-05T12:00:00+00:00',
      },
      'parecido_a': {'poi_id': 'osm_1', 'name': 'Taquería La Reina', 'distance_m': 445},
      'status': 'pendiente',
    });
    expect(p.id, 'denue_1');
    expect(p.hasLocation, isTrue);
    expect(p.reason, 'posible_duplicado');
    expect(kCandidateReasons[p.reason], 'Posible duplicado');
    expect(p.google?['place_id'], 'g1');
    expect(p.overture, isNull);
    expect(p.similar?['distance_m'], 445);
    expect(p.status, kCandidatePending);
  });

  test('sin ubicación ni evidencia no truena', () {
    final p = PlaceCandidate.fromJson({'poi_id': 'denue_2', 'name': 'X', 'category': 'cafe', 'motivo': 'probable'});
    expect(p.hasLocation, isFalse);
    expect(p.denue, isEmpty);
    expect(p.google, isNull);
    expect(p.similar, isNull);
  });

  test('las categorías que se pueden elegir son las que acepta el motor', () {
    expect(kCandidateCategories.keys.toSet(), {
      'restaurant',
      'cafe',
      'bakery',
      'bar',
      'nightclub',
      'books',
      'museum',
      'theatre',
      'arts_centre',
      'cinema',
      // revision.py → SHOP_CATEGORIES (recolector/agente-pleno)
      'music_store',
      'antiques',
      'crafts',
      'art_design',
      'bazaar',
    });
  });

  test('lee lo que dice cada fuente y el dato que lo mandó a revisión', () {
    final p = PlaceCandidate.fromJson({
      'poi_id': 'denue_3',
      'name': 'Rooms Bar',
      'category': 'bar',
      'motivo': 'cerrado_temporal',
      'verificar': {
        'por_revisar': 'estado',
        'nombre': {'denue': 'ROOMS BAR', 'google': 'ROOMS', 'google_igual': false},
        'estado': {'google': 'CLOSED_TEMPORARILY', 'overture': null},
      },
    });
    expect(p.flagged, 'estado');
    expect(p.sources('nombre')['google'], 'ROOMS');
    expect(p.sources('ubicacion'), isEmpty);
    expect(p.initialStatus, 'closed_temporarily');
    expect(PlaceCandidate.fromJson({'poi_id': 'x', 'motivo': 'probable'}).initialStatus, 'operational');
  });

  test('alcaldías y estados son los que acepta el motor', () {
    expect(kCdmxAlcaldias.length, 16);
    expect(kCdmxAlcaldias, contains('Cuauhtémoc'));
    expect(kCandidateStatuses.keys.toSet(), {'operational', 'closed_temporarily'});
  });

  test('entiende coordenadas pegadas a mano o de Google Maps', () {
    expect(parseCoords('19.4141, -99.1602'), (19.4141, -99.1602));
    expect(parseCoords('19.4141 -99.1602'), (19.4141, -99.1602));
    expect(parseCoords('https://www.google.com/maps/@19.4141395,-99.1602088,17z'), (19.4141395, -99.1602088));
    expect(parseCoords('Campeche 106'), isNull);
    expect(cleanSpaces('  La Reina   Roma '), 'La Reina Roma');
    expect(postalCode(2490), '02490');
    expect(postalCode('06700'), '06700');
  });

  test('un lugar del catálogo que mandó un agente, con sus solicitudes y sugerencias', () {
    final c = PlaceCandidate.fromJson({
      'poi_id': 'osm_1',
      'name': 'Café Tacuba',
      'category': 'restaurant',
      'location': {'lat': 19.43, 'lng': -99.13},
      'tipo': 'existente',
      'motivo': 'horario_dudoso',
      'motivo_texto': 'Tres viajes llegaron con el lugar cerrado.',
      'agentes': ['critico', 'evaluador'],
      'solicitudes': [
        {
          'agente': 'evaluador',
          'motivo': 'horario_dudoso',
          'detalle': 'Tres viajes llegaron con el lugar cerrado.',
          'evidencia': {
            'viajes': ['a', 'b'],
          },
          'sugerencias': {'opening_hours': 'Tu-Su 14:00-22:00'},
          'pedido_el': '2026-12-06T12:00:00+00:00',
          'veces': 2,
        },
        {
          'agente': 'critico',
          'motivo': 'queja_usuarios',
          'detalle': 'Quejas de precio.',
          'sugerencias': {'price_level': 3},
        },
      ],
      'status': 'pendiente',
    });
    expect(c.isExisting, isTrue);
    expect(c.agents, ['critico', 'evaluador']);
    expect(c.requests.first.times, 2);
    expect(c.suggestions, {'opening_hours': 'Tu-Su 14:00-22:00', 'price_level': 3});
    expect(c.verify, isEmpty);
    // Los de la cola anterior al cambio son del alta y los mandó el Recolector.
    final old = PlaceCandidate.fromJson({'poi_id': 'denue_1', 'name': 'X', 'motivo': 'probable'});
    expect(old.isExisting, isFalse);
    expect(old.agents, ['recolector']);
    expect(humanizeKey('horario_dudoso'), 'Horario dudoso');
  });

  test('la vista previa trae los datos editables', () {
    final p = CandidatePreview.fromJson({
      'tipo': 'existente',
      'place': {'name': 'X'},
      'correcciones': {},
      'campos': [
        {'key': 'price_level', 'label': 'Nivel de precio', 'group': 'publico', 'type': 'entero', 'min': 0, 'max': 4},
        {
          'key': 'feedback_boost',
          'label': 'feedback_boost',
          'group': 'interno',
          'type': 'numero',
          'editable': false,
          'why_not': 'Lo recalcula',
        },
      ],
    });
    expect(p.kind, 'existente');
    expect((p.fields.first.isPublic, p.fields.first.max), (true, 4));
    expect((p.fields.last.editable, p.fields.last.whyNot), (false, 'Lo recalcula'));
  });

  test('lee lo que se escribe en cada tipo de dato', () {
    const entero = FieldSpec(key: 'price_level', label: 'Nivel', group: 'publico', type: 'entero', min: 0, max: 4);
    expect(parseFieldText(entero, '2'), (2, null));
    expect(parseFieldText(entero, '7').$2, isNotNull);
    expect(parseFieldText(entero, 'dos').$2, isNotNull);
    expect(parseFieldText(entero, ''), (null, null)); // vacío = sin dato
    const name = FieldSpec(key: 'name', label: 'Nombre', group: 'publico', type: 'texto', min: 2, max: 120);
    expect(parseFieldText(name, '  La  Reina ').$1, 'La Reina');
    expect(parseFieldText(name, '').$2, isNotNull); // no puede quedar vacío
    const mapa = FieldSpec(key: 'oep_axes', label: 'Ejes', group: 'interno', type: 'mapa');
    expect(parseFieldText(mapa, '{"a": 1}').$1, {'a': 1});
    expect(parseFieldText(mapa, '{no').$2, isNotNull);
    const loc = FieldSpec(key: 'location', label: 'Ubicación', group: 'publico', type: 'ubicacion');
    expect(parseFieldText(loc, '19.43, -99.13').$1, {'lat': 19.43, 'lng': -99.13});
    expect(fieldText(loc, {'lat': 19.43, 'lng': -99.13}), '19.43, -99.13');
    const url = FieldSpec(key: 'photo_url', label: 'Foto', group: 'publico', type: 'url');
    expect(parseFieldText(url, 'http://x').$2, isNotNull);
    expect(sameValue(2, 2.0), isTrue);
    expect(sameValue({'a': 1, 'b': 2}, {'b': 2, 'a': 1}), isTrue);
    expect(fieldSummary(null), 'Sin dato');
    expect(fieldSummary(true), 'Sí');
    const cat = FieldSpec(key: 'category', label: 'Categoría', group: 'publico', type: 'opcion');
    expect(optionLabel(cat, 'museum'), 'Museo (museum)');
    // Usos del recinto (revision: lista con las categorías del catálogo) y tiendas nuevas del alta
    const usos = FieldSpec(key: 'usos', label: 'Usos del recinto', group: 'publico', type: 'lista');
    expect(optionLabel(usos, 'restaurant'), 'Restaurante (restaurant)');
    expect(optionLabel(usos, 'music_store'), 'Discos (music_store)');
    expect(optionLabel(usos, 'museum_shop'), 'Tienda del Museo (museum_shop)'); // solo uso, nunca categoría
    expect(kCandidateCategories['bazaar'], 'Bazar');
    expect(kCandidateCategories['art_design'], 'Arte y diseño');
    expect(optionLabel(cat, ''), 'Sin dato');
  });

  test('el error del motor se muestra tal cual; sin detalle, el aviso genérico', () {
    expect(
      engineError(StateError('Horario: no entiendo «lunes a viernes».'), 'Intenta de nuevo.'),
      'Horario: no entiendo «lunes a viernes».',
    );
    expect(engineError(StateError('El servidor respondió 500.'), 'Intenta de nuevo.'), 'Intenta de nuevo.');
    expect(engineError(Exception('boom'), 'Intenta de nuevo.'), 'Intenta de nuevo.');
  });

  test('la evidencia de un agente se lee: días en orden, listas de mapas en renglones', () {
    // Como la manda el Comparador (horario_imposible, 6-dic): el mapa llega sin orden
    final lectura = {'viernes': 'cerrado', 'domingo': 'cerrado', 'lunes': 'cerrado', 'martes': '09:00–18:00'};
    expect(evidenceSummary(lectura), 'Lunes: cerrado · Martes: 09:00–18:00 · Viernes: cerrado · Domingo: cerrado');
    expect(evidenceSummary({'veces': 3, 'pedido': 'jazz'}), 'Veces: 3 · Pedido: jazz');
    expect(
      evidenceSummary([
        {'job': 'j1', 'dia': 0},
        {'job': 'j2'},
      ]),
      'Job: j1 · Dia: 0 | Job: j2',
    );
    expect(evidenceSummary({'lat': 19.4, 'lng': -99.1}), '19.4, -99.1');
    expect(evidenceSummary(null), 'Sin dato');
    expect(evidenceSummary({'a': 'x' * 300}).length, lessThanOrEqualTo(221));
  });
}
