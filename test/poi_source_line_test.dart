import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/widgets/poi_source_line.dart';

/// La cita de la descripción (ficha del lugar y parada): fuente, licencia y enlace solo cuando vienen.
/// Los textos de Wikipedia son CC BY-SA 4.0 y piden atribución con enlace y licencia.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  PoiSourcedText about(Map<String, dynamic> m) => PoiSourcedText.fromMap({'cultural_description': 'Texto del lugar.', ...m})!;

  Future<List<String>> pump(WidgetTester tester, PoiSourcedText a, {bool showEditorial = true}) async {
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PoiSourceLine(about: a, showEditorial: showEditorial, onOpen: opened.add)),
    ));
    return opened;
  }

  testWidgets('Wikipedia con enlace y licencia: los cita y abre la fuente', (tester) async {
    const url = 'https://es.wikipedia.org/wiki/Museo_Nacional_de_Antropolog%C3%ADa';
    final opened = await pump(
        tester, about({'description_source': 'wikipedia_es', 'description_source_url': url, 'description_license': 'CC BY-SA 4.0'}));
    expect(find.text('Fuente: Wikipedia · CC BY-SA 4.0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('poi_source_link')));
    expect(opened, [url]);
  });

  testWidgets('como llega hoy (sin enlace ni licencia): solo la fuente, sin enlace', (tester) async {
    await pump(tester, about({'description_source': 'wikipedia_es', 'description_source_url': '', 'description_license': ''}));
    expect(find.text('Fuente: Wikipedia'), findsOneWidget);
    expect(find.byKey(const ValueKey('poi_source_link')), findsNothing);
  });

  testWidgets('fuente desconocida sin enlace: no se cita nada (no se inventa)', (tester) async {
    final a = about({'description_source': 'fuente_nueva'});
    expect(a.attribution, isEmpty);
    expect(a.forTrip, 'Texto del lugar.');
    await pump(tester, a);
    expect(find.byKey(const ValueKey('poi_source_line')), findsNothing);
  });

  testWidgets('fuente desconocida con enlace: se cita el sitio', (tester) async {
    await pump(tester, about({'description_source': 'fuente_nueva', 'description_source_url': 'https://www.ejemplo.org/lugar'}));
    expect(find.text('Fuente: ejemplo.org'), findsOneWidget);
    expect(find.byKey(const ValueKey('poi_source_link')), findsOneWidget);
  });

  testWidgets('un enlace que no es web no se muestra ni se abre', (tester) async {
    final a = about({'description_source': 'osm', 'description_source_url': 'javascript:alert(1)', 'description_license': 'ODbL 1.0'});
    expect(a.safeUrl, isEmpty);
    expect(a.forTrip, isNot(contains('javascript')));
    await pump(tester, a);
    expect(find.text('Fuente: colaboradores de OpenStreetMap · ODbL 1.0'), findsOneWidget);
    expect(find.byKey(const ValueKey('poi_source_link')), findsNothing);
  });

  testWidgets('resumen editorial: la ficha lo dice; la parada no', (tester) async {
    final a = PoiSourcedText.fromMap({'editorial_summary': 'Cantina de 1920.'})!;
    await pump(tester, a);
    expect(find.text('Resumen editorial'), findsOneWidget);
    await pump(tester, a, showEditorial: false);
    expect(find.byKey(const ValueKey('poi_source_line')), findsNothing);
  });
}
