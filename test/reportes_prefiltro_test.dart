import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/place_feedback_page.dart';
import 'package:othli_front/services/place_candidates_service.dart';
import 'package:othli_front/services/place_feedback_service.dart';

/// «Reportes de lugares» es solo un prefiltro: el reporte se manda a «Lugares por verificar», donde se
/// compara con la ficha completa y se decide. Motor: api/admin_places.send_report_to_review.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  PlaceFeedback rep({String status = kFeedbackPending, List<PlaceIssue>? issues}) => PlaceFeedback(
        id: 'yTSTCHzm6Legtl9q9EJ3',
        type: kFeedbackReport,
        poiId: 'osm_1219433710',
        poiName: 'Rico Club',
        by: 'u1',
        byName: 'Ana',
        status: status,
        issues: issues ??
            [
              PlaceIssue(field: 'photo', kind: kIssueWrong, options: const ['Está desactualizada']),
            ],
      );

  Future<void> card(WidgetTester tester, PlaceFeedback f, {VoidCallback? onApprove, VoidCallback? onRemove}) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlaceFeedbackCard(
          feedback: f,
          busyLabel: null,
          onApprove: onApprove ?? () {},
          onReject: () {},
          onRemovePlace: onRemove ?? () {},
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('un reporte pendiente se manda a revisar: ya no se aprueba en la bandeja', (tester) async {
    var sent = 0;
    await card(tester, rep(), onApprove: () => sent++);
    expect(find.text('Aprobar'), findsNothing);
    expect(find.text('Rechazar'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('send_to_review')));
    expect(sent, 1);
  });

  testWidgets('«Eliminar del catálogo» solo cuando dijeron que cerró, se mudó o no existe', (tester) async {
    await card(tester, rep());
    expect(find.byKey(const ValueKey('remove_place')), findsNothing);
    await card(
      tester,
      rep(issues: [PlaceIssue(field: 'closed', kind: kIssueWrong, extra: const {'status': 'definitivo'})]),
    );
    expect(find.byKey(const ValueKey('remove_place')), findsOneWidget);
  });

  testWidgets('el que está en revisión dice dónde se decide y no ofrece botones', (tester) async {
    await card(tester, rep(status: kFeedbackInReview));
    expect(find.text('En revisión'), findsOneWidget);
    expect(find.textContaining('Se decide en «Lugares por verificar»'), findsOneWidget);
    expect(find.byKey(const ValueKey('send_to_review')), findsNothing);
    expect(find.text('Rechazar'), findsNothing);
  });

  test('estado en revisión y «cerró» en el modelo', () {
    expect(rep(status: kFeedbackInReview).inReview, isTrue);
    expect(rep(status: kFeedbackInReview).pending, isFalse); // sale de la bandeja de pendientes
    expect(rep().reportsClosed, isFalse);
    expect(rep(issues: [PlaceIssue(field: 'closed', kind: kIssueWrong)]).reportsClosed, isTrue);
  });

  test('«Lugares por verificar» nombra al agente y el motivo de la comunidad', () {
    expect(kAgentNames['comunidad'], 'Comunidad');
    expect(kCandidateReasons['reporte_comunidad'], 'Reporte de la comunidad');
  });
}
