import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/trip_intent_service.dart';
import 'package:othli_front/utils/itinerary_result.dart';

void main() {
  test('lee los lugares por confirmar del motor', () {
    final it = TripIntent.fromJson({
      'fields': {},
      'places': [
        {'poi_id': 'soumaya', 'name': 'Museo Soumaya'},
      ],
      'por_confirmar': [
        {
          'mencion': 'arte popular',
          'start': 20,
          'end': 32,
          'motivo': 'parte_del_nombre',
          'pregunta': '¿Te refieres a Museo de Arte Popular?',
          'candidatos': [
            {'poi_id': 'map', 'nombre': 'Museo de Arte Popular', 'categoria': 'museum', 'parecido': 0.8},
          ],
          'fuente': 'texto',
        },
        // Sin candidatos no hay nada que preguntar
        {'mencion': 'algo', 'candidatos': []},
      ],
    });
    expect(it.places.single.poiId, 'soumaya');
    final pc = it.placesToConfirm.single;
    expect(pc.mention, 'arte popular');
    expect(pc.question, '¿Te refieres a Museo de Arte Popular?');
    expect(pc.reason, 'parte_del_nombre');
    expect(pc.ids, {'map'});
    expect(pc.candidates.single.name, 'Museo de Arte Popular');
    expect((pc.start, pc.end), (20, 32));
  });

  test('sin por_confirmar la lista queda vacía y se conserva al quitar etiquetas', () {
    final it = TripIntent.fromJson({'fields': {}});
    expect(it.placesToConfirm, isEmpty);
    final withOne = TripIntent.fromJson({
      'fields': {},
      'por_confirmar': [
        {
          'mencion': 'sumaya',
          'candidatos': [
            {'poi_id': 'a', 'nombre': 'A'},
            {'poi_id': 'b', 'nombre': 'B'},
          ],
        },
      ],
    });
    expect(withOne.withoutKinds({'budget'}).placesToConfirm.single.ids, {'a', 'b'});
  });

  test('nota de por qué hay menos de tres alternativas', () {
    expect(optionsNoteOf({'options_note': ' Te mostramos dos alternativas: otra repetía las mismas paradas. '}),
        'Te mostramos dos alternativas: otra repetía las mismas paradas.');
    expect(optionsNoteOf({'options_note': null}), isNull);
    expect(optionsNoteOf({'options_note': '  '}), isNull);
    expect(optionsNoteOf(null), isNull);
    expect(optionsCountLabel(1), '1 alternativa');
    expect(optionsCountLabel(2), '2 alternativas');
  });
}
