import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/services/place_candidates_service.dart';
import 'package:othli_front/services/place_feedback_service.dart';
import 'package:othli_front/widgets/ohtli_ui.dart';
import 'package:othli_front/widgets/place_report_page.dart';

/// «Solo para adultos (+18)»: la persona lo reporta, el administrador lo aprueba y «Lugares por verificar»
/// avisa. Motor: values.solo_adultos_nivel "si" | "no" (api/admin_places.feedback_update) y
/// verificar.solo_adultos {nombre, overture} (revision.py → to_verify).
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<void> grande(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('el paso «Solo para adultos» trae «Es solo para adultos» marcado y deja decir que no', (tester) async {
    await grande(tester);
    final poi = Poi.fromMap({
      'poi_id': 'osm_1',
      'name': 'Cine de ejemplo',
      'category': 'cinema',
      'location': {'lat': 19.43, 'lng': -99.13},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PlaceReportPage(poi: poi, startCase: 'solo_adultos'),
      ),
    );
    await tester.pump();
    expect(find.text('Solo para adultos (+18)'), findsWidgets);
    expect(find.text('¿Es un lugar solo para adultos?'), findsOneWidget);
    expect(find.textContaining('Los bares y antros no hace falta reportarlos'), findsOneWidget);

    OhtliChoiceChip chip(String label) => tester.widget<OhtliChoiceChip>(find.widgetWithText(OhtliChoiceChip, label));
    OhtliPrimaryButton enviar() => tester.widget<OhtliPrimaryButton>(find.widgetWithText(OhtliPrimaryButton, 'Enviar'));
    expect(chip('Es solo para adultos (+18)').selected, isTrue);
    expect(chip('No es solo para adultos').selected, isFalse);
    expect(enviar().onPressed, isNotNull);
    // La vista previa es solo para quien reporta: «en revisión», no una etiqueta del lugar
    expect(find.text('En revisión: solo para adultos (+18)'), findsOneWidget);

    await tester.tap(find.text('No es solo para adultos'));
    await tester.pump();
    expect(chip('No es solo para adultos').selected, isTrue);
    expect(chip('Es solo para adultos (+18)').selected, isFalse);
    expect(find.text('En revisión: no es solo para adultos'), findsOneWidget);

    // Sin opción no se puede enviar
    await tester.tap(find.text('No es solo para adultos'));
    await tester.pump();
    expect(enviar().onPressed, isNull);
  });

  test('al aprobar, lo que reportó la persona va como solo_adultos_nivel', () {
    PlaceIssue adultos(String v) => PlaceIssue(field: 'solo_adultos', kind: kIssueWrong, value: v);
    expect(adultReportedLevel([adultos('si')]), 'si');
    expect(adultReportedLevel([const PlaceIssue(field: 'name', kind: kIssueWrong, value: 'X'), adultos('no')]), 'no');
    // Otro valor no se inventa como «si» ni «no»
    expect(adultReportedLevel([adultos('quizá')]), isNull);
    expect(adultReportedLevel(const []), isNull);

    expect(adultReportText('si'), 'es solo para adultos');
    expect(adultReportText('no'), 'no es solo para adultos');
    expect(adultReportText(''), 'sin dato');

    // No se aplica directo a un campo de /pois: va por values.solo_adultos_nivel
    expect(placeFieldOf('solo_adultos').label, 'Solo para adultos (+18)');
    expect(placeFieldOf('solo_adultos').applies, isNull);
  });

  test('«Lugares por verificar» lee el aviso de solo para adultos del alta', () {
    PlaceCandidate alta(Object? hint) => PlaceCandidate.fromJson({
      'poi_id': 'denue_1',
      'name': 'Ejemplo',
      'category': 'nightclub',
      'motivo': 'probable',
      'verificar': {'solo_adultos': hint},
    });

    final porNombre = alta({'nombre': 'table dance', 'overture': null});
    expect(porNombre.adultByName, isTrue);
    expect(adultHintText(porNombre.adultHint), 'El nombre dice «table dance»');

    final porOverture = alta({'nombre': null, 'overture': 'adult_entertainment_venue'});
    expect(porOverture.adultByName, isFalse);
    expect(adultHintText(porOverture.adultHint), 'Overture lo clasifica como entretenimiento para adultos');

    final ambos = alta({'nombre': 'sex shop', 'overture': 'adult_store'});
    expect(adultHintText(ambos.adultHint), 'El nombre dice «sex shop»; Overture lo clasifica como tienda para adultos');

    // Sin aviso (el motor manda null): nada
    expect(adultHintText(alta(null).adultHint), '');
    expect(alta(null).adultByName, isFalse);
    // Una categoría de Overture que no conocemos se muestra tal cual
    expect(adultHintText(alta({'overture': 'otra_cosa'}).adultHint), 'Overture lo clasifica como otra_cosa');
  });

  test('el pedido de revisión de un lugar del catálogo se nombra en español', () {
    expect(kCandidateReasons['posible_solo_adultos'], 'Posible solo para adultos');
    expect(kFieldShortLabels['solo_adultos_nivel'], 'solo para adultos (+18)');
    final p = PlaceCandidate.fromJson({
      'poi_id': 'osm_9',
      'name': 'Ejemplo',
      'category': 'cinema',
      'tipo': 'existente',
      'motivo': 'posible_solo_adultos',
      'solicitudes': [
        {
          'agente': 'recolector',
          'motivo': 'posible_solo_adultos',
          'detalle': 'Overture lo clasifica como adult_entertainment_venue',
          'evidencia': {'overture': 'adult_entertainment_venue', 'resenas': null},
          'sugerencias': {'solo_adultos_nivel': 'si'},
        },
      ],
    });
    expect(p.isExisting, isTrue);
    expect(p.suggestions, {'solo_adultos_nivel': 'si'});
    expect(p.adultHint, isEmpty);
  });
}
