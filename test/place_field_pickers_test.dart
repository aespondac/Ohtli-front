import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/screens/admin/place_field_pickers.dart';

/// Verificación de lugares: el horario se arma con días y horas y las listas largas se eligen en una ventana.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('los días consecutivos van como rango y los sueltos con coma', () {
    expect(osmDays({0, 1, 2, 3, 4}), 'Mo-Fr');
    expect(osmDays({0, 2, 4}), 'Mo,We,Fr');
    expect(osmDays({5, 6, 0}), 'Mo,Sa-Su');
  });

  test('el horario queda en formato OSM, con días cerrados y 24 horas', () {
    final slots = [
      HoursSlot({0, 1, 2, 3, 4}, const TimeOfDay(hour: 9, minute: 0), const TimeOfDay(hour: 18, minute: 30)),
      HoursSlot({5}, const TimeOfDay(hour: 10, minute: 0), const TimeOfDay(hour: 14, minute: 0)),
      HoursSlot({6}, const TimeOfDay(hour: 0, minute: 0), const TimeOfDay(hour: 0, minute: 0), closed: true),
      HoursSlot({}, const TimeOfDay(hour: 1, minute: 0), const TimeOfDay(hour: 2, minute: 0)), // sin días: no cuenta
    ];
    expect(osmHours(slots), 'Mo-Fr 09:00-18:30; Sa 10:00-14:00; Su off');
    expect(osmHours(slots, always: true), '24/7');
  });

  Future<void> abrir(WidgetTester tester, Future<void> Function(BuildContext) onTap) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () => onTap(ctx), child: const Text('abrir')))),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('la ventana de opciones busca, marca y devuelve lo elegido', (tester) async {
    List<String>? out;
    await abrir(tester, (ctx) async {
      out = await pickFieldOptions(ctx,
          title: 'Usos del recinto', options: const ['museum', 'cafe', 'bar'], selected: const ['cafe', 'viejo'], labelOf: (o) => 'Op $o');
    });
    expect(find.text('2 elegidos'), findsOneWidget);
    expect(find.text('Op viejo'), findsOneWidget); // lo que ya estaba y no es opción se conserva
    await tester.enterText(find.byType(TextField), 'mus');
    await tester.pumpAndSettle();
    expect(find.text('Op cafe'), findsNothing);
    await tester.tap(find.text('Op museum'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    expect(out, ['cafe', 'viejo', 'museum']);
  });

  testWidgets('el horario se arma sin escribir el formato', (tester) async {
    String? out;
    await abrir(tester, (ctx) async => out = await buildOpeningHours(ctx, current: 'Mo-Su 10:00-20:00'));
    expect(find.textContaining('Ahora dice:'), findsOneWidget);
    expect(find.text('Mo-Fr 09:00-18:00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dia_0_5'))); // suma el sábado
    await tester.pumpAndSettle();
    expect(find.text('Mo-Sa 09:00-18:00'), findsOneWidget);
    await tester.tap(find.text('Usar este horario'));
    await tester.pumpAndSettle();
    expect(out, 'Mo-Sa 09:00-18:00');
  });

  testWidgets('abierto las 24 horas', (tester) async {
    String? out;
    await abrir(tester, (ctx) async => out = await buildOpeningHours(ctx));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar este horario'));
    await tester.pumpAndSettle();
    expect(out, '24/7');
  });
}
