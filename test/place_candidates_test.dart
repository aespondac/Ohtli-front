import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/screens/admin/place_candidate_review.dart';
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
      'restaurant', 'cafe', 'bakery', 'bar', 'nightclub', 'books', 'museum', 'theatre', 'arts_centre', 'cinema',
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
}
