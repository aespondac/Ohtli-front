import 'package:flutter_test/flutter_test.dart';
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
}
