import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/place_merges_page.dart';
import 'package:othli_front/services/place_merges_service.dart';

import 'fixtures/place_merges_fixture.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('contrato', () {
    test('lee los grupos; sin dato queda en null, no en cero', () {
      final res = PlaceMergesService.parseList(kMergesExample);
      expect(res.pending, 3);
      expect(res.groups, hasLength(3));
      final modo = res.groups.first;
      expect(modo.isSure, isTrue);
      expect(modo.suggestedKeep, 'sic_museo_1469');
      expect(modo.maxDistance, closeTo(14.2, 0.01));
      expect(modo.places.first.feedback, 6);
      expect(modo.places.first.verified, isFalse);
      expect(modo.places.last.verified, isNull); // no vino: sin dato
      final caracol = res.groups[1];
      expect(caracol.suggestedKeep, isNull);
      expect(caracol.nameSimilarity, isNull);
      expect(caracol.places.first.feedback, isNull);
    });

    test('descarta grupos de un solo lugar y sugerencias que no son del grupo', () {
      final res = PlaceMergesService.parseList({
        'grupos': [
          {
            'id': 'uno',
            'lugares': [
              {'poi_id': 'a', 'name': 'A'},
            ],
          },
          {
            'id': 'dos',
            'sugerido_queda': 'zzz',
            'lugares': [
              {'poi_id': 'a', 'name': 'A'},
              {'poi_id': 'b', 'name': 'B'},
            ],
          },
        ],
      });
      expect(res.groups.map((g) => g.id), ['dos']);
      expect(res.groups.single.suggestedKeep, isNull);
      expect(res.pending, isNull);
    });

    test('la fuente sale del motor o, sin ella, del prefijo del id', () {
      expect(const MergePlace(poiId: 'osm_1', name: 'x').sourceKey, 'osm');
      expect(const MergePlace(poiId: 'osm_1', name: 'x', source: 'sic').sourceKey, 'sic');
      expect(mergeSourceLabel('denue'), 'DENUE · INEGI');
      expect(mergeCategoryLabel('museum'), 'Museo');
      expect(mergeCategoryLabel('marketplace'), 'Mercado');
    });

    test('decisión: fusionar manda queda y fusiona; distintos, solo la acción', () {
      expect(const MergeDecision.merge(keep: 'a', merge: ['b']).toJson(),
          {'accion': 'fusionar', 'queda': 'a', 'fusiona': ['b'], 'nota': ''});
      expect(const MergeDecision.distinct().toJson(), {'accion': 'distintos', 'nota': ''});
    });
  });

  group('pantalla', () {
    Future<FakeMergesApi> pump(WidgetTester tester, {bool admin = true, Size size = const Size(1200, 2400)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final api = FakeMergesApi();
      await tester.pumpWidget(MaterialApp(home: PlaceMergesPage(api: api, isAdmin: () => admin, openUrl: (_) {})));
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('solo el administrador', (tester) async {
      await pump(tester, admin: false);
      expect(find.text('Esta sección es solo para el administrador de Ohtli.'), findsOneWidget);
    });

    testWidgets('muestra la evidencia de cada grupo', (tester) async {
      await pump(tester);
      expect(find.text('Posibles duplicados'), findsOneWidget);
      expect(find.text('a 14 m'), findsOneWidget);
      expect(find.text('nombre 91 % parecido'), findsOneWidget);
      expect(find.text('juntos en 2 alternativas'), findsOneWidget);
      expect(find.text('Museo del Objeto del Objeto (MODO)'), findsOneWidget);
      expect(find.textContaining('Tiene: horario, descripción con fuente, foto'), findsOneWidget);
      // La sugerencia viene preelegida y se ve qué ganaría
      expect(find.text('Se queda «Museo del Objeto del Objeto (MODO)»'), findsOneWidget);
      expect(find.text('Los otros tienen y este no: Wikidata, sitio web'), findsOneWidget);
    });

    testWidgets('sin sugerencia hay que elegir cuál se queda', (tester) async {
      final api = await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_caracol'));
      final confirm = find.descendant(of: card, matching: find.byKey(const ValueKey('merge_confirm')));
      expect(find.descendant(of: card, matching: find.text('Elige cuál se queda')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('merge_place_osm_457000001')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: card, matching: find.text('Se queda «Museo del Caracol»')), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$1, 'dup_caracol');
      expect(api.decided.single.$2, {'accion': 'fusionar', 'queda': 'osm_457000001', 'fusiona': ['sic_museo_212'], 'nota': ''});
      expect(find.byKey(const ValueKey('merge_dup_caracol')), findsNothing);
    });

    testWidgets('«No son el mismo» manda distintos sin pedir confirmación', (tester) async {
      final api = await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_modo'));
      await tester.tap(find.descendant(of: card, matching: find.byKey(const ValueKey('merge_distinct'))));
      await tester.pumpAndSettle();
      expect(api.decided.single.$1, 'dup_modo');
      expect(api.decided.single.$2, {'accion': 'distintos', 'nota': ''});
      expect(find.byKey(const ValueKey('merge_dup_modo')), findsNothing);
    });

    testWidgets('grupo de tres: uno se puede dejar fuera', (tester) async {
      final api = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('merge_same_denue_mercado_c')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('merge_dup_mercado'));
      await tester.tap(find.descendant(of: card, matching: find.byKey(const ValueKey('merge_confirm'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2['queda'], 'osm_mercado_a');
      expect(api.decided.single.$2['fusiona'], ['osm_mercado_b']);
    });

    testWidgets('en móvil los lugares van uno debajo de otro', (tester) async {
      await pump(tester, size: const Size(390, 3200));
      expect(tester.takeException(), isNull);
      expect(find.text('MODO'), findsOneWidget);
    });

    testWidgets('si el motor no responde, lo dice y deja reintentar', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final api = FakeMergesApi()..failWith = StateError('Not Found');
      await tester.pumpWidget(MaterialApp(home: PlaceMergesPage(api: api, isAdmin: () => true)));
      await tester.pumpAndSettle();
      expect(find.text('No se pudieron cargar los duplicados'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });
  });
}
