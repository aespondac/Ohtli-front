/// Plazos del plan con IA en grupo: cuánto tienen los invitados para responder y para votar.
///
/// Todo tiene que terminar antes de [groupDecideBy]: la hora de inicio del plan si se eligió, o
/// las 8:00 del día del plan. Así un plan «para hoy» funciona con plazos cortos (30 min, 1 h) y
/// nadie vota con el plan ya empezado. El motor recibe ese límite como `decideBy` y no alarga la
/// votación más allá.
library;

/// Opciones de plazo, en minutos, de menor a mayor.
const List<int> kGroupDeadlineChoices = [30, 60, 360, 1440];

/// Lo mínimo para responder y votar (dos plazos de 30 min).
int get kGroupMinTotalMinutes => kGroupDeadlineChoices.first * 2;

String groupDeadlineLabel(int minutes) => switch (minutes) {
      30 => '30 min',
      60 => '1 hora',
      360 => '6 horas',
      1440 => '1 día',
      _ => minutes % 60 == 0 ? '${minutes ~/ 60} h' : '$minutes min',
    };

/// Hasta cuándo puede decidir el grupo: la hora de inicio ([startMinutes] desde las 0:00) del día
/// del plan, o las 8:00 si no se eligió horario.
DateTime groupDecideBy(DateTime travelDate, {int? startMinutes}) =>
    DateTime(travelDate.year, travelDate.month, travelDate.day).add(Duration(minutes: startMinutes ?? 8 * 60));

/// Minutos que quedan desde [now] hasta [decideBy] (0 si ya pasó).
int groupMinutesAvailable(DateTime decideBy, DateTime now) {
  final m = decideBy.difference(now).inMinutes;
  return m < 0 ? 0 : m;
}

/// Plazos que caben en [available] minutos: si no caben los elegidos, se acorta primero el mayor
/// (al plazo anterior de [kGroupDeadlineChoices]). Si ni los mínimos caben, devuelve los mínimos y
/// [groupDeadlinesFit] dice que no.
(int, int) fitGroupDeadlines(int respond, int vote, int available) {
  var r = respond;
  var v = vote;
  int smaller(int m) => kGroupDeadlineChoices.lastWhere((c) => c < m, orElse: () => m);
  while (r + v > available) {
    final nr = r >= v ? smaller(r) : r;
    final nv = r >= v ? v : smaller(v);
    if (nr == r && nv == v) {
      // El mayor ya es el mínimo: se acorta el otro
      final r2 = smaller(r), v2 = smaller(v);
      if (r2 == r && v2 == v) break;
      r = r2;
      v = v2;
    } else {
      r = nr;
      v = nv;
    }
  }
  return (r, v);
}

bool groupDeadlinesFit(int respond, int vote, int available) {
  final (r, v) = fitGroupDeadlines(respond, vote, available);
  return r + v <= available;
}

/// Por qué no caben los plazos, para decírselo a quien organiza.
String groupDeadlinesProblem({required DateTime travelDate, required DateTime now, String? startLabel}) {
  final today = travelDate.year == now.year && travelDate.month == now.month && travelDate.day == now.day;
  if (startLabel == null) {
    return today
        ? 'Para un plan de hoy, elige a qué hora empieza (en Horario): responder y votar tiene que terminar antes.'
        : 'No da tiempo de responder y votar antes de las 8:00 del día del plan. Elige a qué hora empieza o una fecha más adelante.';
  }
  return 'No da tiempo: el plan empieza a las $startLabel y responder y votar toma al menos una hora. '
      'Elige una hora más tarde u otro día.';
}
