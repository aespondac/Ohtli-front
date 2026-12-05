/// Convierte el horario en formato OpenStreetMap (`Mo-Su 09:00-21:00`, `Tu-Su 10:00-18:00;
/// Mo off`, `24/7`…) en texto en español para mostrar:
/// `Todos los días 9:00–21:00`, `Mar–Dom 10:00–18:00 · Lun cerrado`.
/// Lo que no reconoce lo deja como venía; un número de teléfono (dato mal capturado) da ''.
String formatOpeningHours(String raw) {
  // Algunos registros traen el texto entre comillas ("Agenda tu cita")
  final s = raw.trim().replaceAll(RegExp(r'^["“”]+|["“”]+$'), '').trim();
  if (s.isEmpty) return s;
  final lower = s.toLowerCase();
  if (lower == '24/7' || lower == 'mo-su 00:00-24:00' || lower == '00:00-24:00') return 'Abierto las 24 horas';
  if (lower == 'sunrise-sunset') return 'Del amanecer al atardecer';
  if (RegExp(r'^[\d\s()+-]{7,}$').hasMatch(s) && !s.contains(':')) return '';
  return _splitRules(s).map(_formatRule).where((r) => r.isNotEmpty).join(' · ');
}

const String _dayAlt = 'Mo|Tu|We|Th|Fr|Sa|Su|PH';

/// Reglas separadas por ";" o por ", " seguido de un día cuando lo anterior ya tenía
/// horas ("Fr-Sa 13:00-24:00, Su 12:00-22:00"), pero no en listas de días ("Mo, We, Th 15:00").
List<String> _splitRules(String s) {
  final out = <String>[];
  for (final part in s.split(';')) {
    var current = '';
    final pieces = part.split(RegExp(r',\s*'));
    for (final piece in pieces) {
      final startsWithDay = RegExp('^\\s*($_dayAlt)\\b').hasMatch(piece);
      final currentHasTime = RegExp(r'\d').hasMatch(current);
      if (current.isNotEmpty && startsWithDay && currentHasTime) {
        out.add(current.trim());
        current = piece;
      } else {
        current = current.isEmpty ? piece : '$current, $piece';
      }
    }
    if (current.trim().isNotEmpty) out.add(current.trim());
  }
  return out;
}

const Map<String, String> _days = {
  'Mo': 'Lun',
  'Tu': 'Mar',
  'We': 'Mié',
  'Th': 'Jue',
  'Fr': 'Vie',
  'Sa': 'Sáb',
  'Su': 'Dom',
  'PH': 'festivos',
};

String _formatRule(String rule) {
  // Separa la parte de días (antes del primer dígito) de la de horas
  final firstDigit = rule.indexOf(RegExp(r'\d'));
  var days = firstDigit < 0 ? rule : rule.substring(0, firstDigit);
  var hours = firstDigit < 0 ? '' : rule.substring(firstDigit);

  days = days.trim();
  final isOff = RegExp(r'\b(off|closed)\b', caseSensitive: false).hasMatch(days);
  days = days.replaceAll(RegExp(r'\b(off|closed)\b', caseSensitive: false), '').trim();
  if (RegExp('^Mo\\s*-\\s*Su\$').hasMatch(days)) {
    days = 'Todos los días';
  } else if (RegExp('\\b($_dayAlt)\\b').hasMatch(days)) {
    final items = days
        .split(RegExp(r'\s*,\s*'))
        .where((d) => d.isNotEmpty)
        .map((d) => d.replaceAllMapped(
              RegExp('\\b($_dayAlt)\\b(?:\\s*-\\s*\\b($_dayAlt)\\b)?'),
              (m) => m[2] == null ? _days[m[1]]! : '${_days[m[1]]}–${_days[m[2]]}',
            ))
        .toList();
    days = items.length > 1 ? '${items.sublist(0, items.length - 1).join(', ')} y ${items.last}' : items.join();
  }

  if (hours.isNotEmpty) {
    hours = hours
        // 09:00 → 9:00
        .replaceAllMapped(RegExp(r'\b(\d{1,2}):(\d{2})\b'), (m) => '${int.parse(m[1]!)}:${m[2]}')
        // rangos con guion largo; un cierre a las 0:00 se lee mejor como 24:00
        .replaceAllMapped(RegExp(r'(\d)\s*-\s*(\d{1,2}:\d{2})'), (m) => '${m[1]}–${m[2] == '0:00' ? '24:00' : m[2]}')
        .replaceAll(RegExp(r'\s*,\s*'), ', ')
        .trim();
  }

  final parts = [
    if (days.isNotEmpty) days,
    if (hours.isNotEmpty) hours,
    if (isOff) 'cerrado',
  ];
  return parts.join(' ');
}

/// Horario de una semana ya interpretado, para mostrarlo por día (tabla) y saber si el lugar
/// está abierto. Los minutos se cuentan desde la medianoche; un cierre de madrugada pasa de
/// 1440 (13:00–02:00 → 780–1560).
class WeekHours {
  /// Tramos de cada día, de lunes (0) a domingo (6). Lista vacía = cerrado ese día.
  final List<List<(int, int)>> days;
  const WeekHours(this.days);

