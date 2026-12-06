import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/trip_intent_service.dart';
import 'package:othli_front/widgets/reading_questions.dart';

/// Razonador del Intérprete (/v1/trip-intent, feat/interprete-correcciones b7c2434 y 61d1a8c):
/// etiquetas de intereses con su tramo, preguntas para «Completa tu plan» y tramos que leyó Gemini.
const _texto = 'Salgo de Indios Verdes a cenar y termino en La Raza';

Map<String, dynamic> _respuesta({Object? interests, Object? questions}) => {
      'fields': {
        'origin': {'name': 'Indios Verdes', 'lat': 19.495, 'lng': -99.119},
        'destination': {'name': 'La Raza', 'lat': 19.469, 'lng': -99.137},
        'round_trip': true,
      },
      'spans': [
        {'start': 9, 'end': 22, 'kind': 'origin'},
        {'start': 44, 'end': 51, 'kind': 'destination'},
      ],
      'lectura_id': 'lec_123',
      'interests': ?interests,
      'questions': ?questions,
    };

const _idaYVuelta = {
  'id': 'q1',
  'kind': 'round_trip',
  'field': 'round_trip',
  'message': '¿Terminas en La Raza o regresas a Indios Verdes?',
  'start': 44,
  'end': 51,
  'mention': 'La Raza',
  'options': [
    {'label': 'Termino en La Raza', 'fields': {'round_trip': false}},
    {'label': 'Regreso a Indios Verdes', 'fields': {'round_trip': true, 'destination': null}},
  ],
};

const _traslado = {
  'id': 'q2',
  'kind': 'travel',
  'field': 'transport_mode',
  'message': 'Ir de Tlalpan a Azcapotzalco caminando son unos 30 km (unas 7 h). ¿Lo hacemos a pie o cambias el medio?',
  'minutes': 420,
  'options': [
    {'label': 'Cambiar el medio', 'edit': 'transport_mode'},
    {'label': 'Cambiar el horario', 'edit': 'schedule'},
    {'label': 'Dejarlo así'},
  ],
};

const _horario = {
  'id': 'q3',
  'kind': 'hours',
  'field': 'interests',
  'label': 'Museos',
  'start': 4,
  'end': 10,
  'mention': 'museos',
  'message': 'Los museos en Coyoacán no abren de 22:00 a 23:59. ¿Quito «Museos» o cambias el horario?',
  'options': [
    {'label': 'Quitar Museos', 'remove_interest': 'Museos'},
    {'label': 'Cambiar el horario', 'edit': 'schedule'},
  ],
};

const _duda = {
  'id': 'q1',
  'kind': 'ambiguous',
  'field': 'zone',
  'message': '¿Por qué zona quieres empezar?',
  'options': [
    {'label': 'Lo corrijo en mi texto', 'edit': 'text'},
    {'label': 'Así está bien'},
  ],
};

