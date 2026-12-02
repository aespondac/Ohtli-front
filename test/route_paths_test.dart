import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/route_paths.dart';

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
  });
}
