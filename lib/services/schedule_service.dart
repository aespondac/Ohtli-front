import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/trip_model.dart';
import 'trip_transfers.dart';

/// Horario de una parada según el motor (POST /v1/itinerary/recalculate).
class StopSchedule {
  final String arrival;
  final String departure;
  final int waitMins;
  final List<String> window; // [abre, cierra]
  final String? warning; // closed_that_day | arrives_after_closing | leaves_after_closing

  const StopSchedule({required this.arrival, required this.departure, this.waitMins = 0, this.window = const [], this.warning});

  factory StopSchedule.fromJson(Map<String, dynamic> j) => StopSchedule(
        arrival: (j['arrival_time'] ?? '').toString(),
        departure: (j['departure_time'] ?? '').toString(),
        waitMins: (j['wait_mins'] as num?)?.toInt() ?? 0,
        window: [for (final w in (j['time_window'] as List? ?? const [])) w.toString()],
        warning: j['time_window_warning'] == true ? (j['warning_reason'] ?? 'arrives_after_closing').toString() : null,
      );

  /// Texto corto del problema ("Cierra a las 18:00").
  String? get warningText {
    switch (warning) {
      case null:
        return null;
      case 'closed_that_day':
        return 'Cerrado ese día';
      default:
        return window.length == 2 ? 'Cierra a las ${window[1]}' : 'Fuera de horario';
    }
  }
}

/// Recalcula los horarios de un viaje editado con el motor: respeta el orden de las paradas y los
/// traslados que ya tiene el viaje, y además revisa el horario de cada lugar el día del viaje.
class ScheduleService {
  static const String _primaryApiUrl = String.fromEnvironment('yollotlApiUrl', defaultValue: 'https://api-xluju5gywq-uc.a.run.app');
  static const String _secondaryApiUrl = 'https://api.ohtli.quest';

  /// Cuerpo de la petición a partir de las secciones del viaje (sin bifurcaciones). Solo entran
  /// las paradas planeadas con ubicación; devuelve null si no hay ninguna.
  @visibleForTesting
  static Map<String, dynamic>? buildRequest(List<TripSection> sections,
      {required String startTime, DateTime? travelDate, String? transportMode, int defaultStayMins = 60}) {
    final stops = <Map<String, dynamic>>[];
    TransferSection? pending;
    for (final s in sections) {
      if (s is TransferSection) {
        pending = s;
        continue;
      }
      if (s is! PlaceSection || s.unplanned || s.lat == null || s.lng == null) continue;
      final a = parseClockMinutes(s.arrivalTime);
      final d = parseClockMinutes(s.departureTime);
      stops.add({
        'poi_id': (s.poiId ?? '').isNotEmpty ? s.poiId : 'manual_${s.id}',
        'name': s.title,
        'location': {'lat': s.lat, 'lng': s.lng},
        'stay_duration_mins': (a != null && d != null && d > a) ? d - a : defaultStayMins,
        'price_mxn': s.cost,
        if (stops.isNotEmpty && pending?.durationMins != null) ...{
          'travel_time_from_prev_mins': pending!.durationMins,
          'leg_mode': pending.mode,
          'leg_cost_mxn': pending.cost,
        },
      });
      pending = null;
    }
    if (stops.isEmpty) return null;
    return {
      'stops': stops,
      'start_time': startTime,
      if (travelDate != null)
        'travel_date': '${travelDate.year.toString().padLeft(4, '0')}-${travelDate.month.toString().padLeft(2, '0')}-${travelDate.day.toString().padLeft(2, '0')}',
      if (transportMode != null && transportMode.isNotEmpty) 'transport_mode': transportMode,
    };
  }

  /// Horario por id de sección, en el mismo orden; null si el motor no respondió (el editor usa
  /// entonces su cálculo local).
  static Future<Map<String, StopSchedule>?> recalculate(List<TripSection> sections,
      {required String startTime, DateTime? travelDate, String? transportMode}) async {
    final body = buildRequest(sections, startTime: startTime, travelDate: travelDate, transportMode: transportMode);
    if (body == null) return null;
    final ids = [
      for (final s in sections)
        if (s is PlaceSection && !s.unplanned && s.lat != null && s.lng != null) s.id,
    ];
    String? token;
    try {
      token = await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {}
    final headers = {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
    for (final base in [_primaryApiUrl, _secondaryApiUrl]) {
      try {
        final res = await http
            .post(Uri.parse('$base/v1/itinerary/recalculate'), headers: headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) {
          if (res.statusCode == 429 || res.statusCode == 422) return null;
          continue;
        }
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        final stops = data is Map ? data['stops'] : null;
        if (stops is! List || stops.length != ids.length) return null;
        return {for (int i = 0; i < ids.length; i++) ids[i]: StopSchedule.fromJson(Map<String, dynamic>.from(stops[i] as Map))};
      } catch (e) {
        debugPrint('[ScheduleService] $base no respondió: $e');
      }
    }
    return null;
  }

  /// Aplica el horario del motor a las paradas (las demás secciones no cambian).
  static List<TripSection> apply(List<TripSection> sections, Map<String, StopSchedule> schedule) => [
        for (final s in sections)
          if (s is PlaceSection && schedule.containsKey(s.id))
            s.copyWith(arrivalTime: schedule[s.id]!.arrival, departureTime: schedule[s.id]!.departure)
          else
            s,
      ];
}
