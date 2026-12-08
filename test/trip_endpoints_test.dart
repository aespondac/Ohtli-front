import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/manual_plan.dart';
import 'package:othli_front/services/trip_endpoints.dart';

PlaceSection place(String id, String title, double? lat, double? lng, {bool unplanned = false}) => PlaceSection(
      id: id,
      title: title,
      description: '',
      rating: 0,
      mainPhotoUrl: '',
      secondaryPhotoUrls: const [],
      lat: lat,
      lng: lng,
      unplanned: unplanned,
    );

void main() {
  const zocalo = {'lat': 19.4326, 'lng': -99.1332};
  const coyoacan = {'lat': 19.3497, 'lng': -99.1622};
  final bellas = place('b', 'Bellas Artes', 19.4352, -99.1412);
  final museo = place('m', 'Museo Frida Kahlo', 19.3551, -99.1626);

  test('sin inicio ni fin guardados: primera y última parada con ubicación', () {
    final e = routeEndpointsOf(sections: [place('x', 'Sin lugar', null, null), bellas, museo, place('d', 'Desvío', 19.4, -99.1, unplanned: true)]);
    expect(e.start!.sectionId, 'b');
    expect(e.end!.sectionId, 'm');
    expect(e.start!.derived, isTrue);
    expect(e.roundTrip, isFalse);
    expect(e.labelFor('b'), 'Inicio');
    expect(e.labelFor('m'), 'Fin');
  });

  test('una sola parada es inicio y fin', () {
    final e = routeEndpointsOf(sections: [bellas]);
    expect(e.labelFor('b'), 'Inicio y fin');
    expect(e.roundTrip, isTrue);
  });

  test('inicio y fin guardados aparte de las paradas', () {
    final e = routeEndpointsOf(
      startPoint: {'name': 'Casa', ...zocalo},
      endPoint: {'name': 'Coyoacán', ...coyoacan},
      sections: [bellas, museo],
    );
    expect(e.start!.name, 'Casa');
    expect(e.start!.sectionId, isNull);
    expect(e.end!.sectionId, isNull);
    expect(e.start!.derived, isFalse);
  });

  test('el inicio guardado en la primera parada la marca', () {
    final e = routeEndpointsOf(startPoint: {'name': '', 'lat': 19.43521, 'lng': -99.14121}, sections: [bellas, museo]);
    expect(e.start!.sectionId, 'b');
    expect(e.start!.name, 'Bellas Artes');
  });

  test('plan con IA de ida y vuelta: termina con el regreso al punto de partida', () {
    final e = routeEndpointsOf(
      startPoint: {'name': 'Hotel', ...zocalo},
      sections: [bellas, museo, TransferSection(id: 't', notes: 'Regreso al punto de partida')],
    );
    expect(e.end!.name, 'Hotel');
    expect(e.end!.sectionId, isNull);
    expect(e.roundTrip, isTrue);
  });

  test('plan a mano: las paradas de partida y llegada', () {
    int n = 0;
    final s = manualPlanSections(
      routeShape: 'ambos',
      originName: 'Zócalo',
      origin: zocalo,
      destinationName: 'Coyoacán',
      destination: coyoacan,
      newId: (tag) => 's${n++}_$tag',
    );
    final e = routeEndpointsOf(sections: [s.first, bellas, s.last]);
    expect(e.start!.name, 'Zócalo');
    expect(e.labelFor(s.first.id), 'Inicio');
    expect(e.labelFor(s.last.id), 'Fin');
  });

  test('sin paradas con ubicación no hay inicio ni fin', () {
    expect(routeEndpointsOf(sections: [place('x', 'Sin lugar', null, null)]).isEmpty, isTrue);
  });

  group('optionEndpointsOf (alternativas del planificador)', () {
    // Plan real del 7-dic (job_a14e2990): «libre» en bici por Coyoacán. El planificador manda el
    // centro de la zona como origin y también como destination de relleno.
    const zona = {'lat': 19.35, 'lng': -99.1622};
    final route = [
      {'name': 'Museo "Frida Kahlo"', 'location': {'lat': 19.3551, 'lng': -99.1626}},
      {'name': 'Bazar el Artesano Mexicano', 'lat': 19.3497, 'lng': -99.1617},
      {'name': 'Mercado de Coyoacán', 'lat': 19.3519, 'lng': -99.1610},
      {'name': 'Panaderia la Espiga Dorada', 'location': {'lat': 19.3601, 'lng': -99.1398}},
    ];
    Map<String, dynamic> req(String topology, {Object? origin = zona, Object? destination = zona}) => {
          'topology': topology,
          'origin': origin,
          'origin_name': 'Coyoacán',
          'destination': destination,
        };

    test('libre: empieza en la primera parada y termina en la última, no en el centro de la zona', () {
      final e = optionEndpointsOf(request: req('libre'), route: route);
      expect(e.start, {'name': 'Museo "Frida Kahlo"', 'lat': 19.3551, 'lng': -99.1626});
      expect(e.end!['lat'], 19.3601);
      expect(e.end!['lng'], -99.1398);
      expect(e.end!['name'], 'Última parada · Panaderia la Espiga Dorada');
    });

    test('radio: sale del punto pedido y termina en la última parada', () {
      final e = optionEndpointsOf(request: req('radio'), route: route);
      expect(e.start, {'name': 'Coyoacán', 'lat': 19.35, 'lng': -99.1622});
      expect(e.end!['lat'], 19.3601);
    });

    test('radio con un destino distinto de relleno tampoco lo toma como llegada', () {
      final e = optionEndpointsOf(request: req('radio', destination: zocalo), route: route);
      expect(e.end!['lat'], 19.3601);
    });

    test('ida y vuelta: anillo o traslado final al origen terminan en el inicio', () {
      final anillo = optionEndpointsOf(request: req('anillo'), route: route);
      expect(anillo.end, anillo.start);
      final regreso = optionEndpointsOf(request: req('radio'), route: route, finalLeg: {'to': 'origin'});
      expect(regreso.end, regreso.start);
    });

    test('fin: empieza en la primera parada y termina en el final pedido', () {
      // Con «fin» el planificador manda el final como origin y como destination.
      final e = optionEndpointsOf(
        request: {...req('fin', origin: zocalo, destination: zocalo), 'destination_name': 'Zócalo'},
        route: route,
      );
      expect(e.start!['name'], 'Museo "Frida Kahlo"');
      expect(e.end, {'name': 'Zócalo', 'lat': 19.4326, 'lng': -99.1332});
    });

    test('elipse: de un punto a otro', () {
      final e = optionEndpointsOf(request: req('elipse', origin: coyoacan, destination: zocalo), route: route);
      expect(e.start!['lat'], 19.3497);
      expect(e.end!['name'], 'Punto final');
      expect(e.end!['lat'], 19.4326);
    });

    test('forma desconocida (trabajos viejos): el destino cuenta si no es el inicio', () {
      expect(optionEndpointsOf(request: req('', destination: zocalo), route: route).end!['lat'], 19.4326);
      expect(optionEndpointsOf(request: req(''), route: route).end!['lat'], 19.3601);
    });

    test('sin solicitud ni paradas no hay inicio ni fin', () {
      final e = optionEndpointsOf(request: const {}, route: const []);
      expect(e.start, isNull);
      expect(e.end, isNull);
    });
  });

  group('enlace a Google Maps de una alternativa', () {
    const escom = {'lat': 19.504, 'lng': -99.146};
    final route = [
      {'name': 'Bellas Artes', 'lat': 19.4352, 'lng': -99.1412},
      {'name': 'Museo Frida Kahlo', 'location': {'lat': 19.3551, 'lng': -99.1626}},
    ];

    test('ruta abierta: del inicio a las paradas y al punto final', () {
      final url = optionGoogleMapsUrl(route: route, start: escom, end: zocalo, travelMode: 'transit');
      expect(url, contains('origin=19.504,-99.146'));
      expect(url, contains('destination=19.4326,-99.1332'));
      expect(url, contains('waypoints=19.4352,-99.1412|19.3551,-99.1626'));
      expect(url, endsWith('&travelmode=transit'));
    });

    test('ida y vuelta: sale y regresa al mismo punto', () {
      final url = optionGoogleMapsUrl(route: route, start: escom, end: escom, travelMode: 'walking');
      expect(url, contains('origin=19.504,-99.146'));
      expect(url, contains('destination=19.504,-99.146'));
      expect(url, contains('waypoints=19.4352,-99.1412|19.3551,-99.1626'));
    });

    test('una parada con punto final: no se queda en la parada', () {
      final url = optionGoogleMapsUrl(route: [route.first], start: escom, end: coyoacan, travelMode: 'driving');
      expect(url, contains('origin=19.504,-99.146'));
      expect(url, contains('destination=19.3497,-99.1622'));
      expect(url, contains('waypoints=19.4352,-99.1412'));
    });

    test('inicio y fin en las paradas: no se repiten', () {
      final url = optionGoogleMapsUrl(
          route: route, start: {'lat': 19.4352, 'lng': -99.1412}, end: {'lat': 19.3551, 'lng': -99.1626}, travelMode: 'walking');
      expect(url, contains('origin=19.4352,-99.1412'));
      expect(url, contains('destination=19.3551,-99.1626'));
      expect(url, isNot(contains('waypoints')));
    });

    test('una sola parada sin inicio ni fin: Google parte de donde esté la persona', () {
      final url = optionGoogleMapsUrl(route: [route.first], travelMode: 'walking');
      expect(url, isNot(contains('origin=')));
      expect(url, contains('destination=19.4352,-99.1412'));
    });

    test('parada sin coordenadas: va por nombre; sin paradas, vacío', () {
      expect(optionGoogleMapsUrl(route: [{'name': 'Mercado de Jamaica'}], end: zocalo, travelMode: 'walking'),
          contains('origin=Mercado%20de%20Jamaica%2C%20CDMX'));
      expect(optionGoogleMapsUrl(route: const [], start: escom, travelMode: 'walking'), isEmpty);
    });
  });

  group('traslados de una alternativa (Cómo llegar en planes)', () {
    const tepepan = {'name': 'Arenal Tepepan', 'lat': 19.287, 'lng': -99.153};
    final route = [
      {'name': 'Casa Frisac', 'lat': 19.2930, 'lng': -99.1650, 'arrival_time': '18:25', 'departure_time': '19:40',
        'travel_time_from_prev_mins': 25, 'travel_distance_from_prev_km': 1.9, 'transport_mode': 'walking'},
      {'name': 'Kiosco', 'lat': 19.2932, 'lng': -99.1651, 'arrival_time': '19:41',
        'travel_time_from_prev_mins': 1, 'travel_distance_from_prev_km': 0.02, 'transport_mode': 'walking'},
      {'name': 'Jardín', 'location': {'lat': 19.2890, 'lng': -99.1690}, 'departure_time': '22:00',
        'travel_time_from_prev_mins': 12, 'travel_distance_from_prev_km': 0.9, 'transport_mode': 'metro'},
    ];

    test('salida, tramos entre paradas y regreso, en orden', () {
      final legs = optionLegs(
          route: route, start: tepepan, end: tepepan,
          finalLeg: {'to': 'origin', 'mins': 25, 'km': 1.8, 'transport_mode': 'walking'});
      expect(legs.map((l) => l.kind), ['salida', 'entre', 'entre', 'regreso']);
      final salida = legs.first;
      expect(salida.fromName, 'Arenal Tepepan');
      expect(salida.from, (lat: 19.287, lng: -99.153));
      expect(salida.toName, 'Casa Frisac');
      expect(salida.mins, 25);
      expect(salida.leaveAt, '18:00', reason: 'llega 18:25 tras 25 min');
      expect(legs[1].km, 0.02, reason: 'paradas pegadas: la tarjeta no ofrece Cómo llegar');
      expect(legs[2].mode, 'metro');
      expect(legs[2].to, (lat: 19.2890, lng: -99.1690), reason: 'ubicación en location');
      expect(legs[2].leaveAt, '19:41');
      expect(legs.last.toName, 'Arenal Tepepan');
      expect(legs.last.leaveAt, '22:00');
    });

    test('sin inicio aparte ni último tramo: solo entre paradas', () {
      final legs = optionLegs(route: route, start: {'lat': 19.2930, 'lng': -99.1650});
      expect(legs.map((l) => l.kind), ['entre', 'entre']);
    });

    test('ruta abierta: el último tramo va al punto final', () {
      final legs = optionLegs(
          route: route, start: tepepan, end: const {'name': 'Bosque de Tlalpan', 'lat': 19.29, 'lng': -99.19},
          finalLeg: {'to': 'destination', 'mins': 14, 'km': 1.1});
      expect(legs.last.kind, 'final');
      expect(legs.last.toName, 'Bosque de Tlalpan');
      expect(legs.last.mode, 'walking');
    });

    test('ya en el fin (menos de 50 m) o sin paradas: sin ese tramo', () {
      expect(optionLegs(route: route, end: tepepan, finalLeg: {'to': 'origin', 'km': 0.01}).map((l) => l.kind),
          ['entre', 'entre']);
      expect(optionLegs(route: const [], start: tepepan), isEmpty);
    });
  });
}
