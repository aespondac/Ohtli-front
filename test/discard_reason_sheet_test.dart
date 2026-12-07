import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/services/feedback_service.dart';
import 'package:othli_front/utils/itinerary_result.dart';
import 'package:othli_front/widgets/discard_reason_sheet.dart';
import 'package:othli_front/widgets/ohtli_ui.dart';

class _Answer {
  String? value = 'sin respuesta';
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<_Answer> openSheet(WidgetTester tester,
      {DiscardMoment moment = DiscardMoment.noneConvinces, Size size = const Size(900, 1400)}) async {
    final answer = _Answer();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
              onPressed: () async => answer.value = await askDiscardReason(ctx, moment: moment), child: const Text('abrir')),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    return answer;
  }

  testWidgets('«Ya lo conozco» y «No me cuadra el horario» devuelven su código', (tester) async {
    var answer = await openSheet(tester);
    await tester.tap(find.text('Ya lo conozco'));
    await tester.pumpAndSettle();
    expect(answer.value, 'ya_lo_conozco');
    answer = await openSheet(tester);
    await tester.tap(find.text('No me cuadra el horario'));
    await tester.pumpAndSettle();
    expect(answer.value, 'horario');
  });

  testWidgets('en un teléfono en horizontal la hoja no se desborda y «Omitir» se alcanza', (tester) async {
    final answer = await openSheet(tester, size: const Size(640, 360));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('discard_skip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('discard_skip')));
    await tester.pumpAndSettle();
    expect(answer.value, isNull);
  });

  testWidgets('la hoja devuelve el código del motivo elegido', (tester) async {
    final answer = await openSheet(tester);
    expect(find.text('¿Por qué no te convenció ninguna?'), findsOneWidget);
    expect(find.byType(OhtliChoiceChip), findsNWidgets(FeedbackService.discardReasons.length));
    await tester.tap(find.byKey(const ValueKey('discard_lejos')));
    await tester.pumpAndSettle();
    expect(answer.value, 'lejos');
  });

  testWidgets('«No es lo que pedí» va primero', (tester) async {
    await openSheet(tester);
    final chips = tester.widgetList<OhtliChoiceChip>(find.byType(OhtliChoiceChip)).toList();
    expect(chips.first.label, 'No es lo que pedí');
    expect(FeedbackService.discardReasons.keys.first, 'no_es_lo_que_pedi');
  });

  testWidgets('al salir sin elegir se ofrece «Volveré más tarde», que no es un motivo', (tester) async {
    final answer = await openSheet(tester, moment: DiscardMoment.leaving);
    await tester.tap(find.byKey(const ValueKey('discard_decide_later')));
    await tester.pumpAndSettle();
    expect(answer.value, discardDecideLater);
    expect(FeedbackService.discardReasons.keys, isNot(contains(discardDecideLater)));
    // Solo al salir: en los demás momentos no aparece.
    await openSheet(tester, moment: DiscardMoment.noneConvinces);
    expect(find.byKey(const ValueKey('discard_decide_later')), findsNothing);
  });

  test('el subtítulo del selector dice cuántas rutas hay de verdad', () {
    expect(routesReadySubtitle(1), '1 ruta calculada por IA');
    expect(routesReadySubtitle(2), '2 rutas calculadas por IA');
    expect(routesReadySubtitle(3), '3 rutas calculadas por IA');
  });

  Future<List<DiscardAnswer?>> openWhatWentWrong(WidgetTester tester, {Size size = const Size(900, 1400)}) async {
    final answers = <DiscardAnswer?>[];
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) =>
              TextButton(onPressed: () async => answers.add(await askWhatWentWrong(ctx)), child: const Text('abrir')),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    return answers;
  }

  testWidgets('«Ninguna me convence»: motivo marcado y comentario abierto viajan juntos', (tester) async {
    final answers = await openWhatWentWrong(tester);
    await tester.tap(find.byKey(const ValueKey('discard_lejos')));
    await tester.enterText(find.byKey(const ValueKey('discard_comment')), '  Todo quedaba en el sur  ');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('discard_send')));
    await tester.pumpAndSettle();
    expect(answers.single!.reason, 'lejos');
    expect(answers.single!.comment, 'Todo quedaba en el sur');
  });

  testWidgets('«Ninguna me convence»: basta el comentario; sin nada no se puede enviar; Omitir da null', (tester) async {
    var answers = await openWhatWentWrong(tester);
    expect(tester.widget<OhtliPrimaryButton>(find.byKey(const ValueKey('discard_send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('discard_comment')), 'Puros museos');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('discard_send')));
    await tester.pumpAndSettle();
    expect(answers.single!.reason, isNull);
    expect(answers.single!.comment, 'Puros museos');

    answers = await openWhatWentWrong(tester, size: const Size(640, 360));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('discard_skip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('discard_skip')));
    await tester.pumpAndSettle();
    expect(answers.single, isNull);
  });

  test('la descripción de unas rutas guardadas se recupera sin lo que suma la app', () {
    expect(descriptionOfRequest({'mood_text': 'Un día de jazz en la Roma\nIntereses: bar, música'}), 'Un día de jazz en la Roma');
    expect(descriptionOfRequest({'mood_text': 'Intereses: bar'}), isNull);
    expect(descriptionOfRequest({'mood_text': 'Conocer lo mejor de la Ciudad de México'}), isNull);
    expect(descriptionOfRequest(null), isNull);
  });

  testWidgets('Omitir devuelve null (no se manda motivo)', (tester) async {
    final answer = await openSheet(tester);
    await tester.tap(find.text('Omitir'));
    await tester.pumpAndSettle();
    expect(answer.value, isNull);
  });

  for (final m in DiscardMoment.values) {
    testWidgets('título de ${m.name}; los motivos son los mismos', (tester) async {
      await openSheet(tester, moment: m);
      expect(find.text(discardTitles[m]!), findsOneWidget);
      expect(find.byType(OhtliChoiceChip), findsNWidgets(FeedbackService.discardReasons.length));
    });
  }

  test('solo se ofrecen motivos que el motor acepta (core/feedback.py → DISCARD_REASONS)', () {
    const motor = {
      'lejos', 'no_es_lo_que_pedi', 'caro', 'aburrido', 'poco_tiempo', 'solo_viendo', 'otro', //
      'ya_lo_conozco', 'horario', // feat/motivos-descarte 44bc71e
      'regenerar', 'descartar',
    };
    expect(motor.containsAll(FeedbackService.discardReasons.keys), isTrue);
    expect(motor, contains(FeedbackService.actionRegenerate));
    expect(motor, contains(FeedbackService.actionDiscard));
    // Las acciones sin motivo no se ofrecen como motivo.
    expect(FeedbackService.discardReasons.keys, isNot(contains(FeedbackService.actionRegenerate)));
    expect(FeedbackService.discardReasons.keys, isNot(contains(FeedbackService.actionDiscard)));
  });

  test('al salir solo se pregunta si vio opciones y no eligió ni descartó', () {
    final option = {
      'route': [
        {'poi_id': 'osm_1'},
      ],
    };
    expect(FeedbackService.leavingWithoutChoosing(null), isFalse);
    expect(FeedbackService.leavingWithoutChoosing('job_sin_ver'), isFalse);

    FeedbackService.itineraryShown('job_visto', 0, option);
    expect(FeedbackService.leavingWithoutChoosing('job_visto'), isTrue);

    FeedbackService.itineraryShown('job_elegido', 0, option);
    FeedbackService.itineraryChosen('job_elegido', 0, option);
    expect(FeedbackService.leavingWithoutChoosing('job_elegido'), isFalse);

    FeedbackService.itineraryShown('job_descartado', 0, option);
    FeedbackService.itineraryDiscarded('job_descartado', reason: 'no_es_lo_que_pedi');
    expect(FeedbackService.leavingWithoutChoosing('job_descartado'), isFalse);
  });
}
