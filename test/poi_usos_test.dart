import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/poi_model.dart';

/// Recintos con varios usos (Lago Algo: centro cultural y restaurante) y lugares dentro de otro
/// (el restaurante del MUAC dentro del MUAC). Sin dato: usos vacío y dentro_de ''.
void main() {
  Poi poi(Map<String, dynamic> extra) => Poi.fromMap({
        'poi_id': 'osm_1',
        'name': 'Lago Algo',
        'category': 'arts_centre',
        'location': {'lat': 19.42, 'lng': -99.19},
        ...extra,
      });

  test('la ficha muestra la categoría y los otros usos', () {
    final p = poi({
      'usos': ['restaurant', 'ARTS_CENTRE', 'restaurant', ''],
    });
    expect(p.usos, ['restaurant']);
    expect(p.categoryWithUsesDisplay, 'Centro de las Artes · Restaurante');
  });

  test('sin usos queda solo la categoría; un uso sin etiqueta no sale crudo', () {
    expect(poi({}).usos, isEmpty);
    expect(poi({}).categoryWithUsesDisplay, 'Centro de las Artes');
    expect(Poi.categoryWithUses('gallery', ['vinyl_shop', 'cafe']), 'Galería de Arte · Cafetería');
    expect(Poi.categoryWithUses('museum', ['museum_shop']), 'Museo · Tienda del Museo');
  });

  test('dentro_de se lee; sin dato es vacío', () {
    expect(poi({'dentro_de': ' sic_museo_muac '}).dentroDe, 'sic_museo_muac');
    expect(poi({}).dentroDe, '');
    expect(poi({'dentro_de': null}).dentroDe, '');
  });
}
