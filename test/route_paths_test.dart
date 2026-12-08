import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/route_paths.dart';
import 'package:othli_front/services/trip_endpoints.dart' show routeEndpointsOf;

PlaceSection p(String id, double lat, double lng) =>
    PlaceSection(id: id, title: id, description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const [], lat: lat, lng: lng);

void main() {
  group('Trazo por tramos', () {
    test('la polilínea codificada va y vuelve', () {
      final pts = [
        [19.43261, -99.13321],
        [19.43512, -99.14123],
        [19.41891, -99.16271],
      ];
      final back = decodePath(encodePath(pts));
      expect(back.length, 3);
      for (int i = 0; i < 3; i++) {
        expect(back[i][0], closeTo(pts[i][0], 1e-5));
        expect(back[i][1], closeTo(pts[i][1], 1e-5));
      }
      // Ejemplo oficial de Google.
      expect(encodePath([
        [38.5, -120.2],
        [40.7, -120.95],
        [43.252, -126.453],
      ]), '_p~iF~ps|U_ulLnnqC_mqNvxq`@');
      expect(decodePath('roto'), isA<List<List<double>>>());
    });

    test('perfil según el medio', () {
      expect(routeProfileFor('walking'), 'foot');
      expect(routeProfileFor('bike'), 'bike');
      expect(routeProfileFor('taxi'), 'car');
      expect(routeProfileFor('metro'), 'transit');
      expect(routeProfileFor('metrobus'), 'transit');
      expect(routeProfileFor('other'), isNull);
    });

    test('al aceptar, cada traslado se queda con su pedazo del trazo', () {
      // Salida en (0,0) → parada A (0,1) → parada B (0,2) → regreso a (0,0).
      final geometry = [
        [19.0, -99.0],
        [19.0, -98.5],
        [19.0, -98.0], // A
        [19.0, -97.5],
        [19.0, -97.0], // B
        [19.0, -98.0],
        [19.0, -99.0],
      ];
      final sections = <TripSection>[
        TransferSection(id: 'salida', isEstimated: true),
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab', isEstimated: true),
        p('B', 19.0, -97.0),
        TransferSection(id: 'regreso', isEstimated: true),
      ];
      final out = withEngineRoute(sections, geometry).whereType<TransferSection>().toList();
      List<List<double>> pts(String id) => decodePath(out.firstWhere((t) => t.id == id).path!);
      expect(pts('salida').first, [19.0, -99.0]);
      expect(pts('salida').last, [19.0, -98.0]);
      expect(pts('ab').first, [19.0, -98.0]);
      expect(pts('ab').last, [19.0, -97.0]);
      expect(pts('regreso').last, [19.0, -99.0]);
      // Recién aceptado nada está viejo.
      expect(staleLegs(withEngineRoute(sections, geometry)), isEmpty);

      // En metro no se usa el trazo del motor (es a pie): queda pendiente para rutearse.
      final metro = [for (final s in sections) s.id == 'ab' ? (s as TransferSection).copyWith(mode: 'metro') : s];
      final routed = withEngineRoute(metro, geometry);
      expect((routed.firstWhere((s) => s.id == 'ab') as TransferSection).path, isNull);
      expect(staleLegs(routed).map((r) => (r.transferId, r.profile)), [('ab', 'transit')]);
    });

    test('al mover una parada solo se vuelven a trazar sus tramos', () {
      final geometry = [
        [19.0, -99.0],
        [19.0, -98.0],
        [19.0, -97.0],
        [19.0, -99.0],
      ];
      var sections = withEngineRoute(<TripSection>[
        TransferSection(id: 'salida'),
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab'),
        p('B', 19.0, -97.0),
        TransferSection(id: 'regreso'),
      ], geometry);
      // B cambia de lugar: cambian 'ab' y el regreso, no la salida.
      sections = [for (final s in sections) s.id == 'B' ? p('B', 19.1, -97.0) : s];
      final stale = staleLegs(sections);
      expect(stale.map((r) => r.transferId), ['ab', 'regreso']);
      // El regreso conserva su punto de llegada guardado.
      final back = stale.last;
      expect(back.to.lat, closeTo(19.0, 1e-9));
      expect(back.to.lng, closeTo(-99.0, 1e-9));
      // Cambiar el medio también lo vuelve viejo.
      final car = [for (final s in sections) s.id == 'salida' ? (s as TransferSection).copyWith(mode: 'car') : s];
      expect(staleLegs(car).map((r) => r.transferId), contains('salida'));
    });

    test('la salida y el regreso sin trazo se trazan desde y hasta el punto de partida', () {
      // Como los viajes guardados antes: la salida y el regreso nunca tuvieron trazo ni clave.
      final sections = <TripSection>[
        TransferSection(id: 'salida'),
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab'),
        p('B', 19.0, -97.0),
        TransferSection(id: 'regreso'),
      ];
      // Sin inicio ni fin solo se puede trazar el tramo entre paradas.
      expect(staleLegs(sections).map((r) => r.transferId), ['ab']);
      final home = {'name': 'Zócalo', 'lat': 19.4326, 'lng': -99.1332};
      final ends = legEndpoints(home, home, sections);
      final stale = staleLegs(sections, start: ends.start, end: ends.end);
      expect(stale.map((r) => r.transferId), ['salida', 'ab', 'regreso']);
      expect(stale.first.from.lat, closeTo(19.4326, 1e-9));
      expect(stale.first.to.lng, closeTo(-98.0, 1e-9));
      expect(stale.last.from.lng, closeTo(-97.0, 1e-9));
      expect(stale.last.to.lng, closeTo(-99.1332, 1e-9));
      // Ya trazados con esa clave, no vuelven a salir.
      final routed = [
        for (final s in sections)
          if (s is TransferSection)
            applyLeg(s, stale.firstWhere((r) => r.transferId == s.id), LegRoute.straight(stale.first.from, stale.first.to))
          else
            s,
      ];
      expect(staleLegs(routed, start: ends.start, end: ends.end), isEmpty);
    });

    test('el minimapa recibe aparte el trazo de la salida y del regreso', () {
      final out = encodePath([
        [19.43, -99.13],
        [19.0, -98.0],
      ]);
      final back = encodePath([
        [19.0, -97.0],
        [19.43, -99.13],
      ]);
      final sections = <TripSection>[
        TransferSection(id: 'salida', path: out),
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab', path: encodePath([[19.0, -98.0], [19.0, -97.0]])),
        p('B', 19.0, -97.0),
        TransferSection(id: 'regreso', path: back),
      ];
      final outer = outerLegPaths(sections);
      expect(outer, hasLength(2));
      expect(outer.first.first[0], closeTo(19.43, 1e-5));
      expect(outer.last.last[1], closeTo(-99.13, 1e-5));
    });

    test('si el inicio es la primera parada, no hay salida que trazar', () {
      final sections = <TripSection>[p('A', 19.0, -98.0), TransferSection(id: 'ab'), p('B', 19.0, -97.0)];
      final ends = legEndpoints({'name': 'A', 'lat': 19.0, 'lng': -98.0}, null, sections);
      expect(ends.start, isNull);
      expect(ends.end, isNull);
      expect(staleLegs(sections, start: ends.start, end: ends.end).map((r) => r.transferId), ['ab']);
    });

    test('aplicar un tramo: minutos de la ruta solo si los calculó Ohtli', () {
      const req = LegRequest('t', (lat: 19.0, lng: -99.0), (lat: 19.1, lng: -99.0), 'foot', 'k');
      const route = LegRoute([
        [19.0, -99.0],
        [19.1, -99.0],
      ], km: 11.5, mins: 140);
      final auto = applyLeg(TransferSection(id: 't', isEstimated: true, durationMins: 90), req, route);
      expect(auto.durationMins, 140);
      expect(auto.distanceKm, 11.5);
      expect(auto.pathKey, 'k');
      final hand = applyLeg(TransferSection(id: 't', durationMins: 90), req, route);
      expect(hand.durationMins, 90);
      final straight = applyLeg(TransferSection(id: 't', isEstimated: true, durationMins: 90), req,
          LegRoute.straight((lat: 19.0, lng: -99.0), (lat: 19.1, lng: -99.0)));
      expect(straight.pathEstimated, isTrue);
      expect(straight.durationMins, 90);
      // Se guarda y se lee igual.
      final back = TripSection.fromMap(straight.toMap()) as TransferSection;
      expect(back.path, straight.path);
      expect(back.pathEstimated, isTrue);
      expect(TransferSection(id: 'x').toMap().containsKey('path'), isFalse);
    });

    test('si el motor falla al volver a trazar, se conserva el trazo por calles guardado', () {
      const req = LegRequest('t', (lat: 19.0, lng: -99.0), (lat: 19.1, lng: -99.0), 'transit', 'k');
      final good = TransferSection(
          id: 't', mode: 'metro', path: encodePath([[19.0, -99.0], [19.05, -99.02], [19.1, -99.0]]), pathKey: 'k');
      final straight = LegRoute.straight(req.from, req.to);
      const routed = LegRoute([
        [19.0, -99.0],
        [19.1, -99.0],
      ], parts: 'w0-1');
      // Le faltan las partes a pie: se vuelve a trazar…
      expect(staleLegs([p('A', 19.0, -99.0), good, p('B', 19.1, -99.0)]).length, 1);
      // …pero una recta de respaldo no lo reemplaza; un trazo real sí.
      expect(keepsSavedPath(good, req, straight), isTrue);
      expect(keepsSavedPath(good, req, routed), isFalse);
      // Si el tramo cambió de extremos o ya era una recta, la recta nueva sí se aplica.
      const moved = LegRequest('t', (lat: 19.0, lng: -99.0), (lat: 19.2, lng: -99.0), 'transit', 'k2');
      expect(keepsSavedPath(good, moved, straight), isFalse);
      final wasStraight = TransferSection(id: 't', mode: 'metro', path: good.path, pathKey: 'k', pathEstimated: true);
      expect(keepsSavedPath(wasStraight, req, straight), isFalse);
    });

    test('recorrido completo: trazo guardado y recta donde falta', () {
      final sections = <TripSection>[
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab', path: encodePath([
          [19.0, -98.0],
          [19.05, -97.5],
          [19.0, -97.0],
        ])),
        p('B', 19.0, -97.0),
        p('C', 19.0, -96.0),
      ];
      final route = fullRoute(sections)!;
      expect(route.first, [19.0, -98.0]);
      expect(route, contains(equals([19.05, -97.5])));
      expect(route.last, [19.0, -96.0]);
      expect(fullRoute([p('A', 19, -98), p('B', 19, -97)]), isNull);
    });

    test('tramos por medio para el mapa (US-33)', () {
      final sections = <TripSection>[
        p('A', 19.0, -98.0),
        TransferSection(id: 'ab', mode: 'metro', path: encodePath([
          [19.0, -98.0],
          [19.05, -97.5],
          [19.0, -97.0],
        ])),
        p('B', 19.0, -97.0),
        TransferSection(id: 'bc', mode: 'walking', path: encodePath([
          [19.0, -97.0],
          [19.0, -96.5],
        ])),
        p('C', 19.0, -96.5),
        p('D', 19.0, -96.0),
      ];
      final legs = fullRouteLegs(sections)!;
      expect(legs.map((l) => l.mode), ['metro', 'walking', 'other']);
      expect(legs[0].points.length, 3);
      expect(legs[0].estimated, isFalse);
      expect(legs[2].estimated, isTrue);
      expect(legs[2].points, [
        [19.0, -96.5],
        [19.0, -96.0],
      ]);
      expect(fullRouteLegs([p('A', 19, -98), p('B', 19, -97)]), isNull);
    });

    test('transporte público: se parte en lo que va a pie y a bordo', () {
      // 0→3 a pie (~330 m), 3→5 a bordo (~2.2 km en rectas entre estaciones), 5→8 a pie (~330 m).
      final pts = <List<double>>[
        [19.4300, -99.1400],
        [19.4310, -99.1400],
        [19.4320, -99.1400],
        [19.4330, -99.1400],
        [19.4430, -99.1400],
        [19.4530, -99.1400],
        [19.4540, -99.1400],
        [19.4550, -99.1400],
        [19.4560, -99.1400],
      ];
      final parts = transitParts(pts, [
        (walk: true, meters: 330, mode: null),
        (walk: false, meters: 1900, mode: 'metro'),
        (walk: true, meters: 330, mode: null),
        (walk: true, meters: 0, mode: null),
      ]);
      expect(encodePathParts(parts), 'w0-3,r3-5:metro,w5-8');
      expect(decodePathParts('w0-3,r3-5:metro,w5-8', 9), parts);
      expect(decodePathParts('w0-3,r3-5,w5-8', 9)![1].mode, isNull);
      expect(decodePathParts('w0-3,r3-5,w5-8', 6), isNull);
      expect(decodePathParts('w0-3,r4-5', 9), isNull);
      expect(isRideStep('Toma el Corredor Z1 con dirección X y baja en Luna (4 paradas)'), isTrue);
      expect(isRideStep('Camina 200 m hasta Av. Juárez'), isFalse);
      // Sin indicaciones, todo a bordo.
      expect(encodePathParts(transitParts(pts, const [])), 'r0-8');
      // Se guarda y se lee igual.
      final t = TransferSection(id: 't', mode: 'metro', path: encodePath(pts), pathParts: 'w0-3,r3-5,w5-8');
      expect((TripSection.fromMap(t.toMap()) as TransferSection).pathParts, 'w0-3,r3-5,w5-8');
    });

    test('cada viaje a bordo con su medio: del motor exacto o de sus indicaciones', () {
      final pts = [for (int i = 0; i < 9; i++) [19.43 + i * 0.002, -99.14]];
      // El motor da las partes exactas: un tramo «en metro» que sigue en trolebús.
      final exact = transitPartsFromEngine(pts, const [], rawParts: const [
        {'kind': 'walk', 'from': 0, 'to': 2},
        {'kind': 'ride', 'from': 2, 'to': 4, 'mode': 'metro', 'line': 'Metro Línea 5'},
        {'kind': 'walk', 'from': 4, 'to': 5},
        {'kind': 'ride', 'from': 5, 'to': 7, 'mode': 'trolebus'},
        {'kind': 'walk', 'from': 7, 'to': 8},
      ]);
      expect(exact, 'w0-2,r2-4:metro,w4-5,r5-7:trolebus,w7-8');
      // Si no cuadran con el trazo, se estiman con las indicaciones.
      final steps = [
        {'instruction': 'Camina 400 m hasta Politécnico (Metro Línea 5)', 'distance_m': 440},
        {'instruction': 'Toma el Metro Línea 5 con dirección Pantitlán y baja en La Raza (3 estaciones)', 'distance_m': 440},
        {'instruction': 'Toma el Trolebús Línea 1 con dirección Central del Sur y baja en Bellas Artes', 'distance_m': 440},
        {'instruction': 'Camina 200 m hasta tu destino', 'distance_m': 440},
      ];
      final guessed = transitPartsFromEngine(pts, steps, rawParts: const [
        {'kind': 'walk', 'from': 0, 'to': 20},
      ]);
      expect(guessed, matches(RegExp(r'^w0-\d+,r\d+-\d+:metro,r\d+-\d+:trolebus,w\d+-8$')));
      expect(transitModeOfStep('Toma el Metrobús Línea 6 con dirección El Rosario'), 'metrobus');
      expect(transitModeOfStep('Toma el Corredor Z1 con dirección X y baja en Luna'), 'bus');
      expect(transitModeOfStep('Camina 100 m para transbordar a Corredor Z1'), isNull);
      // En el mapa, cada viaje se pinta del color de su medio.
      final a = p('A', pts.first[0], pts.first[1]), b = p('B', pts.last[0], pts.last[1]);
      final t = TransferSection(id: 'm', mode: 'metro', path: encodePath(pts), pathParts: exact);
      final pieces = routePieces([a, t, b]);
      expect(pieces.map((x) => x.mode).toList(), ['walking', 'metro', 'walking', 'trolebus', 'walking']);
    });

    test('un tramo en transporte público sin partes se vuelve a trazar', () {
      final a = p('A', 19.43, -99.14), b = p('B', 19.456, -99.14);
      final key = legKey((lat: 19.43, lng: -99.14), (lat: 19.456, lng: -99.14), 'transit');
      final path = encodePath([[19.43, -99.14], [19.456, -99.14]]);
      List<TripSection> with_(TransferSection t) => [a, t, b];
      expect(staleLegs(with_(TransferSection(id: 'm', mode: 'metro', path: path, pathKey: key))).map((r) => r.transferId), ['m']);
      expect(staleLegs(with_(TransferSection(id: 'm', mode: 'metro', path: path, pathKey: key, pathParts: 'r0-1:metro'))), isEmpty);
      // Partes guardadas sin el medio de cada viaje: también se vuelve a trazar.
      expect(staleLegs(with_(TransferSection(id: 'm', mode: 'metro', path: path, pathKey: key, pathParts: 'r0-1'))).length, 1);
      expect(staleLegs(with_(TransferSection(id: 'm', mode: 'metro', path: path, pathKey: key, pathParts: 'w0-1'))), isEmpty);
      // Una recta de respaldo no se vuelve a pedir por esto.
      expect(staleLegs(with_(TransferSection(id: 'm', mode: 'metro', path: path, pathKey: key, pathEstimated: true))), isEmpty);
      // Aplicar la ruta guarda las partes; sin partes (a pie) las borra.
      const req = LegRequest('m', (lat: 19.43, lng: -99.14), (lat: 19.456, lng: -99.14), 'transit', 'k');
      final routed = applyLeg(TransferSection(id: 'm', mode: 'metro'), req,
          const LegRoute([[19.43, -99.14], [19.456, -99.14]], parts: 'r0-1'));
      expect(routed.pathParts, 'r0-1');
      expect(applyLeg(routed, req, const LegRoute([[19.43, -99.14], [19.456, -99.14]])).pathParts, isNull);
    });

    test('pedazos del recorrido: a pie, a bordo y unidos a las paradas, al inicio y al fin', () {
      final pts = <List<double>>[
        [19.4302, -99.1400], // a ~22 m de la parada A: se une con un pedazo a pie
        [19.4330, -99.1400],
        [19.4530, -99.1400],
        [19.4560, -99.1400],
      ];
      final sections = <TripSection>[
        TransferSection(id: 'salida', mode: 'walking', path: encodePath([[19.4200, -99.1400], [19.4300, -99.1400]])),
        p('A', 19.4300, -99.1400),
        TransferSection(id: 'ab', mode: 'metro', path: encodePath(pts), pathParts: 'w0-1,r1-2,w2-3'),
        p('B', 19.4560, -99.1400),
        TransferSection(id: 'regreso', mode: 'taxi', path: encodePath([[19.4560, -99.1400], [19.4400, -99.1300]])),
      ];
      final pieces = routePieces(sections, start: (lat: 19.4200, lng: -99.1400), end: (lat: 19.4202, lng: -99.1400));
      expect(pieces.map((x) => x.mode), ['walking', 'walking', 'walking', 'metro', 'walking', 'taxi', 'other']);
      // La salida empieza en el inicio y el conector va de la parada A al trazo.
      expect(pieces[0].points.first, [19.42, -99.14]);
      expect(pieces[1].points.first, [19.43, -99.14]);
      expect(pieces[1].toId, 'B');
      // Subes y bajas del metro a media ruta.
      expect(pieces.map((x) => x.change), [false, false, false, true, true, false, false]);
      // El regreso acaba justo en el fin: el tramo del motor se queda corto y se une con una recta.
      expect(pieces.last.points.last[0], closeTo(19.4202, 1e-9));
      expect(pieces.last.estimated, isTrue);
    });

    test('sin traslado de salida, una recta del inicio a la primera parada si está lejos', () {
      final sections = <TripSection>[p('A', 19.43, -99.14), p('B', 19.44, -99.14)];
      final pieces = routePieces(sections, start: (lat: 19.40, lng: -99.14), end: (lat: 19.44, lng: -99.14));
      expect(pieces.map((x) => x.mode), ['other', 'other']);
      expect(pieces.first.points.first, [19.40, -99.14]);
      expect(pieces.first.toId, 'A');
      // Si el inicio es la primera parada, no hay recta.
      expect(routePieces(sections, start: (lat: 19.43, lng: -99.14)).map((x) => x.fromId), ['A']);
    });

    test('propuesta del motor: cada tramo con su medio y unida al inicio y al fin', () {
      final option = {
        'osm_route_geometry': [
          [19.4301, -99.1400],
          [19.4400, -99.1400],
          [19.4500, -99.1400],
          [19.4600, -99.1400],
        ],
        'route': [
          {'name': 'A', 'location': {'lat': 19.4400, 'lng': -99.1400}, 'transport_mode': 'walking'},
          {'name': 'B', 'location': {'lat': 19.4500, 'lng': -99.1400}, 'transport_mode': 'transit'},
        ],
        'final_leg': {'to': 'destination', 'transport_mode': 'taxi'},
      };
      final pieces = optionPieces(option, start: (lat: 19.4290, lng: -99.1400), end: (lat: 19.4610, lng: -99.1400))!;
      expect(pieces.map((x) => x.mode), ['walking', 'walking', 'metro', 'taxi', 'walking']);
      expect(pieces.first.points.first, [19.429, -99.14]);
      expect(pieces.last.points.last, [19.461, -99.14]);
      expect(optionPieces({'route': []}), isNull);
    });

    test('con ramas: cada rama lleva sus pedazos', () {
      final split = SplitSection(id: 's', branches: [
        TripBranch(id: 'r1', name: 'Uno', rejoins: false),
        TripBranch(id: 'r2', name: 'Dos', rejoins: false),
      ]);
      final sections = <TripSection>[
        p('A', 19.43, -99.14),
        split,
        PlaceSection(id: 'B', title: 'B', description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const [], lat: 19.44, lng: -99.14, branchId: 'r1'),
        PlaceSection(id: 'C', title: 'C', description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const [], lat: 19.43, lng: -99.13, branchId: 'r2'),
      ];
      final pieces = routePieces(sections);
      expect(pieces.map((x) => '${x.fromId}>${x.toId}'), ['A>B', 'A>C']);
    });
  });

  group('«Cómo llegar» en todos los traslados', () {
    // Ida y vuelta desde un punto de partida aparte: salida, tramo entre paradas y regreso.
    final sections = <TripSection>[
      TransferSection(id: 'salida', isEstimated: true),
      PlaceSection(
          id: 'A', title: 'Café de Tacuba', description: '', rating: 0, mainPhotoUrl: '', secondaryPhotoUrls: const [],
          lat: 19.436, lng: -99.137, arrivalTime: '13:00', departureTime: '14:00'),
      TransferSection(id: 'ab', isEstimated: true),
      p('B', 19.48, -99.11),
      TransferSection(id: 'regreso', isEstimated: true, notes: 'Regreso al punto de partida'),
    ];
    final ends = routeEndpointsOf(startPoint: {'name': 'ESCOM', 'lat': 19.504, 'lng': -99.146}, sections: sections);

    test('la salida va del punto de partida a la primera parada', () {
      final d = directionsEnds(sections, 0, ends)!;
      expect(d.from.name, 'ESCOM');
      expect(d.from.query, '19.504,-99.146');
      expect(d.from.point, (lat: 19.504, lng: -99.146));
      expect(d.to.name, 'Café de Tacuba');
      expect(d.to.point, (lat: 19.436, lng: -99.137));
    });

    test('entre paradas, de una a otra y con la hora de salida', () {
      final d = directionsEnds(sections, 2, ends)!;
      expect(d.from.name, 'Café de Tacuba');
      expect(d.from.leaveAt, '14:00');
      expect(d.to.name, 'B');
    });

    test('el regreso va de la última parada al punto de partida', () {
      final d = directionsEnds(sections, 4, ends)!;
      expect(d.from.name, 'B');
      expect(d.to.name, 'ESCOM');
      expect(d.to.point, (lat: 19.504, lng: -99.146));
    });

    test('sin punto de partida aparte, la salida no tiene a dónde ir', () {
      // El inicio es la primera parada: no hay tramo de salida que mostrar.
      final noStart = routeEndpointsOf(sections: sections);
      expect(directionsEnds(sections, 0, noStart), isNull);
      expect(directionsEnds(sections, 1, ends), isNull, reason: 'no es un traslado');
    });
  });

  group('«Cómo llegar» sin inicio ni fin guardados', () {
    // Viajes viejos sin startPoint/endPoint: los extremos salen de la clave con que se trazó.
    const escom = (lat: 19.504, lng: -99.146);
    const zocalo = (lat: 19.4326, lng: -99.1332);
    final a = p('A', 19.436, -99.137), b = p('B', 19.48, -99.11);
    final sections = <TripSection>[
      TransferSection(id: 'salida', isEstimated: true, pathKey: legKey(escom, (lat: 19.436, lng: -99.137), 'walk')),
      a,
      TransferSection(id: 'ab', isEstimated: true),
      b,
      TransferSection(id: 'final', isEstimated: true, pathKey: legKey((lat: 19.48, lng: -99.11), zocalo, 'walk')),
    ];

    test('la salida y el último tramo usan los puntos con que se trazaron', () {
      final ends = routeEndpointsOf(sections: sections);
      final salida = directionsEnds(sections, 0, ends)!;
      expect(salida.from.name, 'Punto de partida');
      expect(salida.from.point, escom);
      expect(salida.to.name, 'A');
      final fin = directionsEnds(sections, 4, ends)!;
      expect(fin.from.name, 'B');
      expect(fin.to.name, 'Punto final');
      expect(fin.to.point, zocalo);
    });

    test('un inicio o fin elegido a propósito manda sobre la clave', () {
      final ends = routeEndpointsOf(startPoint: {'name': 'Casa', 'lat': 19.3, 'lng': -99.2}, sections: sections);
      expect(directionsEnds(sections, 0, ends)!.from.name, 'Casa');
    });

    test('sin clave ni punto aparte, el último tramo no tiene a dónde ir', () {
      final sinClave = [...sections.take(4), TransferSection(id: 'final', isEstimated: true)];
      expect(directionsEnds(sinClave, 4, routeEndpointsOf(sections: sinClave)), isNull);
    });
  });
}
