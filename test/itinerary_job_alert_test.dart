import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/notification_text.dart';
import 'package:othli_front/widgets/ohtli_live_alerts.dart';

import 'fixtures/itinerary_job_cases.dart';

Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

bool _done(Map<String, dynamic>? j) => j != null && (itineraryJobReady(j) || itineraryJobFailed(j));

/// Lo que decide la app abierta (OhtliLiveAlerts._listen): avisar al pasar a listo o fallido,
/// nunca por un plan en grupo. Con Ohtli cerrado lo decide igual functions/itinerary_alerts.js.
Map<String, dynamic>? appAlert(String jobId, Map<String, dynamic>? before, Map<String, dynamic> after) {
  if (after['group_trip_id'] != null) return null;
  final uid = (after['user_id'] ?? after['userId'])?.toString().trim() ?? '';
  if (uid.isEmpty || !_done(after) || _done(before)) return null;
  final failed = itineraryJobFailed(after);
  return {
    'uid': uid,
    'notifId': 'itinerary_$jobId',
    'type': failed ? 'itinerary_failed' : 'itinerary_ready',
    'message': itineraryJobMessage(after, failed: failed),
  };
}

void main() {
  group('aviso de rutas con IA: igual con la app abierta y desde el servidor', () {
    final cases = (jsonDecode(itineraryJobCasesJson) as List).cast<Map<String, dynamic>>();
    test('hay casos', () => expect(cases.length, greaterThan(5)));
    for (final c in cases) {
      test(c['name'], () {
        expect(appAlert(c['jobId'] as String, _map(c['before']), _map(c['after'])!), c['expected']);
      });
    }
  });
}
