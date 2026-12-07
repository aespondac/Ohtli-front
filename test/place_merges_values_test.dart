import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/place_merges_page.dart';
import 'package:othli_front/services/place_merges_service.dart';
import 'package:othli_front/utils/opening_hours.dart';

import 'fixtures/place_merges_fixture.dart';

/// Posibles duplicados con los valores de cada lugar (§G): elegir de qué lugar se queda cada dato,
/// descartar lugares y descartar el grupo completo.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  const modoSic = 'sic_museo_1469';
  const modoOsm = 'osm_2133330366';

  group('contrato', () {
    final res = PlaceMergesService.parseList(kMergesExample);
    final modo = res.groups[0], caracol = res.groups[1], mercado = res.groups[2];

    test('lee los valores; lo que viene en null o vacío no cuenta', () {
      expect(modo.hasValues, isTrue);
      expect(caracol.hasValues, isFalse); // motor de hoy: no se ofrece elegir
      expect(caracol.places.first.values, isNull);
      final osm = modo.place(modoOsm)!;
      expect(osm.values!.containsKey('phone'), isFalse);
      expect(osm.valueOf('website'), 'https://ejemplo.org/modo');
      expect(osm.valueOf('opening_hours'), isNull);
    });

    test('solo se pregunta por los datos que cambian, en orden', () {
      expect(mergeChoiceFields(modo, modoSic, [modoOsm]), ['name', 'location', 'website']);
      // «Mercado  hidalgo » dice lo mismo que «Mercado Hidalgo»
      expect(mergeChoiceFields(mercado, 'osm_mercado_a', ['osm_mercado_b']), ['location']);
      expect(mergeChoiceFields(mercado, 'osm_mercado_a', ['osm_mercado_b', 'denue_mercado_c']), [
        'name',
        'address',
        'location',
        'opening_hours',
        'phone',
      ]);
      expect(mergeChoiceFields(modo, modoSic, const []), isEmpty);
    });

    test('por omisión se queda el dato del que se queda; si no lo tiene, el del primero que lo tenga', () {
      expect(mergeDefaultSource(modo, 'name', modoSic, [modoOsm]), modoSic);
      expect(mergeDefaultSource(modo, 'website', modoSic, [modoOsm]), modoOsm);
      expect(
        mergeDefaultSource(mercado, 'address', 'osm_mercado_a', ['osm_mercado_b', 'denue_mercado_c']),
        'denue_mercado_c',
      );
      expect(mergeFieldsToSend(modo, modoSic, [modoOsm], const {}), {'website': modoOsm});
      // Elegir el que se queda aunque no tenga el dato es no copiarlo; lo que ya no aplica vuelve al de omisión
      expect(mergeFieldsToSend(modo, modoSic, [modoOsm], {'name': modoOsm, 'website': modoSic, 'phone': modoOsm}), {
        'name': modoOsm,
      });
      expect(mergeFieldsToSend(modo, modoSic, [modoOsm], {'name': 'otro_lugar'}), {'website': modoOsm});
    });

    test('la fuente de cada dato', () {
      expect(modo.place(modoSic)!.valueSources['opening_hours'], 'google_places');
      expect(modo.place(modoOsm)!.valueSources, isEmpty);
      expect(caracol.places.first.valueSources, isEmpty);
      expect(mergeValueSourceLabel('google_places'), 'Google');
      expect(mergeValueSourceLabel('INEGI_DENUE'), 'DENUE · INEGI');
      expect(mergeValueSourceLabel('https://www.ejemplo.org/x'), 'ejemplo.org');
      expect(mergeReasonLabel('reporte_comunidad'), 'Lo reportó una persona');
    });

    test('los valores se leen en español', () {
      expect(mergeValueText('price_mxn_avg', 250), '\$250 en promedio');
      expect(
        mergeValueText('opening_hours', 'Tu-Su 10:00-18:00; Mo off'),
        formatOpeningHours('Tu-Su 10:00-18:00; Mo off'),
      );
      expect(mergeValueText('location', {'lat': 19.4187, 'lng': -99.1601}), '19.41870, -99.16010');
      expect(mergeValueText('musica_en_vivo', true), 'Sí');
      expect(mergeValueText('rating', 3.0), '3');
      expect(mergeValueText('phone', null), '');
      expect(mergeFieldLabel('name'), 'nombre');
    });

    test('decisión: campos y descartes solo si hay; descartar todos', () {
      expect(const MergeDecision.merge(keep: 'a', merge: ['b'], fields: {'phone': 'b'}, discard: ['c']).toJson(), {
        'accion': 'fusionar',
        'queda': 'a',
        'fusiona': ['b'],
        'campos': {'phone': 'b'},
        'descarta': ['c'],
        'nota': '',
      });
      expect(const MergeDecision.distinct(discard: ['c']).toJson(), {
        'accion': 'distintos',
        'descarta': ['c'],
        'nota': '',
      });
      expect(const MergeDecision.discardAll().toJson(), {'accion': 'descartar', 'nota': ''});
    });

    test('lo decidido trae de dónde salió cada dato y quién se descartó', () {
      final g = MergeGroup.fromJson({
        'id': 'g',
        'status': 'fusionado',
        'decision': {
          'queda': 'a',
          'fusiona': ['b'],
          'campos': {'opening_hours': 'b', '': 'x'},
          'descartados': ['c', ''],
          'restaurados': [
            {'poi_id': 'c', 'uid': 'admin', 'el': '2026-12-08T10:00:00Z'},
            {'uid': 'sin_lugar'},
          ],
        },
        'lugares': [
          {'poi_id': 'a', 'name': 'Uno'},
          {'poi_id': 'b', 'name': 'Dos'},
          {'poi_id': 'c', 'name': 'Tres'},
        ],
      });
      expect(g.copiedFields, {'opening_hours': 'b'});
      expect(g.discarded, ['c']);
      expect(g.restored, ['c']);
      expect(mergeListFrom(null), isNull);
      expect(mergeListFrom(['phone', '']), ['phone']);
    });
  });

  group('pantalla', () {
    Future<FakeMergesApi> pump(WidgetTester tester, {Map<String, dynamic>? response}) async {
      tester.view.physicalSize = const Size(1200, 4200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final api = response == null ? FakeMergesApi() : FakeMergesApi(response);
      await tester.pumpWidget(
        MaterialApp(
          home: PlaceMergesPage(api: api, isAdmin: () => true, openUrl: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      return api;
    }

    Finder inDialog(String text) => find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

    Future<void> tapIn(WidgetTester tester, Finder card, String key) async {
      final f = find.descendant(of: card, matching: find.byKey(ValueKey(key)));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('se elige de qué lugar se queda cada dato', (tester) async {
      final api = await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_modo'));
      expect(find.descendant(of: card, matching: find.text('DATOS QUE SE QUEDAN')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Nombre')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Sitio web')), findsOneWidget);
      // La dirección solo la tiene el que se queda: no se pregunta
      expect(find.descendant(of: card, matching: find.text('Dirección')), findsNothing);
      expect(find.byKey(const ValueKey('merge_field_website_$modoSic')), findsOneWidget); // «Sin dato»

      await tapIn(tester, card, 'merge_field_name_$modoOsm');
      await tapIn(tester, card, 'merge_confirm');
      expect(find.textContaining('Se copian: nombre de «MODO», sitio web de «MODO».'), findsOneWidget);
      await tester.tap(inDialog('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2, {
        'accion': 'fusionar',
        'queda': modoSic,
        'fusiona': [modoOsm],
        'campos': {'name': modoOsm, 'website': modoOsm},
        'nota': '',
      });
      expect(find.textContaining('Se copiaron: nombre, sitio web.'), findsOneWidget);
    });

    testWidgets('si el motor no confirma los datos copiados, se dice', (tester) async {
      final api = await pump(tester);
      api.decideResult = {'ok': true, 'estado': kMergeMerged, 'grupos_cerrados': <String>[]};
      final card = find.byKey(const ValueKey('merge_dup_modo'));
      await tapIn(tester, card, 'merge_confirm');
      await tester.tap(inDialog('Fusionar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('El motor no confirmó los datos copiados.'), findsOneWidget);
    });

    testWidgets('al fusionar se puede descartar uno del grupo', (tester) async {
      final api = await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_mercado'));
      await tapIn(tester, card, 'merge_role_denue_mercado_c_discard');
      expect(find.byKey(const ValueKey('merge_discard_note_denue_mercado_c')), findsOneWidget);
      // Sin el que se descarta, solo cambia el pin
      expect(find.byKey(const ValueKey('merge_field_phone_denue_mercado_c')), findsNothing);
      expect(find.byKey(const ValueKey('merge_field_location_osm_mercado_b')), findsOneWidget);
      await tapIn(tester, card, 'merge_confirm');
      expect(find.textContaining('«Mercado Público Hidalgo» sale del catálogo completo.'), findsOneWidget);
      await tester.tap(inDialog('Fusionar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2, {
        'accion': 'fusionar',
        'queda': 'osm_mercado_a',
        'fusiona': ['osm_mercado_b'],
        'descarta': ['denue_mercado_c'],
        'nota': '',
      });
      expect(find.textContaining('Se descartó «Mercado Público Hidalgo».'), findsOneWidget);
    });

    testWidgets('en un par se puede solo descartar el otro; sin valores no se eligen datos', (tester) async {
      final api = await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_caracol'));
      await tapIn(tester, card, 'merge_place_osm_457000001');
      expect(find.descendant(of: card, matching: find.byKey(const ValueKey('merge_fields'))), findsNothing);
      await tapIn(tester, card, 'merge_role_sic_museo_212_discard');
      expect(
        find.descendant(of: card, matching: find.text('Descartar «Galería de Historia, Museo del Caracol»')),
        findsOneWidget,
      );
      await tapIn(tester, card, 'merge_confirm');
      expect(find.text('¿Descartar «Galería de Historia, Museo del Caracol»?'), findsOneWidget);
      await tester.tap(inDialog('Descartar'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2, {
        'accion': 'distintos',
        'descarta': ['sic_museo_212'],
        'nota': '',
      });
    });

    testWidgets('«Descartar todos» pide confirmación y saca el grupo', (tester) async {
      final api = await pump(tester);
      api.decideResult = {
        'ok': true,
        'estado': kMergeDiscarded,
        'grupos_cerrados': <String>[],
        'descartados': [modoSic, modoOsm],
      };
      final card = find.byKey(const ValueKey('merge_dup_modo'));
      await tapIn(tester, card, 'merge_discard_all');
      expect(find.text('¿Descartar los 2 lugares?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(api.decided, isEmpty);

      await tapIn(tester, card, 'merge_discard_all');
      await tester.tap(inDialog('Descartar todos'));
      await tester.pumpAndSettle();
      expect(api.decided.single.$2, {'accion': 'descartar', 'nota': ''});
      expect(find.byKey(const ValueKey('merge_dup_modo')), findsNothing);
      expect(find.textContaining('Listo: grupo descartado. Se descartaron 2 lugares.'), findsOneWidget);
    });

    testWidgets('lo decidido dice qué datos se copiaron, quién se descartó y los grupos descartados', (tester) async {
      await pump(
        tester,
        response: {
          'grupos': [
            {
              'id': 'g_fus',
              'status': 'fusionado',
              'decision': {
                'queda': 'a',
                'fusiona': ['b'],
                'campos': {'opening_hours': 'b'},
                'descartados': ['c'],
              },
              'lugares': [
                {'poi_id': 'a', 'name': 'Uno'},
                {'poi_id': 'b', 'name': 'Dos', 'excluido': true},
                {'poi_id': 'c', 'name': 'Tres', 'excluido': true},
              ],
            },
            {
              'id': 'g_desc',
              'status': 'descartado',
              'decision': {'accion': 'descartar', 'el': '2026-12-07T10:00:00Z'},
              'lugares': [
                {'poi_id': 'd', 'name': 'Cuatro', 'excluido': true},
                {'poi_id': 'e', 'name': 'Cinco', 'excluido': true},
              ],
            },
          ],
        },
      );
      expect(
        find.text('Fusionado: se quedó «Uno». · Datos de otros: horario de «Dos» · Descartado: «Tres»'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('merge_place_c')), matching: find.text('Descartado')),
        findsOneWidget,
      );
      expect(find.text('Descartados: salieron del catálogo. · 7/12/2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('merge_discard_all')), findsNothing);
    });

    testWidgets('cada opción dice de qué lugar viene y su fuente', (tester) async {
      await pump(tester);
      final card = find.byKey(const ValueKey('merge_dup_mercado'));
      expect(
        find.descendant(of: card, matching: find.text('De «Mercado Público Hidalgo» · fuente: DENUE · INEGI')),
        findsOneWidget,
      );
      expect(find.descendant(of: card, matching: find.text('El que se queda')), findsWidgets);
      // «Mercado  hidalgo » dice lo mismo que el que se queda: no es otra opción del nombre
      expect(find.byKey(const ValueKey('merge_field_name_osm_mercado_b')), findsNothing);
      expect(find.byKey(const ValueKey('merge_field_name_denue_mercado_c')), findsOneWidget);
      expect(mergeSameValue('name', 'Mercado  hidalgo ', 'Mercado Hidalgo'), isTrue);
      expect(mergeSameValue('name', 'MODO', null), isFalse);
    });

    testWidgets('un descartado se puede devolver al catálogo', (tester) async {
      final api = await pump(
        tester,
        response: {
          'grupos': [
            {
              'id': 'g_fus',
              'status': 'fusionado',
              'decision': {
                'queda': 'a',
                'fusiona': ['b'],
                'descartados': ['c', 'd'],
                'restaurados': [
                  {'poi_id': 'd', 'uid': 'admin'},
                ],
              },
              'lugares': [
                {'poi_id': 'a', 'name': 'Uno'},
                {'poi_id': 'b', 'name': 'Dos', 'excluido': true},
                {'poi_id': 'c', 'name': 'Tres', 'excluido': true},
                {'poi_id': 'd', 'name': 'Cuatro'},
              ],
            },
          ],
        },
      );
      // El que ya se restauró no ofrece el botón
      expect(find.byKey(const ValueKey('merge_restore_d')), findsNothing);
      expect(
        find.descendant(of: find.byKey(const ValueKey('merge_place_d')), matching: find.text('Restaurado')),
        findsOneWidget,
      );
      final card = find.byKey(const ValueKey('merge_g_fus'));
      await tapIn(tester, card, 'merge_restore_c');
      expect(find.text('¿Devolver «Tres» al catálogo?'), findsOneWidget);
      await tester.tap(inDialog('Restaurar'));
      await tester.pumpAndSettle();
      expect(api.restored, [('g_fus', 'c')]);
      expect(find.byKey(const ValueKey('merge_restore_c')), findsNothing);
      // Ya volvió: no se ve como fuera del catálogo
      expect(
        find.descendant(of: find.byKey(const ValueKey('merge_place_c')), matching: find.text('Ya salió del catálogo')),
        findsNothing,
      );
      expect(find.textContaining('Listo: «Tres» volvió al catálogo.'), findsOneWidget);
      expect(find.textContaining('Volvió al catálogo: «Tres», «Cuatro»'), findsOneWidget);
    });

    testWidgets('el menú deja ver los descartados', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Por revisar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Descartados').last);
      await tester.pumpAndSettle();
      expect(find.text('Grupos que descartaste: sus lugares salieron del catálogo completos.'), findsOneWidget);
    });
  });
}
