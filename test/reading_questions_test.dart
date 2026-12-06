import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/services/trip_intent_service.dart';
import 'package:othli_front/widgets/ohtli_ui.dart';
import 'package:othli_front/widgets/reading_questions.dart';

/// Preguntas de la lectura en «Completa tu plan».
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  const idaYVuelta = IntentQuestion('q1', 'round_trip', '¿Terminas en La Raza o regresas a Indios Verdes?',
      start: 44,
      end: 51,
      mention: 'La Raza',
      options: [
        IntentQuestionOption('Termino en La Raza', fields: {'round_trip': false}),
        IntentQuestionOption('Regreso a Indios Verdes', fields: {'round_trip': true, 'destination': null}),
      ]);
  const duda = IntentQuestion('q2', 'ambiguous', '¿Por qué zona quieres empezar?', options: [
    IntentQuestionOption('Lo corrijo en mi texto', edit: 'text'),
    IntentQuestionOption('Así está bien'),
  ]);

  Future<List<String>> pump(WidgetTester tester, Map<String, int> answers) async {
    final log = <String>[];
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReadingQuestionsList(
          questions: const [idaYVuelta, duda],
          answers: answers,
          onAnswer: (q, i) => log.add('${q.id}:$i'),
        ),
      ),
    ));
    return log;
  }

  testWidgets('muestra lo que escribió, la pregunta y sus opciones; avisa cuál se eligió', (tester) async {
    final log = await pump(tester, const {});
    expect(find.text('Escribiste «La Raza».'), findsOneWidget);
    expect(find.text('¿Terminas en La Raza o regresas a Indios Verdes?'), findsOneWidget);
    await tester.tap(find.text('Regreso a Indios Verdes'));
    await tester.tap(find.text('Lo corrijo en mi texto'));
    expect(log, ['q1:1', 'q2:0']);
  });

  testWidgets('la opción elegida se ve marcada', (tester) async {
    await pump(tester, const {'q1': 1, 'q2': 1});
    final chips = tester.widgetList<OhtliChoiceChip>(find.byType(OhtliChoiceChip)).toList();
    expect({for (final c in chips) c.label: c.selected}, {
      'Termino en La Raza': false,
      'Regreso a Indios Verdes': true,
      'Lo corrijo en mi texto': false,
      'Así está bien': true,
    });
  });

  testWidgets('sin mención no dice «Escribiste»', (tester) async {
    await pump(tester, const {});
    expect(find.textContaining('Escribiste'), findsOneWidget); // solo la de ida y vuelta
    expect(find.text('¿Por qué zona quieres empezar?'), findsOneWidget);
  });
}
