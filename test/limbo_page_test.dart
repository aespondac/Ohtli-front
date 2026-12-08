import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/limbo_page.dart';

/// «Lugares fuera del catálogo»: los que sacaron el administrador o el Recolector, y devolverlos
/// (motor: agents/recolector/limbo.py).
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  final places = <Map<String, dynamic>>[
    {
      'poi_id': 'osm_6',
      'name': 'Centro Pokémon',
      'category': 'shop',
      'alcaldia': 'Cuauhtémoc',
      'motivo': 'no_existe',
      'motivo_texto': 'No existe o no es un lugar (reporte)',
      'quien': 'admin',
      'excluded_at': '2026-12-08T09:00:00+00:00',
      'evidencia': {'place_feedback': 'f1', 'nota': 'No es un lugar físico', 'respaldo': 'gs://x'},
    },
    {
      'poi_id': 'cdmx_4',
      'name': 'Mercado Veintiuno de Abril',
      'category': 'market',
      'alcaldia': 'Tlalpan',
      'motivo': 'duplicado',
      'motivo_texto': 'Duplicado de otro lugar',
      'quien': 'admin',
      'excluded_at': '2026-12-07T13:18:00+00:00',
      'duplicate_of': {'poi_id': 'osm_5', 'name': 'Mercado 21 de Abril'},
    },
    {
      'poi_id': 'denue_3',
      'name': 'Cafeteria Lima Limon Cecyt 1',
      'category': 'cafe',
      'motivo': 'acceso_restringido',
      'motivo_texto': 'Acceso restringido',
      'detalle': 'cafetería o comedor dentro de una escuela',
      'quien': 'recolector',
      'excluded_at': '2026-12-05 04:13:38.379643+00:00',
      'evidencia': 'Nombre (CECyT)',
    },
    {
      'poi_id': 'osm_1',
      'name': 'Potzolcalli',
      'category': 'restaurant',
      'alcaldia': 'Coyoacán',
      'motivo': 'cadena',
      'motivo_texto': 'Cadena (curación del 13-nov)',
      'quien': 'recolector',
      'version': '2026-11-13',
    },
  ];

  test('busca y filtra por quién y por motivo', () {
    expect(places.where((p) => limboMatches(p, q: 'pokemon')).length, 1); // sin acentos
    expect(places.where((p) => limboMatches(p, q: 'escuela')).length, 1); // en el detalle
    expect(places.where((p) => limboMatches(p, q: '21 abril')).length, 1); // el que se quedó
    expect(places.where((p) => limboMatches(p, q: 'coyoacan')).length, 1);
    expect(places.where((p) => limboMatches(p, who: 'admin')).length, 2);
    expect(places.where((p) => limboMatches(p, who: 'recolector', reason: 'cadena')).length, 1);
    expect(places.where((p) => limboMatches(p, q: 'mercado', who: 'recolector')).length, 0);
  });

  test('evidencia y fecha en una línea', () {
    expect(limboEvidenceText({'place_feedback': 'f1', 'nota': null, 'respaldo': 'gs://x'}), 'place_feedback: f1');
    expect(limboEvidenceText('Nombre (CECyT)'), 'Nombre (CECyT)');
    expect(limboEvidenceText(null), '');
    expect(limboWhenText(places[2]), contains('dic 2026'));
    expect(limboWhenText(places[3]), '13 nov 2026 (curación)');
    expect(limboWhenText({'poi_id': 'x'}), '');
  });

  testWidgets('lista, filtra y devuelve un lugar al catálogo', (tester) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final devueltos = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: LimboPage(
        loader: () async => {
          'places': places,
          'motivos': {'no_existe': 'No existe o no es un lugar (reporte)', 'duplicado': 'Duplicado de otro lugar', 'cadena': 'Cadena (curación del 13-nov)'},
        },
        giveBack: (id, note) async {
          devueltos.add('$id|$note');
          return {'ok': true};
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('4 de 4 lugares fuera del catálogo'), findsOneWidget);
    expect(find.text('Mercado Veintiuno de Abril'), findsOneWidget);
    expect(find.textContaining('de «Mercado 21 de Abril»'), findsOneWidget);
    expect(find.text('Lo sacó: el Recolector · 13 nov 2026 (curación)'), findsOneWidget);

    await tester.tap(find.text('Recolector (2)'));
    await tester.pump();
    expect(find.text('2 de 4 lugares fuera del catálogo'), findsOneWidget);
    expect(find.text('Centro Pokémon'), findsNothing);

    await tester.tap(find.text('Todos (4)'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'pokemon');
    await tester.pump();
    expect(find.text('1 de 4 lugares fuera del catálogo'), findsOneWidget);

    await tester.tap(find.text('Devolver al catálogo'));
    await tester.pumpAndSettle();
    expect(find.text('¿Devolver Centro Pokémon al catálogo?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Sí existe, es una tienda');
    await tester.tap(find.byKey(const ValueKey('confirm_give_back')));
    await tester.pumpAndSettle();
    expect(devueltos, ['osm_6|Sí existe, es una tienda']);
    expect(find.text('Centro Pokémon'), findsNothing); // ya no está en la lista
    expect(find.text('0 de 3 lugares fuera del catálogo'), findsOneWidget);
    expect(find.textContaining('volvió al catálogo'), findsOneWidget);
  });

  testWidgets('el duplicado avisa que se verán los dos', (tester) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: LimboPage(loader: () async => {'places': [places[1]]}, giveBack: (_, _) async => {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devolver al catálogo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('quedarán como lugares distintos'), findsOneWidget);
  });
}
