import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/services/place_feedback_service.dart';
import 'package:othli_front/services/trip_intent_service.dart';
import 'package:othli_front/widgets/catalog_place_search.dart';
import 'package:othli_front/widgets/ohtli_ui.dart';
import 'package:othli_front/widgets/place_report_page.dart';

/// «Está repetido»: reportar que un lugar es el mismo que otro del catálogo.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  const este = PlaceHit('osm_1', 'Café Avellaneda', category: 'cafe', alcaldia: 'Coyoacán');
  const otro = PlaceHit('dnue_9', 'Avellaneda Café', category: 'cafe', alcaldia: 'Coyoacán');
  const sinDatos = PlaceHit('osm_7', 'Avellaneda');

  test('un reporte pendiente con «Está repetido» se manda a «Posibles duplicados» una sola vez', () {
    PlaceFeedback rep(String status, {String? outcome, String field = 'duplicate'}) => PlaceFeedback(
        id: 'f1', type: kFeedbackReport, poiId: 'osm_1', poiName: 'Café Avellaneda', by: 'u1', byName: 'Ana', status: status,
        issues: [PlaceIssue(field: field, kind: kIssueWrong)], duplicateOutcome: outcome);
    expect(rep(kFeedbackPending).duplicateToRoute, isTrue);
    expect(rep(kFeedbackPending, outcome: 'omitido:cupo').duplicateToRoute, isFalse); // ya se intentó
    expect(rep(kFeedbackPending, field: 'phone').duplicateToRoute, isFalse);
    expect(rep(kFeedbackInDuplicates, outcome: 'creado').duplicateToRoute, isFalse);
    expect(rep(kFeedbackInDuplicates, outcome: 'creado').pending, isFalse); // ya no sale en «Reportes»
  });

  final busquedas = <String>[];
  Future<List<PlaceHit>> buscar(String q, {Map<String, double>? near}) async {
    busquedas.add(q);
    return q.contains('nada') ? const [] : const [este, otro, sinDatos];
  }

  Future<void> grande(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('el buscador ofrece lugares del catálogo, sin el que se reporta', (tester) async {
    await grande(tester);
    PlaceHit? elegido;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogPlaceSearch(excludePoiId: 'osm_1', search: buscar, onSelected: (p) => elegido = p),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Avellaneda');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byKey(const ValueKey('catalog_place_osm_1')), findsNothing);
    expect(find.text('Avellaneda Café'), findsOneWidget);
    expect(find.text('Cafetería · Coyoacán'), findsOneWidget);
    await tester.tap(find.text('Avellaneda Café'));
    await tester.pump();
    expect(elegido?.poiId, 'dnue_9');
    // Sin resultados lo dice
    await tester.enterText(find.byType(TextField), 'nada parecido');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('No encontramos ese lugar en el catálogo de Ohtli.'), findsOneWidget);
  });

  testWidgets('el paso «Está repetido» pide al menos otro lugar y deja elegir varios', (tester) async {
    await grande(tester);
    final poi = Poi.fromMap({
      'poi_id': 'osm_1',
      'name': 'Café Avellaneda',
      'category': 'cafe',
      'location': {'lat': 19.35, 'lng': -99.16},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PlaceReportPage(poi: poi, startCase: 'duplicate', catalogSearch: buscar),
      ),
    );
    await tester.pump();
    expect(find.text('Está repetido'), findsWidgets);
    expect(find.text('¿Con qué otros lugares del catálogo es el mismo?'), findsOneWidget);
    expect(find.text('Puedes elegir hasta 5.'), findsOneWidget);
    OhtliPrimaryButton enviar() => tester.widget<OhtliPrimaryButton>(find.widgetWithText(OhtliPrimaryButton, 'Enviar'));
    expect(enviar().onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('catalog_place_search_field')), 'Avellaneda');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('Avellaneda Café'));
    await tester.pump();
    expect(find.text('Es el mismo lugar que Avellaneda Café'), findsOneWidget);
    expect(enviar().onPressed, isNotNull);

    // El buscador se vacía y ya no ofrece el que se eligió: se agrega otro
    expect(find.byKey(const ValueKey('duplicate_picked_dnue_9')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('catalog_place_search_field')), 'Avellaneda');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byKey(const ValueKey('catalog_place_dnue_9')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('catalog_place_osm_7')));
    await tester.pump();
    expect(find.text('Es el mismo lugar que Avellaneda Café, Avellaneda'), findsOneWidget);

    // Se puede quitar uno
    await tester.tap(find.byKey(const ValueKey('duplicate_remove_dnue_9')));
    await tester.pump();
    expect(find.text('Es el mismo lugar que Avellaneda'), findsOneWidget);
    expect(find.byKey(const ValueKey('duplicate_picked_dnue_9')), findsNothing);
  });

  test('el reporte guarda el otro lugar y el administrador lo lee', () {
    final issue = PlaceIssue.fromMap({
      'field': 'duplicate',
      'kind': 'wrong',
      'value': 'Avellaneda Café',
      'extra': {
        'duplicateOf': {'poi_id': 'dnue_9', 'name': 'Avellaneda Café', 'category': 'cafe', 'alcaldia': 'Coyoacán'},
      },
    });
    expect(duplicateOfText(issue), '«Avellaneda Café» (Coyoacán)');
    expect(duplicateOfText(const PlaceIssue(field: 'duplicate', kind: 'wrong', value: 'Avellaneda')), '«Avellaneda»');
    // Ahora es una lista (hasta 5); se omite lo que no trae ni id ni nombre
    final varios = PlaceIssue.fromMap({
      'field': 'duplicate',
      'kind': 'wrong',
      'value': 'Avellaneda Café, Avellaneda',
      'extra': {
        'duplicateOf': [
          {'poi_id': 'dnue_9', 'name': 'Avellaneda Café', 'category': 'cafe', 'alcaldia': 'Coyoacán'},
          {'poi_id': 'osm_7', 'name': 'Avellaneda', 'alcaldia': ''},
          {'category': 'cafe'},
        ],
      },
    });
    expect(duplicatesOf(varios).length, 2);
    expect(duplicatesOf(varios).last, {'poi_id': 'osm_7', 'name': 'Avellaneda'});
    expect(duplicateOfText(varios), '«Avellaneda Café» (Coyoacán), «Avellaneda»');
    // Al aprobar, el motor dice si el grupo pasó a «Posibles duplicados»
    expect(duplicateOutcomeText('creado'), ' El grupo pasó a «Posibles duplicados».');
    expect(duplicateOutcomeText('sumado'), ' Se sumó a un grupo que ya estaba en «Posibles duplicados».');
    expect(duplicateOutcomeText('omitido:distintos'),
        ' No pasó a «Posibles duplicados»: ya se habían marcado como lugares distintos.');
    expect(duplicateOutcomeText('omitido:cupo'), ' No pasó a «Posibles duplicados» (cupo).');
    expect(duplicateOutcomeText(null), '');
    // No se aplica a /pois al aprobar: se fusiona en «Posibles duplicados»
    expect(placeFieldOf('duplicate').label, 'Está repetido');
    expect(placeFieldOf('duplicate').applies, isNull);
  });
}
