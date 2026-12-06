import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/screens/trips/trip_planner_page.dart' show dismissedDetectedTags, readingReviewedFor;
import 'package:othli_front/services/trip_intent_service.dart';

/// Correcciones del Intérprete: el front guarda el id de la lectura de /v1/trip-intent y lo devuelve
/// al generar (`lectura_id`), para que el motor compare lo que entendió con lo que la persona mandó.
void main() {
  Map<String, dynamic> read({Object? id}) => {
        'fields': {'transport_mode': 'walking', 'budget': 300},
        'places': [
          {'poi_id': 'sic_museo_1', 'name': 'Museo'},
        ],
        'lectura_id': ?id,
      };

  test('la lectura completa trae su id', () {
    expect(TripIntent.fromJson(read(id: 'lec_3f2a9c_01')).readingId, 'lec_3f2a9c_01');
  });

  test('sin id del motor (versión anterior o lectura rápida) no hay nada que mandar', () {
    expect(TripIntent.fromJson(read()).readingId, isNull);
    expect(TripIntent.fromJson(read(id: '')).readingId, isNull);
  });

  test('un id con otra forma no se manda', () {
    expect(TripIntent.fromJson(read(id: 'con espacios')).readingId, isNull);
    expect(TripIntent.fromJson(read(id: 'a' * 65)).readingId, isNull);
    expect(TripIntent.fromJson(read(id: '../x')).readingId, isNull);
    expect(TripIntent.fromJson(read(id: 123)).readingId, '123');
  });

  test('quitar etiquetas que se dejaron como texto conserva el id de la lectura', () {
    final it = TripIntent.fromJson(read(id: 'lec_1')).withoutKinds({'transport', 'budget'});
    expect(it.readingId, 'lec_1');
    expect(it.transportMode, isNull);
  });

  test('lectura_revisada solo va con lectura_id', () {
    expect(readingReviewedFor('lec_1', true), isTrue);
    expect(readingReviewedFor('lec_1', false), isFalse); // generó directo, sin revisión
    expect(readingReviewedFor(null, true), isNull);
  });

  group('dismissed_tags', () {
    const catalog = ['Cafés', 'Museos', 'Mezcal y pulque', 'Tranquilo'];

    test('solo las detectadas en el texto que la persona quitó, en el orden del catálogo', () {
      expect(dismissedDetectedTags(catalog, detected: {'Tranquilo', 'Cafés', 'Museos'}, dismissed: {'Tranquilo', 'Cafés'}, picked: {}),
          ['Cafés', 'Tranquilo']);
    });

    test('una elegida a mano y quitada no va: el texto no la menciona', () {
      expect(dismissedDetectedTags(catalog, detected: {'Cafés'}, dismissed: {'Museos'}, picked: {}), isNull);
    });

    test('quitada y vuelta a elegir no va', () {
      expect(dismissedDetectedTags(catalog, detected: {'Cafés'}, dismissed: {'Cafés'}, picked: {'Cafés'}), isNull);
    });

    test('sin etiquetas quitadas no se manda nada', () {
      expect(dismissedDetectedTags(catalog, detected: {'Cafés'}, dismissed: {}, picked: {}), isNull);
    });
  });
}
