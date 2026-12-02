import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/route_directions.dart';

Map<String, dynamic> dur(int secs, String text) => {'value': secs, 'text': text};

/// Respuesta de ejemplo, con la forma de JSON.stringify(DirectionsResult) de Maps JS.
Map<String, dynamic> sampleTransit() => {
      'routes': [
        {
          'summary': '',
          'warnings': ['Las indicaciones en transporte público son beta.'],
          'legs': [
            {
              'distance': dur(5200, '5.2 km'),
              'duration': dur(1860, '31 min'),
              'departure_time': {'text': '10:02', 'value': '2026-12-01T16:02:00.000Z'},
              'arrival_time': {'text': '10:33', 'value': '2026-12-01T16:33:00.000Z'},
              'steps': [
                {
                  'travel_mode': 'WALKING',
                  'instructions': 'Camina hasta <b>Zócalo/Tenochtitlan</b>',
                  'distance': dur(300, '300 m'),
                  'duration': dur(240, '4 min'),
                  'steps': [
                    {'instructions': 'Dirígete al <b>sur</b> por <b>Plaza de la Constitución</b>'},
                    {'instructions': 'Gira a la <b>derecha</b><div style="font-size:0.9em">El destino está a la izquierda</div>'},
                  ],
                },
                {
                  'travel_mode': 'TRANSIT',
                  'instructions': 'Metro hacia Tasqueña',
                  'distance': dur(2000, '2 km'),
                  'duration': dur(420, '7 min'),
                  'transit': {
                    'departure_stop': {'name': 'Zócalo/Tenochtitlan'},
                    'arrival_stop': {'name': 'Pino Suárez'},
                    'headsign': 'Tasqueña',
                    'num_stops': 1,
                    'line': {
                      'short_name': '2',
                      'name': 'Línea 2',
                      'color': '#0072bc',
                      'text_color': '#ffffff',
                      'vehicle': {'type': 'SUBWAY', 'name': 'Metro'},
                    },
                  },
                },
                {
                  'travel_mode': 'TRANSIT',
                  'instructions': 'Metro hacia Observatorio',
                  'distance': dur(2700, '2.7 km'),
                  'duration': dur(900, '15 min'),
                  'transit': {
                    'departure_stop': {'name': 'Pino Suárez'},
                    'arrival_stop': {'name': 'Insurgentes'},
                    'headsign': 'Observatorio',
                    'num_stops': 5,
                    'line': {'short_name': '1', 'name': 'Línea 1', 'color': '#e9468f', 'vehicle': {'type': 'SUBWAY', 'name': 'Metro'}},
                  },
                },
                {
                  'travel_mode': 'WALKING',
                  'instructions': 'Camina hasta Glorieta de Insurgentes',
                  'distance': dur(200, '200 m'),
                  'duration': dur(300, '5 min'),
                },
              ],
            },
          ],
        },
        {
          'summary': '',
          'legs': [
            {
              'distance': dur(4800, '4.8 km'),
              'duration': dur(1500, '25 min'),
              'steps': [
                {'travel_mode': 'WALKING', 'instructions': 'Camina hasta República de Argentina', 'distance': dur(700, '700 m'), 'duration': dur(600, '10 min')},
                {
                  'travel_mode': 'TRANSIT',
                  'instructions': 'Metrobús hacia Buenavista',
                  'distance': dur(4300, '4.3 km'),
                  'duration': dur(1080, '18 min'),
                  'transit_details': {
                    'departure_stop': {'name': 'República de Argentina'},
                    'arrival_stop': {'name': 'Hamburgo'},
                    'num_stops': 8,
                    'line': {'short_name': '4', 'vehicle': {'type': 'BUS', 'name': 'Metrobús'}},
                  },
                },
              ],
            },
          ],
        },
      ],
    };

