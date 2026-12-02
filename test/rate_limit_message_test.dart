import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/itinerary_blackboard_service.dart';
import 'package:othli_front/services/place_review_service.dart';

void main() {
  group('Límite de rutas (429)', () {
    test('minutos y horas según Retry-After', () {
      expect(ItineraryBlackboardService.rateLimitMessage(null), contains('Espera un momento'));
      expect(ItineraryBlackboardService.rateLimitMessage(30), contains('1 minuto'));
      expect(ItineraryBlackboardService.rateLimitMessage(600), contains('10 minutos'));
      expect(ItineraryBlackboardService.rateLimitMessage(5 * 3600), contains('5 horas'));
    });

    test('la excepción usa el mensaje del límite', () {
      final e = ItineraryApiUnavailableException('job', message: ItineraryBlackboardService.rateLimitMessage(120));
      expect(e.toString(), contains('2 minutos'));
      expect(const ItineraryApiUnavailableException('job').toString(), ItineraryBlackboardService.apiUnavailableMessage);
    });
  });

  test('lugar en revisión desde la respuesta del motor', () {
    final p = PlaceUnderReview.fromJson({
      'poi_id': 'poi_1',
      'name': 'Museo X',
      'neg_recent': 30,
      'neg_baseline': 0.4,
      'neg_recent_new_share': 1.0,
      'feedback_boost': 1.03,
      'feedback_stable_boost': 1.03,
    });
    expect(p.name, 'Museo X');
    expect(p.recentNegatives, 30);
    expect(p.newAccountsShare, 1.0);
    expect(PlaceUnderReview.fromJson({'poi_id': 'poi_2'}).name, 'poi_2');
  });
}