  static const List<String> dayNames = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
  static const List<String> _dayShort = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];

  bool get alwaysOpen => days.every((d) => d.length == 1 && d.first.$1 == 0 && d.first.$2 >= 1440);

  /// Todos los días con el mismo horario: no hace falta una tabla.
  bool get sameEveryDay => days.every((d) => _same(d, days.first));

  static bool _same(List<(int, int)> a, List<(int, int)> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String clock(int minutes) {
    final m = minutes > 1440 ? minutes - 1440 : minutes;
    return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
  }

  /// "9:00–14:00, 16:00–20:00", "24 horas" o "Cerrado".
  String dayLabel(int day) {
    final spans = days[day];
    if (spans.isEmpty) return 'Cerrado';
    if (spans.length == 1 && spans.first.$1 == 0 && spans.first.$2 >= 1440) return '24 horas';
    return spans.map((s) => '${clock(s.$1)}–${clock(s.$2)}').join(', ');
  }

  /// Estado en un momento dado ([weekday] 0 = lunes, [minute] desde la medianoche).
  OpenStatus statusAt(int weekday, int minute) {
    if (alwaysOpen) return const OpenStatus(true, 'Abierto', 'Las 24 horas');
    // Tramo de ayer que sigue de madrugada, o tramo de hoy
    for (final s in days[(weekday + 6) % 7]) {
      if (s.$2 > 1440 && minute < s.$2 - 1440) return OpenStatus(true, 'Abierto', 'Cierra a las ${clock(s.$2)}');
    }
    for (final s in days[weekday]) {
      if (minute >= s.$1 && minute < s.$2) return OpenStatus(true, 'Abierto', 'Cierra a las ${clock(s.$2)}');
    }
    for (final s in days[weekday]) {
      if (s.$1 > minute) return OpenStatus(false, 'Cerrado', 'Abre a las ${clock(s.$1)}');
    }
    for (var i = 1; i <= 7; i++) {
      final d = (weekday + i) % 7;
      if (days[d].isEmpty) continue;
      final when = i == 1 ? 'mañana' : 'el ${_dayShort[d]}';
      return OpenStatus(false, 'Cerrado', 'Abre $when a las ${clock(days[d].first.$1)}');
    }
    return const OpenStatus(false, 'Cerrado', '');
  }

  /// Estado ahora mismo, con la hora de la Ciudad de México (UTC−6, sin horario de verano).
  OpenStatus get statusNow {
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 6));
    return statusAt(now.weekday - 1, now.hour * 60 + now.minute);
  }

  static int get todayIndex => DateTime.now().toUtc().subtract(const Duration(hours: 6)).weekday - 1;
}

class OpenStatus {
  final bool open;
  final String label;
  final String detail;
  const OpenStatus(this.open, this.label, this.detail);
}

/// Interpreta un horario OSM sencillo. Devuelve null si trae algo que no es "días + horas"
/// (texto libre, "sunrise-sunset", meses…): eso se muestra como texto.
/// Como en OSM, una regla posterior sustituye a la anterior y un día sin regla está cerrado.
WeekHours? parseWeekHours(String raw) {
  final s = raw.trim().replaceAll(RegExp(r'^["“”]+|["“”]+$'), '').trim();
  if (s.isEmpty) return null;
  if (s.toLowerCase() == '24/7') return WeekHours(List.generate(7, (_) => [(0, 1440)]));
  const order = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
  final days = List<List<(int, int)>>.generate(7, (_) => []);
  var any = false;
  for (final rule in _splitRules(s)) {
    final firstDigit = rule.indexOf(RegExp(r'\d'));
    var dayPart = (firstDigit < 0 ? rule : rule.substring(0, firstDigit)).trim();
    final hourPart = firstDigit < 0 ? '' : rule.substring(firstDigit).trim();
    final isOff = RegExp(r'\b(off|closed)\b', caseSensitive: false).hasMatch(dayPart);
    dayPart = dayPart.replaceAll(RegExp(r'\b(off|closed)\b', caseSensitive: false), '').trim();

    final targets = <int>{};
    if (dayPart.isEmpty) {
      targets.addAll([0, 1, 2, 3, 4, 5, 6]);
    } else {
      for (final item in dayPart.split(',').map((d) => d.trim()).where((d) => d.isNotEmpty)) {
        if (item == 'PH') continue;
        final m = RegExp(r'^(Mo|Tu|We|Th|Fr|Sa|Su)(?:\s*-\s*(Mo|Tu|We|Th|Fr|Sa|Su))?$').firstMatch(item);
        if (m == null) return null;
        final from = order.indexOf(m[1]!);
        final to = m[2] == null ? from : order.indexOf(m[2]!);
        for (var d = from;; d = (d + 1) % 7) {
          targets.add(d);
          if (d == to) break;
        }
      }
      if (targets.isEmpty) continue; // regla solo de festivos
    }

    final spans = <(int, int)>[];
    if (!isOff) {
      if (hourPart.isEmpty) return null;
      for (final piece in hourPart.split(',').map((p) => p.trim())) {
        final m = RegExp(r'^(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})\+?$').firstMatch(piece); // «17:00+»: cierra a esa hora o después
        if (m == null) return null;
        final start = int.parse(m[1]!) * 60 + int.parse(m[2]!);
        var end = int.parse(m[3]!) * 60 + int.parse(m[4]!);
        if (start > 1440 || end > 1440 + 720) return null;
        if (end <= start) end += 1440;
        spans.add((start, end));
      }
      spans.sort((a, b) => a.$1.compareTo(b.$1));
    } else if (hourPart.isNotEmpty) {
      return null;
    }
    for (final d in targets) {
      days[d] = List.of(spans);
    }
    any = true;
  }
  return any ? WeekHours(days) : null;
}
