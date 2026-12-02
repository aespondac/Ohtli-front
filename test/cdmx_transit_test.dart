import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/cdmx_transit.dart';
import 'package:othli_front/services/route_directions.dart';

RouteStep transit({String? agency, String? vehicle, String? type, String? short, String? long, String? color, String? from, String? to}) =>
    RouteStep(
      mode: 'TRANSIT',
      instruction: '',
      agencyName: agency,
      vehicleName: vehicle,
      vehicleType: type,
      lineName: short,
      lineLongName: long,
      lineColor: color,
      departureStop: from,
      arrivalStop: to,
    );

void main() {
  test('reconoce el sistema por el operador o por el vehículo', () {
    expect(cdmxSystemOf(agency: 'Sistema de Transporte Colectivo Metro'), kMetro);
    expect(cdmxSystemOf(agency: 'Metrobús'), kMetrobus);
    expect(cdmxSystemOf(agency: 'Servicio de Tren Ligero'), kTrenLigero);
    expect(cdmxSystemOf(agency: 'Cablebus'), kCablebus);
    expect(cdmxSystemOf(agency: 'Red de Transporte de Pasajeros'), kRtp);
    expect(cdmxSystemOf(vehicleName: 'Metrobús'), kMetrobus);
    expect(cdmxSystemOf(vehicleName: 'Metro'), kMetro);
    expect(cdmxSystemOf(vehicleType: 'SUBWAY'), kMetro);
    expect(cdmxSystemOf(vehicleType: 'BUS'), isNull);
  });

  test('número de línea limpio', () {
    expect(normalizeLineName('L12', 'Tláhuac-Mixcoac'), '12');
    expect(normalizeLineName(null, 'Línea 2'), '2');
    expect(normalizeLineName('a', null), 'A');
    expect(normalizeLineName('300-B', null), '300-B');
    expect(normalizeLineName(null, 'Indios Verdes - El Caminero'), '');
  });

  test('usa el color oficial de la línea aunque Google mande otro', () {
    final l2 = cdmxLineStyle(transit(agency: 'Sistema de Transporte Colectivo Metro', short: '2', color: '#123456'));
    expect(l2.color, 0xFF0071C1);
    expect(l2.official, isTrue);
    expect(l2.longLabel, 'Metro Línea 2');
    expect(l2.badgeText, '2');
    final mb4 = cdmxLineStyle(transit(vehicle: 'Metrobús', short: '4'));
    expect(mb4.color, 0xFFFF9A03);
    expect(mb4.longLabel, 'Metrobús Línea 4');
    // En la insignia, el Metro va solo con su número; los demás con su sigla.
    expect(l2.prefix, '');
    expect(mb4.prefix, 'MB');
    expect(cdmxLineStyle(transit(agency: 'Cablebus', short: '2')).prefix, 'CB');
  });

  test('la Línea 5 (amarilla) lleva texto oscuro para que se lea', () {
    final l5 = cdmxLineStyle(transit(agency: 'Metro', short: '5'));
    expect(l5.color, 0xFFF9D616);
    expect(l5.textColor, isNot(0xFFFFFFFF));
    expect(cdmxLineStyle(transit(agency: 'Metro', short: '2')).textColor, 0xFFFFFFFF);
  });

  test('sin tabla, el color de Google; sin nada, el del sistema', () {
    final rtp = cdmxLineStyle(transit(agency: 'RTP', short: '300-B', color: '#76B729'));
    expect(rtp.color, 0xFF76B729);
    expect(rtp.official, isFalse);
    expect(rtp.longLabel, 'RTP 300-B');
    final tl = cdmxLineStyle(transit(agency: 'Servicio de Tren Ligero', short: 'TL'));
    expect(tl.badgeText, 'TL');
    expect(tl.longLabel, 'Tren Ligero');
    expect(tl.color, 0xFF1F5AF0);
  });

  test('marca los transbordos, aunque haya que caminar entre líneas', () {
    final steps = [
      const RouteStep(mode: 'WALKING', instruction: 'Camina'),
      transit(agency: 'Metro', short: '2', from: 'Allende', to: 'Hidalgo'),
      const RouteStep(mode: 'WALKING', instruction: 'Camina hasta Hidalgo'),
      transit(agency: 'Metro', short: '3', from: 'Hidalgo', to: 'Deportivo 18 de Marzo'),
      const RouteStep(mode: 'WALKING', instruction: 'Camina al destino'),
    ];
    final t = transferAfter(steps);
    expect(t.keys, [1]);
    expect(t[1]!.lineName, '3');
  });
}
