import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/manual_plan.dart';
import 'package:othli_front/widgets/poi_card.dart';

/// La ficha y las tarjetas no muestran horario ni precio que no salgan de una fuente (6-dic-2026).
/// Lugares como los entrega `/v1/pois` (medido en prod el 6-dic: 11,994 de 13,855 sin horario;
/// 2,905 con nivel 0 «estimado_categoria» que main mostraba como «Entrada libre / Gratis»).
Map<String, dynamic> _place({
  String name = 'Lugar',
  String category = 'restaurant',
  String source = 'estimado_categoria',
  int level = 2,
  double? mxn,
  bool? isEstimate,
  String hours = '',
}) =>
    {
      'poi_id': 'p_$name',
      'name': name,
      'category': category,
      // Fuera de las cajas de colonias: la tarjeta muestra el horario en el subtítulo
      'location': {'lat': 19.30, 'lng': -99.10},
      'price_level': level,
      'price_source': source,
      if (mxn != null) 'price_mxn_avg': mxn,
      if (isEstimate != null) 'price_is_estimate': isEstimate,
      'opening_hours': hours,
    };

Widget _host(Widget child) => MaterialApp(home: Material(child: Center(child: child)));

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  group('Horario', () {
    test('sin horario registrado no hay horario típico de la categoría', () {
      for (final cat in ['cafe', 'restaurant', 'museum', 'park', 'bar', 'cinema', 'library', 'marketplace', 'bakery']) {
        final poi = Poi.fromMap(_place(category: cat));
        expect(poi.hasOpeningHours, isFalse, reason: cat);
        expect(poi.openingHoursDisplay, isEmpty, reason: cat);
      }
    });

    test('un teléfono capturado como horario tampoco es horario', () {
      final poi = Poi.fromMap(_place(category: 'cafe', hours: '55 5512 3456'));
      expect(poi.hasOpeningHours, isFalse);
      expect(poi.openingHoursDisplay, isEmpty);
    });

    test('con horario registrado se muestra tal cual', () {
      final poi = Poi.fromMap(_place(category: 'bar', hours: 'Tu-Sa 18:00-02:00'));
      expect(poi.openingHoursDisplay, 'Mar–Sáb 18:00–2:00');
    });

    for (final variant in PoiCardVariant.values) {
      testWidgets('${variant.name}: la tarjeta dice que no hay horario registrado', (tester) async {
        final poi = Poi.fromMap(_place(name: 'Café sin horario', category: 'cafe'));
        await tester.pumpWidget(_host(PoiCard(poi: poi, variant: variant, width: 360, height: variant == PoiCardVariant.compact ? 96 : 480)));
        expect(find.textContaining('07:30'), findsNothing);
        expect(find.textContaining('Lun - Dom'), findsNothing);
        expect(find.textContaining('por confirmar'), findsNothing);
      });
    }
  });

  group('Precio', () {
    test('nivel 0 estimado por el nombre o la categoría no es «Gratis»', () {
      // Del catálogo en prod (6-dic): el Recolector les dio nivel 0 por «parque», «fuente » o «jardín» en el nombre
      for (final (name, cat) in [
        ('Wingstop Parques Polanco', 'restaurant'),
        ('Reposteria la Fuente de Jacob', 'bakery'),
        ('Jardin Paraiso', 'nightclub'),
        ('Parque de los Venados', 'park'),
      ]) {
        final poi = Poi.fromMap(_place(name: name, category: cat, level: 0, mxn: 0));
        expect(poi.hasKnownPrice, isFalse, reason: name);
        expect(poi.priceLabel, isNull, reason: name);
        expect(poi.priceShort, isEmpty, reason: name);
        expect(poi.knownPriceMxn, isNull, reason: name);
      }
    });

    test('«gratis por categoría» no es un dato aunque llegue sin marca de estimado', () {
      // Así está en prod: 31 «attraction» y una iglesia, entre ellos la Casa Gilardi, que cobra la entrada
      final gilardi = Poi.fromMap(_place(
          name: 'Casa Gilardi, Luis Barragán 1976', category: 'attraction', source: 'gratuito_categoria', level: 0, mxn: 0, isEstimate: false));
      expect(gilardi.hasKnownPrice, isFalse);
      expect(gilardi.priceLabel, isNull);
      expect(gilardi.priceShort, isEmpty);
      expect(gilardi.priceSourceName, isEmpty);
      expect(gilardi.knownPriceMxn, isNull);
    });

    test('el nivel ya no se baja a gratis por palabras del nombre', () {
      // inferPriceLevel ponía nivel 0 a todo lo que dijera «jardín», «plaza », «biblioteca»…
      final poi = Poi.fromMap(_place(name: 'Jardín Cervecero', category: 'bar', level: 1));
      expect(poi.priceLevel, 1);
      expect(poi.priceLabel, isNull);
    });

    test('monto que pasa al viaje: solo el que es dato', () {
      expect(Poi.fromMap(_place(source: 'google_rango', level: 3, mxn: 400, isEstimate: false)).knownPriceMxn, 400);
      expect(Poi.fromMap(_place(source: 'osm_charge', mxn: 150, isEstimate: false)).knownPriceMxn, 150);
      expect(Poi.fromMap(_place(source: 'osm_fee', level: 0, mxn: 0, isEstimate: false)).knownPriceMxn, 0);
      // Un nivel de Foursquare es dato, pero el monto sería el típico del nivel
      expect(Poi.fromMap(_place(source: 'foursquare_nivel', level: 1, mxn: 85, isEstimate: true)).knownPriceMxn, isNull);
      expect(Poi.fromMap(_place(source: 'estimado_llm', mxn: 220)).knownPriceMxn, isNull);
      expect(Poi.fromMap(_place(source: 'estimado_categoria', mxn: 220, isEstimate: false)).knownPriceMxn, isNull);
    });

    for (final variant in PoiCardVariant.values) {
      testWidgets('${variant.name}: la tarjeta no dice «Gratis» con precio estimado', (tester) async {
        final poi = Poi.fromMap(_place(name: 'Wingstop Parques Polanco', level: 0, mxn: 0));
        await tester.pumpWidget(_host(PoiCard(poi: poi, variant: variant, width: 360, height: variant == PoiCardVariant.compact ? 96 : 480)));
        expect(find.textContaining('Gratis'), findsNothing);
        expect(find.textContaining('Entrada libre'), findsNothing);
      });
    }
  });

  group('Al agregar el lugar a un viaje', () {
    int n = 0;
    String id(String tag) => 's${n++}_$tag';
    PlaceSection startAt(Poi poi) => manualPlanSections(
          routeShape: 'inicio',
          originName: poi.name,
          origin: const {'lat': 19.30, 'lng': -99.10},
          originPoi: poi,
          newId: id,
        ).whereType<PlaceSection>().first;

    test('el precio estimado no pasa como costo', () {
      expect(startAt(Poi.fromMap(_place(name: 'Fonda', level: 2, mxn: 220))).cost, 0);
      // Antes: sin monto, nivel × $60
      expect(startAt(Poi.fromMap(_place(name: 'Café', category: 'cafe', level: 3))).cost, 0);
    });

    test('el precio con dato sí', () {
      expect(startAt(Poi.fromMap(_place(name: 'Museo', category: 'museum', source: 'osm_charge', mxn: 90, isEstimate: false))).cost, 90);
    });
  });

  // Sin foto propia no se pone la de otro lugar (decisión del usuario, 6-dic-2026). En prod:
  // 155 de 13,855 lugares con foto propia; los otros 13,700 salían con tacos, el Soumaya, etc.
  group('Foto', () {
    const own = 'https://firebasestorage.googleapis.com/v0/b/x/o/donada.jpg?alt=media';
    final networkImage = find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage);

    for (final variant in PoiCardVariant.values) {
      testWidgets('${variant.name}: sin foto propia, color e ícono de la categoría', (tester) async {
        final poi = Poi.fromMap(_place(name: 'Taquería sin foto'));
        expect(poi.hasOwnPhoto, isFalse);
        await tester.pumpWidget(_host(PoiCard(poi: poi, variant: variant, width: 360, height: variant == PoiCardVariant.compact ? 96 : 480)));
        expect(networkImage, findsNothing);
        expect(find.text('Foto de referencia'), findsNothing);
        expect(find.byIcon(poi.categoryIcon), findsWidgets);
      });

      testWidgets('${variant.name}: con foto propia (del catálogo o donada), esa', (tester) async {
        final poi = Poi.fromMap({..._place(name: 'Taquería con foto'), 'photo_url': own, 'photo_source': 'community'});
        expect(poi.hasOwnPhoto, isTrue);
        await tester.pumpWidget(_host(PoiCard(poi: poi, variant: variant, width: 360, height: variant == PoiCardVariant.compact ? 96 : 480)));
        final img = tester.widget<Image>(networkImage);
        expect((img.image as NetworkImage).url, own);
      });
    }

    test('al agregarlo a un viaje solo pasa su foto propia', () {
      PlaceSection startAt(Map<String, dynamic> m) => manualPlanSections(
            routeShape: 'inicio',
            originName: m['name'] as String,
            origin: const {'lat': 19.30, 'lng': -99.10},
            originPoi: Poi.fromMap(m),
            newId: (tag) => 'f_$tag',
          ).whereType<PlaceSection>().first;
      expect(startAt(_place(name: 'Sin foto')).mainPhotoUrl, '');
      expect(startAt({..._place(name: 'Con foto'), 'photo_url': own}).mainPhotoUrl, own);
    });
  });
}
