import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/services/feedback_service.dart';
import 'package:othli_front/widgets/discard_reason_sheet.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('la hoja devuelve el código del motivo elegido', (tester) async {
    String? got = 'sin respuesta';
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(onPressed: () async => got = await askDiscardReason(ctx), child: const Text('abrir')),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('¿Por qué no te convenció ninguna?'), findsOneWidget);
    expect(find.byType(ActionChip), findsNWidgets(FeedbackService.discardReasons.length));
    await tester.tap(find.byKey(const ValueKey('discard_lejos')));
    await tester.pumpAndSettle();
    expect(got, 'lejos');
  });

  testWidgets('Omitir devuelve null', (tester) async {
    String? got = 'sin respuesta';
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(onPressed: () async => got = await askDiscardReason(ctx), child: const Text('abrir')),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Omitir'));
    await tester.pumpAndSettle();
    expect(got, isNull);
  });
}
