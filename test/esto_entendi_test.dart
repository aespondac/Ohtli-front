import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/services/trip_intent_service.dart';
import 'package:othli_front/utils/itinerary_result.dart';
import 'package:othli_front/widgets/understood_line.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('la lectura trae el relleno del motor: un dato por campo, solo campos conocidos y con texto', () {
    final it = TripIntent.fromJson({
      'fields': {},
      'relleno': [
        {'campo': 'transport_mode', 'valor': 'transit', 'texto': 'En transporte público', 'fuente': 'habitual'},
        {'campo': 'schedule', 'valor': '10:00-17:30', 'texto': 'de 10:00 a 17:30', 'fuente': 'defecto'},
        {'campo': 'transport_mode', 'valor': 'walking', 'texto': 'A pie', 'fuente': 'defecto'},
        {'campo': 'otro_campo', 'valor': 1, 'texto': 'x', 'fuente': 'defecto'},
        {'campo': 'limit', 'valor': 300, 'texto': ' ', 'fuente': 'defecto'},
        'basura',
      ],
    });
    expect([for (final f in it.fills) f.field], ['transport_mode', 'schedule']);
    expect(it.fills.first.text, 'En transporte público');
    expect(it.fills.first.source, 'habitual');
    expect(it.fills.last.times, ('10:00', '17:30'));
    // La fuente: habitual, texto (deducido de sus palabras) o defecto; una desconocida es defecto.
    IntentFill src(Object? fuente) =>
        IntentFill.fromJson({'campo': 'schedule', 'valor': ['15:00', '22:00'], 'texto': 'de 15:00 a 22:00', 'fuente': fuente})!;
    expect(src('texto').source, 'texto');
    expect(src('texto').times, ('15:00', '22:00'));
    expect(src('otra').source, 'defecto');
    expect(src(null).source, 'defecto');
    // Un motor que todavía no lo manda: lista vacía, nada que mostrar.
    expect(TripIntent.fromJson({'fields': {}}).fills, isEmpty);
    // Lo que la persona dejó como texto no borra el relleno.
    expect(it.withoutKinds({'budget'}).fills.length, 2);
  });

  test('el horario del relleno se lee en sus tres formas y se descarta si no son dos horas', () {
    IntentFill f(Object? v) => IntentFill('schedule', v, 'x', 'defecto');
    expect(f('9:00 – 18:30').times, ('9:00', '18:30'));
    expect(f(['10:00', '17:30']).times, ('10:00', '17:30'));
    expect(f({'start_time': '14:00', 'end_time': '19:00'}).times, ('14:00', '19:00'));
    expect(f('por la tarde').times, isNull);
    expect(f('25:00-26:00').times, isNull);
    expect(f(null).times, isNull);
  });

  test('etiquetas de un pedido: el campo tags o, en uno viejo, la línea «Intereses:»', () {
    expect(tagsOfRequest({'mood_text': 'Un día de jazz', 'tags': ['Museos', ' Antojitos ']}), ['Museos', 'Antojitos']);
    expect(tagsOfRequest({'mood_text': 'Un día de jazz\nIntereses: Museos, Antojitos'}), ['Museos', 'Antojitos']);
    expect(tagsOfRequest({'mood_text': 'Intereses: Museos'}), ['Museos']);
    // «Intereses:» a media frase es texto de la persona, no la línea que pegaba la app.
    expect(tagsOfRequest({'mood_text': 'Mis Intereses: el cine'}), isEmpty);
    expect(tagsOfRequest({'mood_text': 'Un día de jazz'}), isEmpty);
    expect(tagsOfRequest(null), isEmpty);
    expect(descriptionOfRequest({'mood_text': 'Un día de jazz\nIntereses: Museos'}), 'Un día de jazz');
  });

  testWidgets('«Esto entendí»: una línea con sus partes; tocar una la abre', (tester) async {
    final opened = <String>[];
    tester.view.physicalSize = const Size(380, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: UnderstoodLine(parts: [
          UnderstoodPart('transport_mode', 'En transporte público', onTap: () => opened.add('transport_mode')),
          UnderstoodPart('schedule', 'de 10:00 a 17:30', onTap: () => opened.add('schedule')),
          const UnderstoodPart('zone', 'zona Tlalpan'),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('ESTO ENTENDÍ'), findsOneWidget);
    expect(find.text('zona Tlalpan'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('understood_schedule')));
    expect(opened, ['schedule']);
    // Lo que no se puede cambiar aquí no es un botón.
    expect(find.byKey(const ValueKey('understood_zone')), findsOneWidget);
    expect(tester.widget(find.byKey(const ValueKey('understood_zone'))), isA<Text>());
  });

  test('varias zonas: todas, en orden, sin repetir y sin la del inicio o el final', () {
    expect(zonasEntendidas([('zone', 'Coyoacán'), ('budget', '300'), ('zone', 'San Ángel')]), ['Coyoacán', 'San Ángel']);
    expect(zonasEntendidas([('zone', 'Xochimilco'), ('zone', 'Coyoacán'), ('zone', 'Tlalpan'), ('destination', 'Tlalpan')]),
        ['Xochimilco', 'Coyoacán']);
    expect(zonasEntendidas([('zone', 'Roma'), ('zone', ' Roma '), ('zone', null), ('zone', '')]), ['Roma']);
    expect(textoZonas(['Roma']), 'zona Roma');
    expect(textoZonas(['Coyoacán', 'San Ángel']), 'zonas Coyoacán y San Ángel');
    expect(textoZonas(['Polanco', 'Chapultepec', 'Roma']), 'zonas Polanco, Chapultepec y Roma');
  });

  testWidgets('sin partes no dibuja nada', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: UnderstoodLine(parts: []))));
    expect(find.text('ESTO ENTENDÍ'), findsNothing);
  });
}