void main() {
  test('lee las etiquetas de intereses con su tramo, fuente y categorías', () {
    final it = TripIntent.fromJson(_respuesta(interests: [
      {'label': 'Restaurantes', 'start': 25, 'end': 30, 'text': 'cenar', 'source': 'gemini', 'categories': ['restaurant']},
      {'label': ''},
      'basura',
    ]));
    expect(it.interests, hasLength(1));
    final i = it.interests!.single;
    expect((i.label, i.start, i.end, i.text, i.source), ('Restaurantes', 25, 30, 'cenar', 'gemini'));
    expect(i.categories, ['restaurant']);
    expect(_texto.substring(i.start!, i.end!), 'cenar');
  });

  test('sin la llave interests queda null (el front usa sus palabras); con lista vacía, ninguna', () {
    expect(TripIntent.fromJson(_respuesta()).interests, isNull);
    expect(TripIntent.fromJson(_respuesta(interests: [])).interests, isEmpty);
  });

  test('lee las preguntas de los cuatro tipos con lo que hace cada opción', () {
    final qs = TripIntent.fromJson(_respuesta(questions: [_idaYVuelta, _traslado, _horario])).questions;
    expect([for (final q in qs) q.kind], ['round_trip', 'travel', 'hours']);
    final rt = qs[0];
    expect((rt.id, rt.field, rt.message, rt.start, rt.end, rt.mention),
        ('q1', 'round_trip', '¿Terminas en La Raza o regresas a Indios Verdes?', 44, 51, 'La Raza'));
    expect(_texto.substring(rt.start!, rt.end!), rt.mention);
    expect(rt.options[0].fields, {'round_trip': false});
    expect(rt.options[1].fields, {'round_trip': true, 'destination': null});
    expect(qs[1].minutes, 420);
    expect(qs[1].mention, isNull); // sin tramo
    expect([for (final o in qs[1].options) o.edit], ['transport_mode', 'schedule', null]);
    expect(qs[1].options[2].label, 'Dejarlo así');
    expect(qs[2].label, 'Museos');
    expect(qs[2].options[0].removeInterest, 'Museos');
    final duda = TripIntent.fromJson(_respuesta(questions: [_duda])).questions.single;
    expect((duda.kind, duda.field), ('ambiguous', 'zone'));
    expect([for (final o in duda.options) (o.label, o.edit)], [('Lo corrijo en mi texto', 'text'), ('Así está bien', null)]);
  });

  test('una pregunta de otro tipo o sin mensaje no se lee; hasta 3; sin id toma su lugar', () {
    final qs = TripIntent.fromJson(_respuesta(questions: [
      {'kind': 'otra', 'message': '¿Algo?'},
      {'kind': 'round_trip', 'message': '  '},
      {..._duda, 'id': null},
      _idaYVuelta,
      _traslado,
      _horario,
    ])).questions;
    expect([for (final q in qs) q.id], ['q3', 'q1', 'q2']);
    expect(TripIntent.fromJson(_respuesta()).questions, isEmpty);
  });

  test('lo dejado como texto quita la pregunta que ya no aplica y conserva las etiquetas', () {
    final it = TripIntent.fromJson(_respuesta(
        interests: [{'label': 'Restaurantes', 'start': 25, 'end': 30}], questions: [_idaYVuelta, _traslado, _horario]));
    expect([for (final q in it.withoutKinds({'destination'}).questions) q.kind], ['travel', 'hours']);
    expect([for (final q in it.withoutKinds({'transport'}).questions) q.kind], ['round_trip', 'hours']);
    expect([for (final q in it.withoutKinds({'schedule'}).questions) q.kind], ['round_trip', 'travel']);
    expect(it.withoutKinds({'budget'}).questions, hasLength(3));
    expect(it.withoutKinds({'destination'}).interests!.single.label, 'Restaurantes');
  });

  test('solo se muestran las opciones que la vista sabe aplicar', () {
    final qs = TripIntent.fromJson(_respuesta(questions: [
      {
        ..._horario,
        'options': [
          {'label': 'Quitar Inventada', 'remove_interest': 'Inventada'},
          {'label': 'Cambiar el horario', 'edit': 'schedule'},
        ],
      },
      {
        ..._traslado,
        'options': [
          {'label': 'Cambiar el presupuesto', 'edit': 'budget'},
          {'label': 'Otro final', 'fields': {'round_trip': false, 'destination': {'name': 'Otro'}}},
          {'label': 'Solo fecha', 'fields': {'travel_date': '2026-12-07'}},
        ],
      },
      {..._duda, 'options': []},
    ])).questions;
    final usable = usableQuestions(qs);
    // La de horario se queda solo con «Cambiar el horario»; la de traslado y la duda sin opciones no
    // se podrían contestar, así que no se muestran
    expect([for (final q in usable) q.kind], ['hours']);
    expect([for (final o in usable[0].options) o.label], ['Cambiar el horario']);
    expect(usableQuestions(TripIntent.fromJson(_respuesta(questions: [_idaYVuelta, _traslado, _horario])).questions)
        .map((q) => q.options.length), [2, 3, 2]);
    expect(usableQuestions(TripIntent.fromJson(_respuesta(questions: [_duda])).questions).single.options, hasLength(2));
  });

  test('la pregunta caduca si el texto ya no dice su mención en ese tramo', () {
    final qs = TripIntent.fromJson(_respuesta(questions: [_idaYVuelta, _traslado])).questions;
    final rt = qs[0], viaje = qs[1];
    expect(questionStillApplies(rt, _texto), isTrue);
    // Sin acentos ni mayúsculas cuenta igual, como «¿Te refieres a X?»
    expect(questionStillApplies(rt, _texto.replaceFirst('La Raza', 'la raza')), isTrue);
    expect(questionStillApplies(rt, _texto.replaceFirst('La Raza', 'Tacuba')), isFalse);
    expect(questionStillApplies(rt, 'Salgo de Indios Verdes'), isFalse); // el tramo ya no cabe
    // Sin mención (travel) sigue en pie aunque cambie el texto
    expect(questionStillApplies(viaje, 'otro texto'), isTrue);
  });

  test('los tramos que leyó Gemini llegan como los de las reglas', () {
    final it = TripIntent.fromJson({
      ..._respuesta(),
      'spans': [
        {'start': 9, 'end': 22, 'kind': 'origin', 'value': 'Indios Verdes', 'source': 'gemini'},
        {'start': 44, 'end': 51, 'kind': 'destination', 'value': 'La Raza', 'source': 'gemini'},
        {'start': 0, 'end': 5, 'kind': 'schedule', 'value': {'start': '18:00', 'end': '22:00'}, 'source': 'gemini'},
        {'start': 6, 'end': 8, 'kind': 'round_trip', 'value': true, 'source': 'gemini'},
      ],
    });
    expect([for (final sp in it.spans) (sp.kind, sp.start, sp.end)],
        [('origin', 9, 22), ('destination', 44, 51), ('schedule', 0, 5), ('round_trip', 6, 8)]);
    expect(it.spans[1].value, 'La Raza');
    expect(it.spans[2].value, {'start': '18:00', 'end': '22:00'});
  });
}