void main() {
  test('cada modo pide lo que le toca a Google', () {
    expect(directionsSpecFor('walking').travelMode, 'WALKING');
    expect(directionsSpecFor('trajinera').travelMode, 'WALKING');
    expect(directionsSpecFor('bike').travelMode, 'BICYCLING');
    expect(directionsSpecFor('taxi').travelMode, 'DRIVING');
    expect(directionsSpecFor('metro').transitModes, ['SUBWAY']);
    expect(directionsSpecFor('metrobus').transitModes, ['BUS']);
    expect(directionsSpecFor('tren_ligero').transitModes, contains('TRAM'));
    expect(directionsSpecFor('cablebus').isTransit, isTrue);
    expect(directionsSpecFor('cablebus').transitModes, isEmpty);
    expect(directionsSpecFor('metro').urlMode, 'transit');
  });

  test('lee las rutas, de la más rápida a la más lenta', () {
    final routes = parseDirectionsResult(sampleTransit());
    expect(routes.length, 2);
    expect(routes.first.durationText, '25 min');
    expect(routes.first.summary, 'Metrobús 4');
    final metro = routes[1];
    expect(metro.summary, 'Metro 2 → Metro 1');
    expect(metro.transfers, 1);
    expect(metro.walkingSecs, 540);
    expect(metro.departureTime, '10:02');
    expect(metro.arrivalTime, '10:33');
    expect(metro.distanceKm, 5.2);
    expect(metro.durationMins, 31);
    expect(metro.warnings, hasLength(1));
  });

  test('cada tramo en transporte dice qué tomar, dónde y dónde bajar', () {
    final metro = parseDirectionsResult(sampleTransit())[1];
    final l2 = metro.transitSteps.first;
    expect(l2.lineColor, '#0072bc');
    expect(l2.transitSentence, 'Toma Metro 2 dirección Tasqueña en Zócalo/Tenochtitlan; baja en Pino Suárez (1 parada)');
    expect(metro.transitSteps[1].transitSentence, contains('(5 paradas)'));
    // Las indicaciones a pie vienen sin HTML.
    expect(metro.steps.first.instruction, 'Camina hasta Zócalo/Tenochtitlan');
    expect(metro.steps.first.details, ['Dirígete al sur por Plaza de la Constitución', 'Gira a la derecha · El destino está a la izquierda']);
  });

  test('las notas del traslado resumen las líneas', () {
    final metro = parseDirectionsResult(sampleTransit())[1];
    expect(metro.notesText, 'Metro 2 dir. Tasqueña de Zócalo/Tenochtitlan a Pino Suárez; luego Metro 1 dir. Observatorio de Pino Suárez a Insurgentes');
  });

  test('etiquetas para elegir: más rápida, menos transbordos, menos caminata', () {
    final routes = parseDirectionsResult(sampleTransit());
    final b = routeBadges(routes);
    expect(b[0], containsAll(['Más rápida', 'Menos transbordos']));
    expect(b[1], ['Menos caminata']);
    expect(routeBadges(routes.take(1).toList())[0], isEmpty);
  });

  test('enlace a Google Maps con el modo y lugares sin coordenadas por nombre', () {
    final a = PlaceSection(id: 'a', title: 'Zócalo', description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const [], lat: 19.4326, lng: -99.1332);
    final b = PlaceSection(id: 'b', title: 'Museo Soumaya', description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const []);
    final url = googleMapsDirectionsUrl(origin: placeQuery(a), destination: placeQuery(b), travelMode: 'transit');
    expect(url, startsWith('https://www.google.com/maps/dir/?api=1&origin=19.4326%2C-99.1332'));
    expect(url, contains('destination=Museo%20Soumaya%2C%20Ciudad%20de%20M%C3%A9xico'));
    expect(url, endsWith('&travelmode=transit'));
  });

  test('una ruta en auto o a pie usa el resumen de Google', () {
    final routes = parseDirectionsResult({
      'routes': [
        {
          'summary': 'Av. Juárez',
          'legs': [
            {
              'distance': dur(1500, '1.5 km'),
              'duration': dur(1200, '20 min'),
              'steps': [
                {'travel_mode': 'WALKING', 'instructions': 'Dirígete al <b>oeste</b>', 'distance': dur(1500, '1.5 km'), 'duration': dur(1200, '20 min')},
              ],
            },
          ],
        },
      ],
    });
    expect(routes.single.summary, 'Av. Juárez');
    expect(routes.single.notesText, 'Por Av. Juárez');
    expect(routes.single.transfers, 0);
  });

  test('hora de salida planeada: el día del viaje a la hora de salida, si no ha pasado', () {
    final now = DateTime(2026, 12, 1, 9);
    expect(plannedDeparture(DateTime(2026, 12, 5), '10:30', now: now), DateTime(2026, 12, 5, 10, 30));
    expect(plannedDeparture(DateTime(2026, 11, 30), '10:30', now: now), isNull);
    expect(plannedDeparture(DateTime(2026, 12, 5), null, now: now), isNull);
    expect(plannedDeparture(DateTime(2026, 12, 5), '25:00', now: now), isNull);
    expect(plannedDeparture(null, '10:30', now: now), isNull);
  });

  test('una respuesta vacía o rara no truena', () {
    expect(parseDirectionsResult({}), isEmpty);
    expect(parseDirectionsResult({'routes': ['x', {'legs': []}]}), isEmpty);
  });
}
