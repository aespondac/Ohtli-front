import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/utils/opening_hours.dart';

void main() {
  test('horario distinto por día: tabla y cierre de madrugada', () {
    final w = parseWeekHours('Mo off; Tu 14:00-22:00; We 14:00-23:00; Th 14:00-24:00; Fr-Sa 14:00-01:00; Su 14:00-22:00')!;
    expect(w.sameEveryDay, isFalse);
    expect(w.dayLabel(0), 'Cerrado');
    expect(w.dayLabel(3), '14:00–24:00');
    expect(w.dayLabel(4), '14:00–1:00');
    // Sábado 00:30 sigue abierto por el tramo del viernes
    expect(w.statusAt(5, 30).open, isTrue);
    expect(w.statusAt(5, 30).detail, 'Cierra a las 1:00');
    // Lunes cerrado: abre mañana
    expect(w.statusAt(0, 600).open, isFalse);
    expect(w.statusAt(0, 600).detail, 'Abre mañana a las 14:00');
    // Martes antes de abrir
    expect(w.statusAt(1, 600).detail, 'Abre a las 14:00');
  });

  test('día sin regla está cerrado y dos tramos el mismo día', () {
    final w = parseWeekHours('Mo-Fr 08:00-12:00,13:00-17:00')!;
    expect(w.dayLabel(2), '8:00–12:00, 13:00–17:00');
    expect(w.dayLabel(5), 'Cerrado');
    expect(w.statusAt(2, 12 * 60 + 30).detail, 'Abre a las 13:00');
    expect(w.statusAt(4, 18 * 60).detail, 'Abre el lun a las 8:00');
  });

  test('mismo horario todos los días y 24 horas', () {
    expect(parseWeekHours('Mo-Su 09:00-21:00')!.sameEveryDay, isTrue);
    expect(parseWeekHours('8:00-20:00')!.dayLabel(6), '8:00–20:00');
    expect(parseWeekHours('PH,Mo-Su 09:00-22:00')!.sameEveryDay, isTrue);
    expect(parseWeekHours('PH,Mo-Su 09:00-17:00+')!.dayLabel(0), '9:00–17:00');
    final all = parseWeekHours('24/7')!;
    expect(all.alwaysOpen, isTrue);
    expect(all.statusAt(3, 200).detail, 'Las 24 horas');
    expect(parseWeekHours('Mo-Su 00:00-24:00')!.alwaysOpen, isTrue);
  });

  test('lista de días separada por comas', () {
    final w = parseWeekHours('Mo 06:30-19:25; We,Th 06:30-21:55')!;
    expect(w.dayLabel(2), '6:30–21:55');
    expect(w.dayLabel(3), '6:30–21:55');
    expect(w.dayLabel(1), 'Cerrado');
  });

  test('lo que no es días + horas se queda como texto', () {
    expect(parseWeekHours('sunrise-sunset'), isNull);
    expect(parseWeekHours('Agenda tu cita'), isNull);
    expect(parseWeekHours('Mo-Jun 09:00-17:00'), isNull);
    expect(parseWeekHours(''), isNull);
  });

  test('direcciones en mayúsculas pasan a mayúscula inicial', () {
    expect(Poi.tidyAddress('2 PONIENTE RIO TIBER 91'), '2 Poniente Rio Tiber 91');
    expect(Poi.tidyAddress('PENSADOR MEXICANO Y 2 DE ABRIL'), 'Pensador Mexicano y 2 de Abril');
    expect(Poi.tidyAddress('SUR 128,CORONEL CAMACHO'), 'Sur 128, Coronel Camacho');
    expect(Poi.tidyAddress('Av. Juárez 50, Centro'), 'Av. Juárez 50, Centro');
    expect(Poi.tidyAddress(''), '');
  });
}
