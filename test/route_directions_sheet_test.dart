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
    await tester.scrollUntilVisible(find.textContaining('Toma Metro 2 dirección Tasqueña'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Toma Metro 2 dirección Tasqueña'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('baja en Insurgentes (5 paradas)'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('baja en Insurgentes (5 paradas)'), findsOneWidget);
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

  testWidgets('si no hubo ruta solo en Metro, lo avisa', (tester) async {
    await tester.pumpWidget(host(view(() async => DirectionsResult(parseDirectionsResult(sampleTransit()), widenedTransit: true))));
    await tester.pumpAndSettle();
    expect(find.textContaining('No hay ruta solo en metro'), findsOneWidget);
  });
}
