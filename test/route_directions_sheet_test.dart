import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/services/route_directions.dart';
import 'package:othli_front/services/route_directions_web.dart';
import 'package:othli_front/widgets/route_directions_sheet.dart';

import 'route_directions_test.dart' show sampleTransit;

Widget host(Widget child) => MaterialApp(home: Scaffold(body: SizedBox(width: 420, height: 900, child: child)));

RouteDirectionsView view(Future<DirectionsResult> Function() loader, {String mode = 'metro', void Function(RouteOption)? onUse}) =>
    RouteDirectionsView(
      fromLabel: 'Zócalo',
      toLabel: 'Glorieta de Insurgentes',
      origin: '19.4326,-99.1332',
      destination: '19.4234,-99.1630',
      modeId: mode,
      loader: loader,
      onUseRoute: onUse,
    );

Finder asset(String name) =>
    find.byWidgetPredicate((w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == name);

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('muestra las rutas, sus etiquetas y el paso a paso de la elegida', (tester) async {
    RouteOption? used;
    await tester.pumpWidget(host(view(() async => DirectionsResult(parseDirectionsResult(sampleTransit())), onUse: (o) => used = o)));
    await tester.pumpAndSettle();
    expect(find.text('Cómo llegar'), findsOneWidget);
    expect(find.text('25 min'), findsOneWidget);
    expect(find.text('31 min'), findsOneWidget);
    expect(find.text('Más rápida'), findsOneWidget);
    expect(find.text('Menos caminata'), findsOneWidget);
    expect(find.text('Abrir en Google Maps'), findsOneWidget);
    // Elegir la ruta en Metro muestra sus tramos.
    await tester.tap(find.text('31 min'));
    await tester.pumpAndSettle();
    // El paso a paso queda debajo de las rutas: se desplaza hasta él.
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Metro Línea 2'), 200, scrollable: scroll);
    expect(find.text('Metro Línea 2'), findsOneWidget);
    // Señalética de Movilidad Integrada: logotipo del Metro, identificador de la línea y el
    // pictograma de la estación (Zócalo, con el nombre que manda Google).
    expect(asset('assets/mi/lineas/metro_2.png'), findsWidgets);
    expect(asset('assets/mi/estaciones/metro_2_zocalo.png'), findsOneWidget);
    expect(find.text('Dirección Tasqueña'), findsOneWidget);
    expect(find.text('1 parada · 7 min'), findsOneWidget);
    // Se baja en Pino Suárez y ahí se cambia a la Línea 1.
    await tester.scrollUntilVisible(find.text('Transbordo a '), 200, scrollable: scroll);
    expect(find.text('Transbordo a '), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Metro Línea 1'), 200, scrollable: scroll);
    expect(find.text('Dirección Observatorio'), findsOneWidget);
    expect(find.text('5 paradas · 15 min'), findsOneWidget);
    expect(find.text('Insurgentes'), findsOneWidget);
    expect(asset('assets/mi/sistemas/metro.png'), findsWidgets);
    expect(asset('assets/mi/lineas/metro_1.png'), findsWidgets);
    expect(asset('assets/mi/estaciones/metro_1_insurgentes.png'), findsOneWidget);
    expect(find.textContaining('Movilidad Integrada (SEMOVI)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Usar esta ruta'));
    expect(used?.durationMins, 31);
    expect(tester.takeException(), isNull);
  });

  testWidgets('una ruta a pie se muestra sin errores de diseño', (tester) async {
    final walk = parseDirectionsResult({
      'routes': [
        {
          'summary': 'Av. Francisco I. Madero',
          'legs': [
            {
              'distance': {'value': 335, 'text': '335 m'},
              'duration': {'value': 300, 'text': '5 min'},
              'steps': [
                {
                  'travel_mode': 'WALKING',
                  'instructions': 'Dirígete al <b>oeste</b> por <b>Av. Francisco I. Madero</b>',
                  'distance': {'value': 335, 'text': '335 m'},
                  'duration': {'value': 300, 'text': '5 min'},
                },
              ],
            },
          ],
        },
      ],
    });
    await tester.pumpWidget(host(view(() async => DirectionsResult(walk), mode: 'walking')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Por Av. Francisco I. Madero'), findsOneWidget);
    expect(find.textContaining('Dirígete al oeste'), findsOneWidget);
  });

  testWidgets('sin rutas o sin servicio, queda el enlace a Google Maps', (tester) async {
    await tester.pumpWidget(host(view(() async => throw const DirectionsException(DirectionsFailure.noRoutes, 'x'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('no encontró una ruta en metro'), findsOneWidget);
    expect(find.text('Abrir en Google Maps'), findsOneWidget);

    await tester.pumpWidget(host(KeyedSubtree(
        key: const ValueKey('bici'), child: view(() async => throw const DirectionsException(DirectionsFailure.unavailable, 'x'), mode: 'bike'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('No pudimos traer las indicaciones'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('una ruta de Ohtli y una de Google Maps, cada una con su origen', (tester) async {
    final engine = parseEngineRoute({
      'profile': 'transit',
      'provider': 'GTFS de la CDMX (2026-02-16)',
      'transit': [
        {'system': 'Metro', 'line': 'Metro Línea 2', 'color': '#0071C1', 'headsign': 'Cuatro Caminos', 'from': 'Allende', 'to': 'Hidalgo', 'stops': 2, 'ride_s': 123, 'headway_s': 180},
      ],
      'routes': [
        {'distance': 8130.0, 'duration': 1680.0, 'geometry': {'coordinates': []}},
      ],
      'steps': [
        {'instruction': 'Toma el Metro Línea 2', 'distance_m': 1256.2, 'duration_s': 213.0, 'name': 'Metro Línea 2'},
      ],
    })!;
    final google = parseDirectionsResult(sampleTransit()).first;
    await tester.pumpWidget(host(view(() async => DirectionsResult([engine, google]))));
    await tester.pumpAndSettle();
    // Solo «Ohtli» y «Google Maps» (hasta el 8-dic-2026 decía «Ohtli · gratis»).
    expect(find.text('Ohtli'), findsOneWidget);
    expect(find.textContaining('gratis'), findsNothing);
    expect(find.text('Google Maps'), findsOneWidget);
    // La primera (la de Ohtli) va elegida: su atribución es la de OpenStreetMap y el GTFS.
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.textContaining('OpenStreetMap'), 200, scrollable: scroll);
    expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    expect(find.textContaining('pasa cada 3 min'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('si no hubo ruta solo en Metro, lo avisa', (tester) async {
    await tester.pumpWidget(host(view(() async => DirectionsResult(parseDirectionsResult(sampleTransit()), widenedTransit: true))));
    await tester.pumpAndSettle();
    expect(find.textContaining('No hay ruta solo en metro'), findsOneWidget);
  });

  group('aviso de «Cómo llegar»', () {
    test('recuerda cada plan o viaje una vez y solo los más recientes', () {
      expect(rememberNoticeScope(const [], 'trip:a'), ['trip:a']);
      expect(rememberNoticeScope(const ['trip:a', 'plan:b'], 'trip:a'), ['plan:b', 'trip:a']);
      expect(rememberNoticeScope(const ['1', '2', '3'], '4', max: 3), ['2', '3', '4']);
    });

    testWidgets('sale la primera vez en cada plan o viaje, no las siguientes', (tester) async {
      DirectionsNotice.reset();
      addTearDown(DirectionsNotice.reset);
      var opened = 0;
      Future<void> press(String scope) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  await directionsNoticeOnce(context, scope);
                  opened++;
                },
                child: Text('Cómo llegar $scope'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('Cómo llegar $scope'));
        await tester.pumpAndSettle();
      }

      await press('trip:a');
      expect(find.text('Antes de ver cómo llegar'), findsOneWidget);
      expect(find.textContaining('Google Maps, un servicio externo'), findsOneWidget);
      expect(opened, 0, reason: 'la hoja espera a que se lea el aviso');
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(opened, 1);

      // Mismo viaje: directo a la hoja.
      await press('trip:a');
      expect(find.text('Antes de ver cómo llegar'), findsNothing);
      expect(opened, 2);

      // Otro plan: el aviso sale otra vez.
      await press('plan:b');
      expect(find.text('Antes de ver cómo llegar'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(opened, 3);
      expect(DirectionsNotice.seen('trip:a') && DirectionsNotice.seen('plan:b'), isTrue);
    });
  });
}
