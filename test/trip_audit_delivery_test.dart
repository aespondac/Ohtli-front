import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/trip_audit_delivery.dart';
import 'package:othli_front/screens/admin/trip_audit_page.dart';
import 'package:othli_front/services/route_paths.dart';

/// Lo entregado en la auditoría (motor: core/entrega.py) y la lista con búsqueda y filtros.

const _origen = {'lat': 19.4326, 'lng': -99.1332};

// Del origen al norte pasando por las dos paradas, y de regreso.
final _ida = [
  for (var i = 0; i <= 20; i++) [19.4326 + 0.0005 * i, -99.1332],
];
final _geom = [..._ida, ..._ida.reversed.skip(1)];

Map<String, dynamic> _opcion({String id = 'opt_1', bool conTrazo = true}) => {
  'option_id': id,
  'editorial_headline': 'Del Zócalo a la Alameda',
  'start_time': '10:00',
  'end_time': '13:00',
  'transport_mode': 'mixto',
  'transport_mode_label': 'Mixto',
  'total_cost_mxn': 90,
  'total_transport_cost_mxn': 5,
  'total_duration_mins': 180,
  'limitations': ['hay un traslado de unos 40 minutos'],
  'final_leg': {'to': 'origin', 'mins': 20, 'km': 1.0, 'transport_mode': 'walking', 'transport_mode_label': 'A pie'},
  'route': [
    {
      'poi_id': 'a',
      'name': 'Café A',
      'category': 'cafe',
      'location': {'lat': 19.4376, 'lng': -99.1332},
      'arrival_time': '10:15',
      'departure_time': '11:00',
      'stay_duration_mins': 45,
      'transport_mode': 'transit',
      'transport_mode_label': 'Transporte público',
      'travel_time_from_prev_mins': 75,
      'travel_distance_from_prev_km': 0.6,
      'transport_cost_mxn': 5,
      'price_mxn': 90,
      'price_is_estimate': true,
      'selection_origin': 'relleno',
    },
    {
      'poi_id': 'b',
      'name': 'Museo B',
      'category': 'museum',
      'location': {'lat': 19.4426, 'lng': -99.1332},
      'arrival_time': '11:10',
      'departure_time': '12:30',
      'transport_mode': 'walking',
      'transport_mode_label': 'A pie',
      'travel_time_from_prev_mins': 10,
      'travel_distance_from_prev_km': 0.55,
    },
  ],
  if (conTrazo) 'trazo': {'path': encodePath(_geom), 'puntos': _geom.length, 'provider': 'OpenStreetMap / OSRM', 'profile': 'foot'},
};

