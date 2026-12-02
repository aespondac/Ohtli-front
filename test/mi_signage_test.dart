import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/cdmx_transit.dart';
import 'package:othli_front/services/mi_signage.dart';

void main() {
  test('cada sistema de MI lleva el logotipo de su organismo', () {
    expect(miSystemLogo(kMetro), 'assets/mi/sistemas/metro.png');
    expect(miSystemLogo(kMetrobus), 'assets/mi/sistemas/metrobus.png');
    expect(miSystemLogo(kCablebus), 'assets/mi/sistemas/cablebus.png');
    // Tren Ligero y Trolebús son del Servicio de Transportes Eléctricos.
    expect(miSystemLogo(kTrenLigero), 'assets/mi/sistemas/ste.png');
    expect(miSystemLogo(kTrolebus), 'assets/mi/sistemas/ste.png');
    expect(miSystemLogo(kRtp), 'assets/mi/sistemas/rtp.png');
    expect(miSystemLogo(kConcesionado), 'assets/mi/sistemas/ruta.png');
    // Fuera de MI: sin logotipo.
    expect(miSystemLogo(kSuburbano), isNull);
    expect(miSystemLogo(kPumabus), isNull);
    expect(miSystemLogo(null), isNull);
  });

  test('identificador oficial de línea cuando el manual lo trae', () {
    expect(miLineTile(kMetro, '12'), 'assets/mi/lineas/metro_12.png');
    expect(miLineTile(kMetro, 'A'), 'assets/mi/lineas/metro_A.png');
    expect(miLineTile(kMetrobus, '7'), 'assets/mi/lineas/metrobus_7.png');
    expect(miLineTile(kTrenLigero, ''), 'assets/mi/lineas/tren_ligero_1.png');
    expect(miLineTile(kTrolebus, '10'), 'assets/mi/lineas/trolebus_10.png');
    // El manual no trae la Línea 5 del Trolebús ni las rutas de RTP: se dibujan.
    expect(miLineTile(kTrolebus, '5'), isNull);
    expect(miLineTile(kRtp, '300-B'), isNull);
  });

  test('pictograma de estación con los nombres del GTFS y los de Google', () {
    expect(miStationIcon(kMetro, '1', 'Chapultepec'), 'assets/mi/estaciones/metro_1_chapultepec.png');
    // Google: «Zócalo/Tenochtitlan», «Garibaldi / Lagunilla», «Taxqueña».
    expect(miStationIcon(kMetro, '2', 'Zócalo/Tenochtitlan'), 'assets/mi/estaciones/metro_2_zocalo.png');
    expect(miStationIcon(kMetro, '8', 'Garibaldi / Lagunilla'), 'assets/mi/estaciones/metro_8_garibaldi-lagunilla.png');
    expect(miStationIcon(kMetro, '2', 'Taxqueña'), 'assets/mi/estaciones/metro_2_tasquena.png');
    expect(miStationIcon(kMetro, '3', 'Viveros / Derechos Humanos'), 'assets/mi/estaciones/metro_3_viveros-derechos-humanos.png');
    // En la Línea B, Lagunilla es su propia estación (no la de Garibaldi).
    expect(miStationIcon(kMetro, 'B', 'Lagunilla'), 'assets/mi/estaciones/metro_B_lagunilla.png');
    // El pictograma es el de la línea: en la 3, Balderas lleva el rosa de la 1.
    expect(miStationIcon(kMetro, '3', 'Balderas'), 'assets/mi/estaciones/metro_3_balderas.png');
    expect(miStationIcon(kTrenLigero, '', 'Estadio Azteca'), 'assets/mi/estaciones/tren_ligero_1_estadio-azteca.png');
    expect(miStationIcon(kCablebus, '1', 'Ticomán'), 'assets/mi/estaciones/cablebus_1_santa-maria-ticoman.png');
    expect(miStationIcon(kTrolebus, '12', 'Céfiro'), 'assets/mi/estaciones/trolebus_12_cefiro.png');
    // Sin pictograma: estación de otra línea, Metrobús, nombre vacío.
    expect(miStationIcon(kMetro, '1', 'Hidalgo'), isNull);
    expect(miStationIcon(kMetrobus, '1', 'Insurgentes'), isNull);
    expect(miStationIcon(kMetro, '1', null), isNull);
  });

  test('normaliza los nombres como el índice', () {
    expect(miStationKey('Etiopía / Plaza de la Transparencia'), 'etiopia plaza de la transparencia');
    expect(miStationKey('Blvd. Puerto Aéreo'), 'boulevard puerto aereo');
    expect(miStationKey('UAM-I'), 'uam i');
    expect(miStationKey('Metro Pantitlán'), 'pantitlan');
  });
}
