import 'package:flutter_test/flutter_test.dart';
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
}
