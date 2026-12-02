import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/schedule_service.dart';

PlaceSection place(String id, {String? poi, double? lat = 19.43, String? arr, String? dep, double cost = 0, bool unplanned = false}) =>
    PlaceSection(
      id: id,
      title: 'Lugar $id',
      description: '',
      rating: 0,
      mainPhotoUrl: '',
      secondaryPhotoUrls: const [],
      cost: cost,
      lat: lat,
      lng: lat == null ? null : -99.13,
      arrivalTime: arr,
      departureTime: dep,
      poiId: poi,
      unplanned: unplanned,
    );

void main() {
  group('Petición de recálculo', () {
    test('paradas en orden con estancia, precio y el traslado que ya tiene el viaje', () {
      final body = ScheduleService.buildRequest([
        place('a', poi: 'templo', arr: '10:00', dep: '11:15', cost: 95),
        TransferSection(id: 't', mode: 'transit', durationMins: 18, cost: 5),
        place('b', arr: '11:40', dep: '12:10'),
        place('x', unplanned: true),
        place('sin_ubicacion', lat: null),
      ], startTime: '10:00', travelDate: DateTime(2026, 12, 7))!;
      final stops = body['stops'] as List;
      expect(stops.length, 2);
      expect(stops[0]['poi_id'], 'templo');
      expect(stops[0]['stay_duration_mins'], 75);
      expect(stops[0]['price_mxn'], 95);
      expect(stops[0].containsKey('travel_time_from_prev_mins'), isFalse);
      expect(stops[1]['poi_id'], 'manual_b');
      expect(stops[1]['travel_time_from_prev_mins'], 18);
      expect(stops[1]['leg_mode'], 'transit');
      expect(body['travel_date'], '2026-12-07');
    });

    test('sin paradas con ubicación no hay petición', () {
      expect(ScheduleService.buildRequest([place('a', lat: null)], startTime: '10:00'), isNull);
    });
  });

  test('horario del motor y su aviso', () {
    final s = StopSchedule.fromJson({
      'arrival_time': '18:10', 'departure_time': '19:25', 'wait_mins': 0,
      'time_window': ['10:00', '18:00'], 'time_window_warning': true, 'warning_reason': 'arrives_after_closing',
    });
    expect(s.warningText, 'Cierra a las 18:00');
    expect(StopSchedule.fromJson({'time_window_warning': true, 'warning_reason': 'closed_that_day'}).warningText, 'Cerrado ese día');
    expect(StopSchedule.fromJson({'arrival_time': '10:00', 'departure_time': '11:00'}).warningText, isNull);

    final out = ScheduleService.apply([place('a', arr: '09:00', dep: '10:00')], {'a': s});
    expect((out.first as PlaceSection).arrivalTime, '18:10');
    expect((out.first as PlaceSection).departureTime, '19:25');
  });
}
