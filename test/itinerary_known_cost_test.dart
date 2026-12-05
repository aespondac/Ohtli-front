import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/utils/itinerary_result.dart';

void main() {
  test('el precio de una parada solo cuenta si es dato', () {
    expect(stopKnownPrice({'price_mxn': 90, 'price_is_estimate': false}), 90);
    expect(stopKnownPrice({'price_mxn': 0, 'price_is_estimate': false}), 0);
    // Estimado por categoría o sin la marca: no es dato
    expect(stopKnownPrice({'price_mxn': 220, 'price_is_estimate': true}), isNull);
    expect(stopKnownPrice({'price_mxn': 220}), isNull);
    expect(stopKnownPrice({'price_is_estimate': false}), isNull);
  });

  test('el costo de la alternativa suma solo lo conocido y cuenta lo que falta', () {
    final option = {
      'total_transport_cost_mxn': 10,
      'route': [
        {'price_mxn': 90, 'price_is_estimate': false},
        {'price_mxn': 220, 'price_is_estimate': true},
        {'price_mxn': 0, 'price_is_estimate': false},
      ],
    };
    final c = optionKnownCost(option);
    expect(c.known, 100);
    expect(c.unknown, 1);
    expect(optionCostLabel(c), 'Desde \$100 MXN');
  });

  test('etiqueta del costo', () {
    expect(optionCostLabel((known: 150, unknown: 0)), '\$150 MXN');
    expect(optionCostLabel((known: 0, unknown: 0)), 'Gratis');
    expect(optionCostLabel((known: 0, unknown: 2)), isNull);
    expect(optionKnownCost({}).unknown, 0);
  });
}