Map<String, dynamic> _entrega() => {
  'version': 1,
  'fuente': 'auditoria',
  'solicitud': {'origin': _origen, 'destination': _origen, 'topology': 'anillo', 'origin_name': 'Zócalo'},
  'options': [_opcion(), _opcion(id: 'opt_2')..['editorial_headline'] = 'Segunda alternativa'],
  'options_filter': {
    'generated': 3,
    'delivered': 2,
    'removed': [
      {'option_id': 'opt_3', 'reason': 'duplicate'},
    ],
  },
};

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('lo entregado', () {
    test('usa la de la auditoría y si no, la arma con el trabajo (también request_local)', () {
      expect(auditDeliveryOf({'entrega': _entrega()})!['fuente'], 'auditoria');
      final job = {
        'request_local': {'origin': _origen, 'topology': 'anillo'},
        'result': {
          'options': [
            {..._opcion(conTrazo: false), 'osm_route_geometry': _geom},
          ],
          'options_note': 'Solo una cumple.',
        },
      };
      final d = auditDeliveryOf({'entrega': null, 'job': job})!;
      expect(d['fuente'], 'trabajo');
      expect(d['solicitud']['topology'], 'anillo');
      expect(d['options_note'], 'Solo una cumple.');
      expect(auditOptionGeometry(d['options'][0] as Map).length, _geom.length);
      expect(
        auditDeliveryOf({
          'job': {
            'result': {'options': []},
          },
        }),
        isNull,
      );
    });

    test('el trazo de la auditoría se lee de su polilínea', () {
      final g = auditOptionGeometry(_opcion());
      expect(g.length, _geom.length);
      expect(g.first[0], closeTo(19.4326, 1e-5));
      expect(auditOptionGeometry(_opcion(conTrazo: false)), isEmpty);
    });

    test('el mapa: cada tramo con su medio, igual que en el planificador', () {
      final pieces = auditOptionPieces(_entrega(), _opcion())!;
      final modes = pieces.map((p) => p.mode).toList();
      // Transporte público hasta A (se dibuja como metro), a pie hasta B y a pie de regreso.
      expect(modes.first, 'metro');
      expect(modes.skip(1).every((m) => m == 'walking'), isTrue);
      final ends = auditOptionEndpoints(_entrega(), _opcion());
      expect(ends.start!['name'], 'Zócalo');
      expect(ends.end!['lat'], ends.start!['lat']); // ida y vuelta
    });
  });

  group('lista', () {
    final job = {
      'job_id': 'job_1',
      'status': 'completed',
      'mood_text': 'Quiero un café y un museo en Coyoacán',
      'quien': {'user_id': 'u1', 'origen': 'persona', 'nombre': 'Ana López', 'usuario': 'anita'},
      'severity': {'alta': 0, 'media': 1, 'baja': 0},
    };

    test('busca por prompt o persona, sin acentos, con todas las palabras', () {
      expect(auditJobMatches(job, q: 'coyoacan CAFÉ'), isTrue);
      expect(auditJobMatches(job, q: 'lopez'), isTrue);
      expect(auditJobMatches(job, q: 'job_1'), isTrue);
      expect(auditJobMatches(job, q: 'museo xochimilco'), isFalse);
    });

    test('filtra por origen, estado y hallazgos', () {
      expect(auditJobMatches(job, origin: 'persona', state: 'entregado', onlyIssues: true), isTrue);
      expect(auditJobMatches(job, origin: 'labs'), isFalse);
      expect(auditJobMatches(job, origin: 'prueba,superusuario'), isFalse);
      expect(auditJobMatches(job, state: 'fallo'), isFalse);
      expect(
        auditJobMatches({
          ...job,
          'severity': {'alta': 0, 'media': 0},
        }, onlyIssues: true),
        isFalse,
      );
    });

    test('de quién fue el viaje y a qué hora', () {
      expect(auditWhoLabel(job['quien'] as Map<String, dynamic>), 'Ana López @anita');
      expect(auditWhoLabel({'origen': 'bateria', 'user_id': 'lab_esc_1'}), 'Batería de escenarios (lab_esc_1)');
      expect(auditWhoLabel({'origen': 'persona', 'user_id': 'u9'}), 'Persona sin perfil público (u9)');
      expect(auditWhoLabel(null, userId: 'u2'), 'u2');
      final local = DateTime.utc(2026, 12, 8, 6, 52, 16).toLocal();
      expect(auditDateTime('2026-12-08T06:52:16Z'), contains('${local.minute.toString().padLeft(2, '0')}:16'));
      expect(auditDateTime('2026-12-08T06:52:16Z'), contains('2026'));
    });
  });

  testWidgets('la auditoría muestra quién, a qué hora y las alternativas entregadas con su mapa', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = {
      'job_id': 'lab_x',
      'has_audit': true,
      'findings': [],
      'quien': {'user_id': 'lab_esc_1', 'origen': 'bateria'},
      'entrega': _entrega(),
      'job': {
        'status': 'completed',
        'created_at': '2026-12-08T06:52:16Z',
        'request_local': {'mood_text': 'café y museo', 'travel_date': '2026-12-12T12:00:00.000'},
        'result': {
          'options': [
            {'option_id': 'opt_1', 'route_rationale': 'Empieza cerca.'},
          ],
        },
      },
      'audit': {
        'options': [
          {'option_id': 'opt_1', 'travel_matrix_provider': 'OSRM table', 'budget_used_pct': 21.1},
        ],
      },
      'events': [],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TripAuditDetail(data: data)),
      ),
    );
    await tester.pump();
    expect(find.text('Batería de escenarios (lab_esc_1)'), findsOneWidget);
    expect(find.textContaining('Pedido el'), findsOneWidget);
    expect(find.text('Viaje para el sáb 12 dic'), findsOneWidget);
    expect(find.text('«café y museo»'), findsOneWidget);
    await tester.tap(find.text('Alternativas (2)'));
    await tester.pump();
    expect(find.text('Del Zócalo a la Alameda'), findsOneWidget);
    expect(find.textContaining('quitadas: opt_3 (repetida)'), findsOneWidget);
    expect(find.text('Café A'), findsOneWidget);
    expect(find.textContaining('Transporte público · 1 h 15 min'), findsOneWidget);
    expect(find.textContaining('\$90 estimado'), findsOneWidget);
    expect(find.textContaining('precio sin dato'), findsOneWidget);
    expect(find.text('hay un traslado de unos 40 minutos'), findsOneWidget);
    expect(find.textContaining('Regreso al inicio'), findsOneWidget);
    expect(find.textContaining('Orden: Empieza cerca.'), findsOneWidget);
    expect(find.textContaining('21.1 %'), findsOneWidget);
    expect(find.textContaining('Trazo de OpenStreetMap'), findsOneWidget);
    await tester.tap(find.textContaining('Alternativa 2'));
    await tester.pump();
    expect(find.text('Segunda alternativa'), findsOneWidget);
  });

  group('auditoría ágil', () {
    test('el renglón del índice se completa con su resumen cuando llega', () {
      final light = {
        'job_id': 'j1',
        'status': 'completed',
        'mood_text': 'Museos en Coyoacán y un café al final, ' * 8,
        'transport_mode': 'walking',
        'quien': {'origen': 'persona', 'user_id': 'u1', 'nombre': 'Ana'},
      };
      expect(auditRowHasSummary(light), isFalse);
      final row = auditMergeRow(light, {
        'job_id': 'j1',
        'mood_text': 'Museos en Coyoacán',
        'has_audit': true,
        'severity': {'alta': 0, 'media': 2, 'baja': 1},
        'headlines': ['De A a B'],
      });
      expect(auditRowHasSummary(row), isTrue);
      expect(auditRowHasIssues(row), isTrue);
      expect(row['mood_text'], light['mood_text']); // el prompt completo del índice
      expect(row['headlines'], ['De A a B']);
      expect(auditJobMatches(row, q: 'coyoacan cafe final', origin: 'persona'), isTrue);
      expect(
        auditRowHasIssues({
          'severity': {'alta': 0, 'media': 0, 'baja': 3},
        }),
        isFalse,
      );
      expect(auditModeLabel('walking'), 'A pie');
      expect(auditModeLabel('transit'), 'Metro / Metrobús');
      expect(auditModeLabel('otro'), 'otro');
    });

    test('guarda los últimos detalles, no los que siguen en curso', () {
      AuditCache.clear();
      AuditCache.keepBundle('a', {
        'job': {'status': 'completed'},
      });
      AuditCache.keepBundle('b', {
        'job': {'status': 'processing'},
      });
      expect(AuditCache.bundles.keys, ['a']);
      for (var i = 0; i < AuditCache.maxBundles + 5; i++) {
        AuditCache.keepBundle('x$i', {
          'job': {'status': 'error'},
        });
      }
      expect(AuditCache.bundles.length, AuditCache.maxBundles);
      expect(AuditCache.bundles.containsKey('a'), isFalse); // el más viejo sale primero
      AuditCache.clear();
    });

    testWidgets('el detalle muestra el encabezado antes de que llegue todo', (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final preview = auditPreviewBundle({
        'job_id': 'lab_y',
        'status': 'completed',
        'created_at': '2026-12-08T06:52:16Z',
        'mood_text': 'café y museo',
        'transport_mode': 'walking',
        'budget': 500,
        'travel_date': '2026-12-12T12:00:00.000',
        'options_count': 3,
        'quien': {'user_id': 'lab_esc_1', 'origen': 'bateria'},
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TripAuditDetail(data: preview, loading: true)),
        ),
      );
      await tester.pump();
      expect(find.text('«café y museo»'), findsOneWidget);
      expect(find.text('Batería de escenarios (lab_esc_1)'), findsOneWidget);
      expect(find.textContaining('Pedido el'), findsOneWidget);
      expect(find.text('Viaje para el sáb 12 dic'), findsOneWidget);
      expect(find.text('Pidió: A pie'), findsOneWidget);
      expect(find.text('3 alternativas'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('Trayendo la cronología'), findsOneWidget);
      expect(find.textContaining('Alternativas ('), findsNothing); // las pestañas llegan con el detalle
    });
  });
}
