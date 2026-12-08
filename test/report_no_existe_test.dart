import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/screens/admin/place_feedback_page.dart';
import 'package:othli_front/services/place_feedback_service.dart';
import 'package:othli_front/widgets/ohtli_ui.dart';
import 'package:othli_front/widgets/place_report_page.dart';

/// «No existe o no es un lugar»: quien reporta lo puede decir y el administrador elimina el lugar del
/// catálogo desde el reporte (y lo puede devolver). Motor: api/admin_places.remove_reported_place.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  PlaceFeedback rep({String status = kFeedbackPending, String closed = kClosedNotExists, Map<String, dynamic>? removed, String value = 'No es un lugar físico'}) =>
      PlaceFeedback(
        id: 'f1',
        type: kFeedbackReport,
        poiId: 'osm_1429692626',
        poiName: 'Centro Pokémon',
        by: 'u1',
        byName: 'Ana',
        status: status,
        issues: [
          PlaceIssue(field: 'closed', kind: kIssueWrong, value: value, options: const ['No existe o no es un lugar'], extra: {'status': closed}),
        ],
        removed: removed,
      );

  test('lo que se reportó en «Cerró, se mudó o no existe»', () {
    PlaceIssue i(String? status) => PlaceIssue(field: 'closed', kind: kIssueWrong, extra: {'status': ?status});
    expect(closedStatusText(i(kClosedNotExists)), 'no existe o no es un lugar');
    expect(closedStatusText(i('definitivo')), 'cerró definitivamente');
    expect(closedStatusText(i('temporal')), 'cerró temporalmente');
    expect(closedStatusText(i('mudanza')), 'se mudó');
    expect(closedStatusText(i('reabrio')), 'volvió a abrir');
    expect(closedStatusText(i(null)), 'cerró definitivamente'); // reportes viejos
    expect(rep().saysNotExists, isTrue);
    expect(rep(closed: 'definitivo').saysNotExists, isFalse);
    expect(rep().placeRemoved, isFalse);
    expect(rep(removed: {'poi_id': 'osm_1429692626'}).placeRemoved, isTrue);
    expect(rep(removed: {'restaurado': {'uid': 'admin'}}).placeRemoved, isFalse);
  });

  Future<void> card(WidgetTester tester, PlaceFeedback f, {VoidCallback? onRemove, VoidCallback? onRestore}) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlaceFeedbackCard(
          feedback: f,
          busyLabel: null,
          onApprove: () {},
          onReject: () {},
          onRemovePlace: onRemove,
          onRestorePlace: onRestore,
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('un reporte pendiente se puede eliminar del catálogo', (tester) async {
    var removed = 0;
    await card(tester, rep(), onRemove: () => removed++);
    expect(find.textContaining('no existe o no es un lugar'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('remove_place')));
    expect(removed, 1);
  });

  testWidgets('también cuando lo reportaron como «Cerró definitivamente» («no es un lugar físico»)', (tester) async {
    var removed = 0;
    await card(tester, rep(closed: 'definitivo'), onRemove: () => removed++);
    expect(find.textContaining('cerró definitivamente'), findsOneWidget);
    expect(find.textContaining('No es un lugar físico'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('remove_place')));
    expect(removed, 1);
  });

  testWidgets('el eliminado dice por qué y se puede devolver', (tester) async {
    var restored = 0;
    await card(
      tester,
      rep(status: kFeedbackApproved, removed: {'poi_id': 'osm_1429692626', 'nota': 'Es una tienda dentro de una plaza'}),
      onRemove: () {},
      onRestore: () => restored++,
    );
    expect(find.byKey(const ValueKey('remove_place')), findsNothing); // ya se revisó
    expect(find.textContaining('Se eliminó del catálogo: «Es una tienda dentro de una plaza»'), findsOneWidget);
    await tester.tap(find.text('Devolver al catálogo'));
    expect(restored, 1);
  });

  testWidgets('el devuelto ya no ofrece devolverlo', (tester) async {
    await card(tester, rep(status: kFeedbackApproved, removed: {'restaurado': {'uid': 'admin'}}), onRestore: () {});
    expect(find.textContaining('después se devolvió'), findsOneWidget);
    expect(find.text('Devolver al catálogo'), findsNothing);
  });

  test('«No existe» se envía como el reporte que el administrador sabe eliminar', () {
    final issue = notExistsIssue('  Es una tienda en línea ');
    expect(issue.toMap()['field'], 'closed');
    expect(issue.extra['status'], kClosedNotExists);
    expect(issue.value, 'Es una tienda en línea');
    final f = PlaceFeedback(id: 'f2', type: kFeedbackReport, poiId: 'x', poiName: 'X', by: 'u', byName: 'U', status: kFeedbackPending, issues: [issue]);
    expect(f.saysNotExists, isTrue);
    expect(closedStatusText(issue), 'no existe o no es un lugar');
  });

  testWidgets('quien reporta tiene «No existe o no es un lugar» en la lista, y va solo', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final poi = Poi.fromMap({
      'poi_id': 'osm_1429692626',
      'name': 'Centro Pokémon',
      'category': 'shop',
      'location': {'lat': 19.43, 'lng': -99.13},
    });
    await tester.pumpWidget(MaterialApp(home: PlaceReportPage(poi: poi)));
    await tester.pump();
    expect(find.text('No existe o no es un lugar'), findsOneWidget);
    expect(find.text('Una tienda en línea, una oficina sin atención o un error del mapa'), findsOneWidget);
    expect(find.text('Cerró o se mudó'), findsOneWidget);

    // Marcarlo quita lo demás; marcar otro lo quita a él
    await tester.tap(find.text('El nombre'));
    await tester.tap(find.text('La dirección'));
    await tester.pump();
    expect(find.text('Continuar (2)'), findsOneWidget);
    await tester.tap(find.text('No existe o no es un lugar'));
    await tester.pump();
    expect(find.text('Continuar (1)'), findsOneWidget);
    bool checked(String label) => tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, label)).value == true;
    expect(checked('No existe o no es un lugar'), isTrue);
    expect(checked('El nombre'), isFalse);
    await tester.tap(find.text('El nombre'));
    await tester.pump();
    expect(checked('No existe o no es un lugar'), isFalse);
    expect(checked('El nombre'), isTrue);

    // Solo, sin nada obligatorio: se puede enviar y dice qué va a pasar
    await tester.tap(find.text('No existe o no es un lugar'));
    await tester.pump();
    await tester.tap(find.text('Continuar (1)'));
    await tester.pumpAndSettle();
    expect(find.text('¿Qué es en realidad? (opcional)'), findsOneWidget);
    expect(find.textContaining('lo sacamos del catálogo'), findsOneWidget);
    expect(find.text('No existe o no es un lugar'), findsWidgets); // encabezado y vista previa
    final enviar = tester.widget<OhtliPrimaryButton>(find.widgetWithText(OhtliPrimaryButton, 'Enviar'));
    expect(enviar.onPressed, isNotNull);
  });

  testWidgets('«Cerró o se mudó» ya no trae «no existe» entre sus opciones', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final poi = Poi.fromMap({'poi_id': 'osm_1', 'name': 'Café', 'category': 'cafe', 'location': {'lat': 19.43, 'lng': -99.13}});
    await tester.pumpWidget(MaterialApp(home: PlaceReportPage(poi: poi, startCase: 'closed')));
    await tester.pump();
    expect(find.text('Cerró definitivamente'), findsOneWidget);
    expect(find.text('No existe o no es un lugar'), findsNothing);
  });
}
