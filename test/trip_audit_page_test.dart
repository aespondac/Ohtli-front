import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/trip_audit_page.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('el detalle de auditoría muestra pedido, causas y registro por agente', (tester) async {
    final data = {
      'job_id': 'job_x',
      'has_audit': true,
      'findings': [
        {'code': 'ZONA_PEDIDA_IGNORADA', 'severity': 'alta', 'agent': 'comparador',
         'message': 'Se pidió Centro Histórico, pero ninguna alternativa pasa por ahí.', 'evidence': {'zonas': ['Centro Histórico']}},
        {'code': 'TEXTO_SIN_IA', 'severity': 'media', 'agent': 'recomendador', 'message': 'Plantilla.', 'evidence': {}},
      ],
      'job': {
        'status': 'completed',
        'created_at': '2026-12-01T10:00:00Z',
        'request': {'mood_text': 'quiero ir al centro', 'budget': 500, 'transport_mode': 'mixto'},
        'result': {'options': [
          {'editorial_headline': 'De A a B', 'narration_source': 'llm', 'route_rationale': 'Empieza cerca.',
           'route': [{'name': 'Museo A', 'category': 'museum', 'arrival_time': '10:00', 'travel_time_from_prev_mins': 12,
                      'selection_origin': 'relleno'}]},
        ]},
      },
      'audit': {
        'pipeline': {
          'intent': {'source': 'gemini', 'categories': ['museum', 'bar'], 'added_by_llm': ['bar'], 'zones': ['Centro Histórico'],
                     'avoid_categories': [], 'daypart': 'noche', 'zone_source': 'catalogo', 'start': '10:00', 'end': '14:00',
                     'pace': 'relajado', 'companions': 'ninos'},
          'zone_search': {'zona': 'Centro Histórico', 'radius_km': 3.1, 'km_desde_inicio': 6.6},
        },
        'comparador': {'catalog_total': 900, 'candidates': 40, 'selected': 36,
                       'drops': {'fuera_de_la_zona': 700, 'precio_mayor_al_presupuesto': 20},
                       'intent': {'categories': ['museum'], 'catalog': 30, 'unmatched_terms': ['jazz'], 'candidates': 10, 'drops': {'fuera_de_la_zona': 20},
                                  'examples': [{'name': 'Museo lejano', 'reason': 'fuera_de_la_zona'}]}},
        'generador': {'matrix_provider': 'OSRM table foot (x)', 'matrix_estimated': false, 'mode': 'mixto', 'profile': 'foot',
                      'reach': {'max_min': 30, 'kept': 20, 'dropped': 16, 'intent_dropped': 3},
                      'themes': {'patrimonio': {'knapsack_ids': ['a', 'b'], 'route_ids': ['a'], 'closed_in_window': 1,
                                                'omitted': [{'name': 'B', 'reason': 'cerrado_en_la_jornada'}]}}},
        'options': [{'narration_source': 'llm', 'budget_used_pct': 40, 'travel_matrix_provider': 'OSRM',
                     'llm_calls': [{'attempt': 1, 'location': 'global', 'error': '429'}, {'attempt': 2, 'ok': true, 'ms': 900, 'raw': '{}'}],
                     'llm_prompt': 'prompt'}],
      },
      'events': [{'type': 'itinerary_chosen', 'option_index': 0, 'ts': '2026-12-01T10:05:00Z'}],
    };
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TripAuditDetail(data: data))));
    await tester.pump();
    expect(find.textContaining('Centro Histórico'), findsWidgets);
    expect(find.text('Causas probables'), findsOneWidget);
    expect(find.textContaining('relleno'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Cómo se entendió el pedido'), 300);
    expect(find.textContaining('Gemini + reglas'), findsOneWidget);
    expect(find.textContaining('radio 3.1 km'), findsOneWidget);
    expect(find.textContaining('un lugar del catálogo'), findsOneWidget);
    expect(find.textContaining('10:00 – 14:00'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Comparador'), 300);
    expect(find.textContaining('700 fuera de la zona'), findsOneWidget);
    expect(find.textContaining('jazz'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('intento 1'), 300);
    expect(find.textContaining('intento 1 global'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('itinerary_chosen'), 300);
    expect(find.textContaining('alternativa 1'), findsWidgets);
  });
}
