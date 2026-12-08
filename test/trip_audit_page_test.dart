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
    // Sin cronología del motor, abre en las causas probables.
    expect(find.text('Causas probables'), findsOneWidget);
    expect(find.textContaining('Centro Histórico'), findsWidgets);
    await tester.tap(find.text('Alternativas (1)'));
    await tester.pump();
    expect(find.textContaining('relleno'), findsOneWidget);
    await tester.tap(find.text('Registro'));
    await tester.pump();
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

  Map<String, dynamic> conCronologia() => {
    'job_id': 'job_y',
    'has_audit': true,
    'findings': [
      {'code': 'POCAS_PARADAS', 'severity': 'media', 'agent': 'generador', 'message': 'Una sola parada.', 'evidence': {}},
    ],
    'job': {
      'status': 'completed',
      'created_at': '2026-12-07T20:19:35Z',
      'request': {'mood_text': 'un museo y un café', 'budget': 1000, 'transport_mode': 'walking'},
      'result': {'options': []},
    },
    'audit': {},
    'events': [],
    'timeline': {
      'total_ms': 59000,
      'tiempos_exactos': false,
      'resumen': {'mensajes': 2, 'negados': 1, 'decisiones': 2, 'vueltas': 1, 'vueltas_conservadas': 0},
      'etapas': [
        {'id': 'comparador', 'nombre': 'Comparador', 'ms': 24000, 'desde_ms': 1800, 'pasos': 2, 'tono': 'aviso', 'hallazgos': [], 'incluye': 'interprete'},
        {'id': 'evaluador', 'nombre': 'Evaluador', 'ms': 21000, 'desde_ms': 30600, 'pasos': 3, 'tono': 'mal', 'hallazgos': []},
      ],
      'pasos': [
        {'n': 1, 'etapa': 'comparador', 'agente': 'comparador', 'tipo': 'decision', 'tono': 'ok', 'titulo': 'Amplió el radio para museum',
         'detalle': '1 → 5 lugares', 'datos': {'factor': 2.5}},
        {'n': 2, 'etapa': 'comparador', 'agente': 'comparador', 'para': 'generador', 'tipo': 'entrega', 'tono': 'ok',
         'titulo': 'Entrega 91 candidatos', 'ms': 24000},
        {'n': 3, 'etapa': 'evaluador', 'agente': 'evaluador', 'tipo': 'decision', 'tono': 'neutro', 'titulo': 'Vuelta 1: eligió «corregir candidatos»',
         'vuelta': 1, 't_ms': 30600,
         'opciones': [
           {'nombre': 'acortar estancias', 'valor': 33.0, 'elegida': false},
           {'nombre': 'corregir candidatos', 'valor': 31.2, 'elegida': true},
         ]},
        {'n': 4, 'etapa': 'evaluador', 'agente': 'generador', 'para': 'comparador', 'tipo': 'mensaje', 'tono': 'aviso', 'vuelta': 1,
         'titulo': 'Pide quitar lugares de camino que desvían',
         'respuesta': {'tono': 'aviso', 'titulo': 'Se niega', 'detalle': 'todos los lugares de camino medidos guían'}},
        {'n': 5, 'etapa': 'evaluador', 'agente': 'evaluador', 'tipo': 'resultado', 'tono': 'mal', 'vuelta': 1,
         'titulo': 'Vuelta 1: no mejoró, se queda con la versión anterior', 'detalle': 'gravedad 34 → 38.75', 'ms': 9771},
      ],
    },
  };

  Future<void> abrir(WidgetTester tester, {Size size = const Size(900, 1400)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TripAuditDetail(data: conCronologia()))));
    await tester.pump();
  }

  testWidgets('con cronología abre en ella: etapas, decisiones con lo considerado y mensajes con su respuesta', (tester) async {
    await abrir(tester);
    expect(find.text('59.0 s'), findsOneWidget);
    expect(find.text('mensajes entre agentes · 1 negado'), findsOneWidget);
    expect(find.text('Comparador (con el Intérprete)'), findsOneWidget);
    expect(find.textContaining('Tiempos estimados'), findsOneWidget);
    expect(find.text('Vuelta 1: eligió «corregir candidatos»'), findsOneWidget);
    expect(find.text('Lo que consideró (utilidad)'), findsOneWidget);
    expect(find.text('acortar estancias'), findsOneWidget);
    expect(find.text('Pide quitar lugares de camino que desvían'), findsOneWidget);
    expect(find.textContaining('se niega: ', findRichText: true), findsOneWidget);
    expect(find.text('Causas probables'), findsNothing); // en ancho angosto, las causas van en su pestaña
    await tester.tap(find.text('Ver datos'));
    await tester.pump();
    expect(find.textContaining('"factor": 2.5'), findsOneWidget);
  });

  testWidgets('los filtros dejan solo mensajes o solo una etapa', (tester) async {
    await abrir(tester);
    await tester.tap(find.text('Mensajes y entregas'));
    await tester.pump();
    expect(find.text('Entrega 91 candidatos'), findsOneWidget);
    expect(find.text('Pide quitar lugares de camino que desvían'), findsOneWidget);
    expect(find.text('Amplió el radio para museum'), findsNothing);
    await tester.tap(find.text('Todo'));
    await tester.tap(find.text('Evaluador').first); // la leyenda de la barra de etapas
    await tester.pump();
    expect(find.text('Solo Evaluador'), findsOneWidget);
    expect(find.text('Entrega 91 candidatos'), findsNothing);
    expect(find.text('Vuelta 1: no mejoró, se queda con la versión anterior'), findsOneWidget);
  });

  testWidgets('en pantalla ancha las causas acompañan a la cronología', (tester) async {
    await abrir(tester, size: const Size(1400, 1400));
    expect(find.text('Causas probables'), findsOneWidget);
    expect(find.text('Una sola parada.'), findsOneWidget);
    expect(find.text('Entrega 91 candidatos'), findsOneWidget);
  });
}
