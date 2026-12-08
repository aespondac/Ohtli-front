import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/group_trip_service.dart';

GroupTrip _group({String kind = kGroupKindAi, String status = 'inviting', String? cancelReason}) => GroupTrip(
      id: 'g1',
      kind: kind,
      hostId: 'host',
      hostName: 'Ana',
      title: 'Domingo en Coyoacán',
      status: status,
      invitedIds: const ['beto'],
      cancelReason: cancelReason,
    );

void main() {
  group('Quién puede cancelar el plan en grupo', () {
    test('quien organizó, mientras se espera, se arma o se vota', () {
      for (final s in ['inviting', 'generating', 'voting']) {
        expect(canCancelGroup(_group(status: s), 'host'), isTrue, reason: s);
      }
    });

    test('nadie más, ni después de crear el viaje, ni en un plan hecho a mano', () {
      expect(canCancelGroup(_group(), 'beto'), isFalse);
      expect(canCancelGroup(_group(), null), isFalse);
      expect(canCancelGroup(_group(status: 'created'), 'host'), isFalse);
      expect(canCancelGroup(_group(status: kGroupStatusCancelled), 'host'), isFalse);
      expect(canCancelGroup(_group(kind: kGroupKindManual, status: 'open'), 'host'), isFalse);
    });
  });

  group('Por qué se canceló', () {
    test('lo canceló quien organizó: a cada quien su texto', () {
      expect(groupCancelledText(kGroupCancelByHost, isHost: true, hostName: 'Ana'),
          'Cancelaste este plan. Les avisamos a quienes invitaste.');
      expect(groupCancelledText(kGroupCancelByHost, isHost: false, hostName: 'Ana'), 'Ana canceló este plan.');
    });

    test('lo canceló el motor', () {
      expect(groupCancelledText('nobody_accepted', isHost: false, hostName: 'Ana'), 'Nadie aceptó a tiempo.');
      expect(groupCancelledText(null, isHost: true, hostName: 'Ana'), 'Nadie aceptó a tiempo.');
      expect(groupCancelledText('generation_failed', isHost: true, hostName: 'Ana'), 'No pudimos generar las rutas.');
    });
  });
}
