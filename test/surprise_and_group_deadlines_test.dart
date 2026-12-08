import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/trip_model.dart';
import 'package:othli_front/services/group_deadlines.dart';
import 'package:othli_front/services/surprise_lock.dart';

Trip _surprise({
  String status = 'draft',
  bool unlockOnPublish = true,
  Map<String, DateTime> dates = const {},
  bool isSurprise = true,
}) {
  final now = DateTime(2026, 12, 8, 12);
  return Trip(
    id: 't1',
    userId: 'autor',
    title: 'Sorpresa',
    description: '',
    coverUrl: '',
    status: status,
    visibility: 'private',
    createdAt: now,
    updatedAt: now,
    isSurprise: isSurprise,
    surpriseTargetIds: const ['ana'],
    surpriseUnlockDates: dates,
    unlockOnPublish: unlockOnPublish,
  );
}

void main() {
  group('isSurpriseLockedFor', () {
    test('al publicar: cerrada en borrador, abierta publicada', () {
      expect(isSurpriseLockedFor(_surprise(), 'ana'), isTrue);
      expect(isSurpriseLockedFor(_surprise(status: 'published'), 'ana'), isFalse);
    });

    test('con fecha: hasta el momento exacto, igual que las reglas', () {
      final at = DateTime(2026, 12, 10, 9, 30);
      final t = _surprise(unlockOnPublish: false, dates: {'ana': at});
      expect(isSurpriseLockedFor(t, 'ana', now: DateTime(2026, 12, 10, 9, 29)), isTrue);
      expect(isSurpriseLockedFor(t, 'ana', now: at), isFalse);
      // Antes, el visor desbloqueaba por día y la otra pantalla no: ya es la misma regla
      expect(isSurpriseLockedFor(t, 'ana', now: DateTime(2026, 12, 10, 0, 1)), isTrue);
    });

    test('sin fecha ni «al publicar»: abierta', () {
      expect(isSurpriseLockedFor(_surprise(unlockOnPublish: false), 'ana'), isFalse);
    });

    test('el autor y quien no es destinatario nunca la ven cerrada', () {
      expect(isSurpriseLockedFor(_surprise(), 'autor'), isFalse);
      expect(isSurpriseLockedFor(_surprise(), 'beto'), isFalse);
      expect(isSurpriseLockedFor(_surprise(), null), isFalse);
      expect(isSurpriseLockedFor(_surprise(isSurprise: false), 'ana'), isFalse);
    });

    test('el destinatario la abre en el visor, no en el editor', () {
      expect(isSurpriseRecipient(_surprise(), 'ana'), isTrue);
      expect(isSurpriseRecipient(_surprise(), 'autor'), isFalse);
      expect(isSurpriseRecipient(_surprise(), 'beto'), isFalse);
    });
  });

  group('plazos del plan en grupo', () {
    test('límite: hora de inicio del plan, o las 8:00', () {
      final d = DateTime(2026, 12, 8, 15, 20);
      expect(groupDecideBy(d, startMinutes: 18 * 60 + 30), DateTime(2026, 12, 8, 18, 30));
      expect(groupDecideBy(d), DateTime(2026, 12, 8, 8));
    });

    test('plan para hoy: 6 h + 6 h no caben en 3 h y se acortan', () {
      final (r, v) = fitGroupDeadlines(360, 360, 180);
      expect(r + v, lessThanOrEqualTo(180));
      expect(groupDeadlinesFit(360, 360, 180), isTrue);
      expect((r, v), (60, 60));
    });

    test('con 1 hora caben 30 + 30 min', () {
      expect(fitGroupDeadlines(360, 360, 60), (30, 30));
      expect(groupDeadlinesFit(360, 360, 60), isTrue);
    });

    test('con menos de una hora ya no da tiempo', () {
      expect(groupDeadlinesFit(30, 30, 59), isFalse);
      expect(groupDeadlinesFit(360, 360, 0), isFalse);
    });

    test('lo elegido que sí cabe no se toca', () {
      expect(fitGroupDeadlines(1440, 360, 3000), (1440, 360));
      expect(fitGroupDeadlines(30, 60, 90), (30, 60));
    });

    test('minutos disponibles no son negativos', () {
      final now = DateTime(2026, 12, 8, 12);
      expect(groupMinutesAvailable(DateTime(2026, 12, 8, 8), now), 0);
      expect(groupMinutesAvailable(DateTime(2026, 12, 8, 13, 30), now), 90);
    });

    test('por qué no cabe', () {
      final now = DateTime(2026, 12, 8, 12);
      expect(groupDeadlinesProblem(travelDate: now, now: now), contains('elige a qué hora empieza'));
      expect(groupDeadlinesProblem(travelDate: now, now: now, startLabel: '12:30'), contains('12:30'));
      expect(groupDeadlinesProblem(travelDate: DateTime(2026, 12, 9), now: now), contains('8:00'));
    });

    test('etiquetas', () {
      expect(kGroupDeadlineChoices.map(groupDeadlineLabel), ['30 min', '1 hora', '6 horas', '1 día']);
    });
  });
}
