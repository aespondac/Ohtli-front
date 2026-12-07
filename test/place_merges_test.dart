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
      expect(mergeCategoryLabel('art_design'), 'Arte y diseño');
      expect(mergeCategoryLabel('museum_shop'), 'Tienda del museo');
      expect(mergeCategoryLabel('fast_food'), 'Comida Rápida'); // la de la ficha
      expect(mergeCategoryLabel('vinyl_shop'), 'Punto de Interés'); // nunca la clave cruda
    });

    test('forma del motor: status, decision, falta, excluido y propuestas', () {
      final res = PlaceMergesService.parseList({
        'status': 'ok',
        'grupos': [
          {
            'id': 'dup_1',
            'status': 'fusionado',
            'confianza': 'seguro',
            'parecido_nombre': 0.0,
            'sugerido_queda': 'b',
            'propuestas': [
              {'agente': 'recolector', 'veces': 1},
              {'agente': 'evaluador', 'veces': 3, 'detalle': 'El juez dice que es el mismo.'},
              {'veces': 1},
            ],
            'decision': {'accion': 'fusionar', 'queda': 'a', 'fusiona': ['b'], 'nota': 'el de SIC', 'el': '2026-12-07T10:00:00Z'},
            'lugares': [
              {'poi_id': 'a', 'name': 'A', 'excluido': false},
              {'poi_id': 'b', 'name': 'B', 'excluido': true},
              {'poi_id': 'c', 'falta': true},
            ],
          },
        ],
      });
      final g = res.groups.single;
      expect(g.status, kMergeMerged);
      expect(g.kept, 'a');
      expect(g.note, 'el de SIC');
      expect(g.decidedAt, '2026-12-07T10:00:00Z');
      expect(g.nameSimilarity, isNull); // el 0 del motor es sin dato
      expect(g.suggestedKeep, isNull); // «b» ya salió del catálogo
      expect(g.proposals.map((p) => (p.agent, p.times)), [('recolector', 1), ('evaluador', 3)]);
      expect(g.place('b')!.isOut, isTrue);
      expect(g.place('c')!.missing, isTrue);
      expect(g.alive.map((p) => p.poiId), ['a']);
      expect(g.hasMissing, isTrue);
    });

    test('usos y dentro_de de cada lugar', () {
      final g = PlaceMergesService.parseList({
        'grupos': [
          {
            'id': 'g',
            'lugares': [
              {'poi_id': 'muac', 'name': 'MUAC', 'category': 'museum', 'usos': ['cafe']},
              {'poi_id': 'rest', 'name': 'Restaurante del MUAC', 'category': 'restaurant', 'dentro_de': 'muac'},
              {'poi_id': 'otro', 'name': 'Otro', 'category': 'museum'},
            ],
          },
        ],
      }).groups.single;
      expect(g.place('muac')!.usos, ['cafe']);
      expect(g.place('rest')!.dentroDe, 'muac');
      expect(g.place('otro')!.dentroDe, '');
      expect(g.nested('rest', 'muac'), isTrue);
      expect(g.nested('muac', 'rest'), isTrue);
      expect(g.nested('otro', 'muac'), isFalse);
      expect(g.onlyNested, isFalse);
    });

    test('varios_usos, usos_queda y los grupos que se cerraron al listar', () {
      final res = PlaceMergesService.parseList({
        'cerrados': ['dup_x', ''],
        'grupos': [
          {
            'id': 'g',
            'status': 'fusionado',
            'varios_usos': true,
            'decision': {'accion': 'fusionar', 'queda': 'a', 'usos_queda': ['gallery', 'restaurant']},
            'lugares': [
              {'poi_id': 'a', 'name': 'A'},
              {'poi_id': 'b', 'name': 'B'},
            ],
          },
          {
            'id': 'h',
            'decision': {'usos_queda': null},
            'lugares': [
              {'poi_id': 'c', 'name': 'C'},
              {'poi_id': 'd', 'name': 'D'},
            ],
          },
        ],
      });
      expect(res.closed, ['dup_x']);
      expect(res.groups.first.severalUses, isTrue);
      expect(res.groups.first.keptUses, ['gallery', 'restaurant']);
      expect(res.groups.last.severalUses, isFalse);
      expect(res.groups.last.keptUses, isNull);
    });

    test('grupos que el motor cerró al fusionar', () {
      expect(PlaceMergesService.closedGroups({'grupos_cerrados': ['dup_x', '', null]}), ['dup_x']);
      expect(PlaceMergesService.closedGroups({}), isEmpty);
    });

    test('decisión: fusionar manda queda y fusiona; distintos, solo la acción', () {
      expect(const MergeDecision.merge(keep: 'a', merge: ['b']).toJson(),
          {'accion': 'fusionar', 'queda': 'a', 'fusiona': ['b'], 'nota': ''});
      expect(const MergeDecision.distinct().toJson(), {'accion': 'distintos', 'nota': ''});
    });
  });

  group('pantalla', () {
    Future<FakeMergesApi> pump(WidgetTester tester,
        {bool admin = true, Size size = const Size(1200, 2400), Map<String, dynamic>? response}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final api = response == null ? FakeMergesApi() : FakeMergesApi(response);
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
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('merge_place_sic_museo_1469')),
              matching: find.text('Museo del Objeto del Objeto (MODO)')),
          findsOneWidget);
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
      // Con «Datos que se quedan» las tarjetas crecen: se lleva el grupo a la vista
      await tester.ensureVisible(find.byKey(const ValueKey('merge_role_denue_mercado_c_other')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('merge_role_denue_mercado_c_other')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('merge_dup_mercado'));
      final confirm = find.descendant(of: card, matching: find.byKey(const ValueKey('merge_confirm')));
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2['queda'], 'osm_mercado_a');
      expect(api.decided.single.$2['fusiona'], ['osm_mercado_b']);
    });

    testWidgets('varios agentes: quién lo propuso y lo que dijo cada uno', (tester) async {
      await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_caracol'));
      expect(find.descendant(of: card, matching: find.textContaining('Lo propusieron: Recolector, Evaluador (2 veces)')),
          findsOneWidget);
      expect(
          find.descendant(
              of: card,
              matching: find.text('Evaluador: El juez los vio juntos en una alternativa y dice que son el mismo museo.')),
          findsOneWidget);
    });

    testWidgets('al fusionar se quitan también los grupos que el motor cerró', (tester) async {
      final api = await pump(tester);
      api.decideResult = {'ok': true, 'estado': kMergeMerged, 'grupos_cerrados': ['dup_caracol']};
      final card = find.byKey(const ValueKey('merge_dup_modo'));
      await tester.tap(find.descendant(of: card, matching: find.byKey(const ValueKey('merge_confirm'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('merge_dup_modo')), findsNothing);
      expect(find.byKey(const ValueKey('merge_dup_caracol')), findsNothing);
      expect(find.byKey(const ValueKey('merge_dup_mercado')), findsOneWidget);
      expect(find.textContaining('Se cerró otro grupo que lo incluía.'), findsOneWidget);
    });

    testWidgets('un lugar que ya salió o que falta no se elige ni se fusiona; el grupo sí se decide', (tester) async {
      final api = await pump(tester, response: {
        'grupos': [
          {
            'id': 'g_fuera',
            'status': 'pendiente',
            'confianza': 'seguro',
            'sugerido_queda': 'a',
            'lugares': [
              {'poi_id': 'a', 'name': 'Uno'},
              {'poi_id': 'b', 'name': 'Dos'},
              {'poi_id': 'c', 'name': 'Tres', 'excluido': true},
            ],
          },
          {
            'id': 'g_falta',
            'status': 'pendiente',
            'confianza': 'quiza',
            'lugares': [
              {'poi_id': 'd', 'name': 'Cuatro'},
              {'poi_id': 'e', 'falta': true},
              {'poi_id': 'f', 'name': 'Cinco'},
            ],
          },
        ],
      });
      final card = find.byKey(const ValueKey('merge_g_fuera'));
      await tester.tap(find.byKey(const ValueKey('merge_place_c')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: card, matching: find.text('Se queda «Uno»')), findsOneWidget);
      expect(find.text('Ya salió del catálogo'), findsOneWidget);
      expect(find.byKey(const ValueKey('merge_role_c_other')), findsNothing);
      await tester.tap(find.descendant(of: card, matching: find.byKey(const ValueKey('merge_confirm'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2['fusiona'], ['b']);

      // El que falta se queda fuera: se fusionan los vivos (el motor lo deja en decision.faltaban)
      final missing = find.byKey(const ValueKey('merge_g_falta'));
      expect(find.text('Ya no está en el catálogo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('merge_place_d')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: missing, matching: find.byKey(const ValueKey('merge_confirm'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.last.$1, 'g_falta');
      expect(api.decided.last.$2, {'accion': 'fusionar', 'queda': 'd', 'fusiona': ['f'], 'nota': ''});
    });

    testWidgets('mismo recinto con varios usos: se avisa y se dicen los usos con que quedó', (tester) async {
      final api = await pump(tester, response: {
        'status': 'ok',
        'cerrados': ['dup_viejo', 'dup_otro'],
        'grupos': [
          {
            'id': 'g_lago',
            'status': 'pendiente',
            'confianza': 'quiza',
            'varios_usos': true,
            'sugerido_queda': 'galeria',
            'lugares': [
              {'poi_id': 'galeria', 'name': 'Lago Algo', 'category': 'gallery', 'usos': [], 'dentro_de': ''},
              {'poi_id': 'rest', 'name': 'Lago Algo restaurante', 'category': 'restaurant', 'usos': [], 'dentro_de': ''},
            ],
          },
        ],
      });
      expect(find.text('Se cerraron 2 grupos a los que ya les faltaban lugares.'), findsOneWidget);
      expect(find.byKey(const ValueKey('merge_varios_usos')), findsOneWidget);
      api.decideResult = {
        'ok': true,
        'estado': kMergeMerged,
        'grupos_cerrados': <String>[],
        'usos_queda': ['gallery', 'restaurant'],
      };
      await tester.tap(find.byKey(const ValueKey('merge_confirm')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Se conservan los usos de los dos.'), findsOneWidget);
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Usos: Galería · Restaurante.'), findsOneWidget);
    });

    testWidgets('un recinto y su restaurante no se ofrecen como fusión', (tester) async {
      final api = await pump(tester, response: {
        'grupos': [
          {
            'id': 'g_muac',
            'status': 'pendiente',
            'confianza': 'quiza',
            'sugerido_queda': 'muac',
            'lugares': [
              {'poi_id': 'muac', 'name': 'MUAC', 'category': 'museum', 'usos': ['cafe']},
              {'poi_id': 'rest', 'name': 'Restaurante del MUAC', 'category': 'restaurant', 'dentro_de': 'muac'},
            ],
          },
          {
            'id': 'g_tres',
            'status': 'pendiente',
            'confianza': 'seguro',
            'sugerido_queda': 'a',
            'lugares': [
              {'poi_id': 'a', 'name': 'Museo A', 'category': 'museum'},
              {'poi_id': 'b', 'name': 'Museo A (OSM)', 'category': 'museum'},
              {'poi_id': 'c', 'name': 'Café de A', 'category': 'cafe', 'dentro_de': 'a'},
            ],
          },
        ],
      });
      final pair = find.byKey(const ValueKey('merge_g_muac'));
      expect(find.descendant(of: pair, matching: find.byKey(const ValueKey('merge_only_nested'))), findsOneWidget);
      expect(find.descendant(of: pair, matching: find.byKey(const ValueKey('merge_confirm'))), findsNothing);
      expect(find.text('Está dentro de «MUAC»'), findsOneWidget);
      expect(find.text('Museo · Cafetería'), findsOneWidget);

      // Grupo de tres: el café dentro del que se queda no va en «fusiona»
      final trio = find.byKey(const ValueKey('merge_g_tres'));
      expect(find.byKey(const ValueKey('merge_nested_c')), findsOneWidget);
      expect(find.byKey(const ValueKey('merge_role_c_same')), findsNothing);
      expect(find.byKey(const ValueKey('merge_role_c_other')), findsOneWidget);
      await tester.tap(find.descendant(of: trio, matching: find.byKey(const ValueKey('merge_confirm'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2['fusiona'], ['b']);

      await tester.tap(find.descendant(of: pair, matching: find.byKey(const ValueKey('merge_distinct'))));
      await tester.pumpAndSettle();
      expect(api.decided.last.$1, 'g_muac');
      expect(api.decided.last.$2, {'accion': 'distintos', 'nota': ''});
    });

    testWidgets('los ya decididos dicen qué se decidió, cuándo y la nota', (tester) async {
      await pump(tester, response: {
        'grupos': [
          {
            'id': 'g_hecho',
            'status': 'fusionado',
            'decision': {'accion': 'fusionar', 'queda': 'a', 'fusiona': ['b'], 'nota': 'el de SIC', 'el': '2026-12-07T10:00:00Z'},
            'lugares': [
              {'poi_id': 'a', 'name': 'Uno'},
              {'poi_id': 'b', 'name': 'Dos', 'excluido': true},
            ],
          },
        ],
      });
      expect(find.text('Fusionado: se quedó «Uno». · 7/12/2026 · Nota: el de SIC'), findsOneWidget);
      expect(find.byKey(const ValueKey('merge_confirm')), findsNothing);
    });

    testWidgets('en móvil los lugares van uno debajo de otro', (tester) async {
      await pump(tester, size: const Size(390, 3200));
      expect(tester.takeException(), isNull);
      expect(find.descendant(of: find.byKey(const ValueKey('merge_place_osm_2133330366')), matching: find.text('MODO')),
          findsOneWidget);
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
