import 'dart:math' as math;

import 'route_directions.dart';

/// Sistemas de transporte público de la CDMX y los colores oficiales de sus líneas, para
/// mostrar las rutas al estilo de la señalética de Movilidad Integrada (cuadro del color de la
/// línea con su número).
///
/// Los colores vienen del GTFS abierto de la CDMX (routes.txt, `route_color`). Los logotipos y
/// los pictogramas de estación oficiales no se usan: son de SEMOVI / STC y piden autorización.

class TransitSystem {
  final String id;
  final String label;

  /// Color de respaldo cuando la línea no está en la tabla (0xAARRGGBB).
  final int color;
  const TransitSystem(this.id, this.label, this.color);
}

const kMetro = TransitSystem('metro', 'Metro', 0xFFF57B20);
const kMetrobus = TransitSystem('metrobus', 'Metrobús', 0xFFD40D0D);
const kTrenLigero = TransitSystem('tren_ligero', 'Tren Ligero', 0xFF1F5AF0);
const kTrolebus = TransitSystem('trolebus', 'Trolebús', 0xFF1F5AF0);
const kCablebus = TransitSystem('cablebus', 'Cablebús', 0xFF4EC3E0);
const kSuburbano = TransitSystem('suburbano', 'Tren Suburbano', 0xFFFF0000);
const kInterurbano = TransitSystem('interurbano', 'Tren El Insurgente', 0xFF83332E);
const kRtp = TransitSystem('rtp', 'RTP', 0xFFE20613);
const kConcesionado = TransitSystem('concesionado', 'Corredor', 0xFF9B26B6);
const kPumabus = TransitSystem('pumabus', 'Pumabús', 0xFF003E69);

/// Colores oficiales por sistema y línea (GTFS CDMX).
const Map<String, Map<String, int>> kCdmxLineColors = {
  'metro': {
    '1': 0xFFF94F8E,
    '2': 0xFF0071C1,
    '3': 0xFFAD9B0C,
    '4': 0xFF7FBCAA,
    '5': 0xFFF9D616,
    '6': 0xFFD81E05,
    '7': 0xFFE87511,
    '8': 0xFF118749,
    '9': 0xFF512826,
    'A': 0xFFA02D96,
    'B': 0xFF118751,
    '12': 0xFFB99E51,
  },
  'metrobus': {
    '1': 0xFFD40D0D,
    '2': 0xFF8D1A96,
    '3': 0xFF7A9A01,
    '4': 0xFFFF9A03,
    '5': 0xFF141982,
    '6': 0xFFE44599,
    '7': 0xFF116633,
  },
  'trolebus': {'13': 0xFF009B3A},
};

/// Cómo se ve una línea: sistema, número y colores.
class TransitLineStyle {
  final TransitSystem? system;

  /// "2", "A", "12", "300-B"… (vacío si la línea no tiene número, p. ej. el Tren Ligero).
  final String line;
  final int color;
  final int textColor;

  /// El color es el oficial de la tabla (y no el que mandó Google o uno de respaldo).
  final bool official;

  const TransitLineStyle({this.system, required this.line, required this.color, required this.textColor, this.official = false});

  /// Sigla del sistema que va antes del número ("MB 4", "T 1", "CB 2"). El Metro no lleva: en
  /// la señalética su línea es solo el número en su color.
  String get prefix => switch (system?.id) {
        'metrobus' => 'MB',
        'trolebus' => 'T',
        'cablebus' => 'CB',
        'suburbano' => line.isEmpty ? '' : 'S',
        'rtp' => 'RTP',
        'pumabus' => 'PB',
        _ => '',
      };

  /// Lo que va dentro del cuadro de la línea.
  String get badgeText => line.isNotEmpty ? line : switch (system?.id) {
        'tren_ligero' => 'TL',
        'suburbano' => 'S',
        'interurbano' => 'TI',
        _ => '•',
      };

  /// "Metro Línea 2", "Metrobús Línea 4", "Tren Ligero", "RTP 300-B"…
  String get longLabel {
    final sys = system?.label ?? '';
    if (line.isEmpty) return sys.isEmpty ? 'Transporte' : sys;
    final numbered = RegExp(r'^[0-9]{1,2}$|^[A-Z]$').hasMatch(line);
    if (sys.isEmpty) return numbered ? 'Línea $line' : line;
    return numbered ? '$sys Línea $line' : '$sys $line';
  }
}

String _fold(String s) => s
    .toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u');

/// El sistema de la CDMX al que pertenece un tramo, por el operador y, si falta, por el vehículo.
TransitSystem? cdmxSystemOf({String? agency, String? vehicleName, String? vehicleType}) {
  final a = _fold(agency ?? '');
  if (a.isNotEmpty) {
    if (a.contains('metrobus')) return kMetrobus;
    if (a.contains('colectivo') || a == 'metro' || a.contains('stc metro')) return kMetro;
    if (a.contains('tren ligero')) return kTrenLigero;
    if (a.contains('trolebus') || a.contains('transportes electricos') || a.contains('semovi')) return kTrolebus;
    if (a.contains('cablebus')) return kCablebus;
    if (a.contains('suburbano')) return kSuburbano;
    if (a.contains('interurbano') || a.contains('insurgente')) return kInterurbano;
    if (a.contains('red de transporte de pasajeros') || a == 'rtp') return kRtp;
    if (a.contains('concesionad') || a.startsWith('corredor')) return kConcesionado;
    if (a.contains('pumabus')) return kPumabus;
  }
  final v = _fold(vehicleName ?? '');
  if (v.contains('metrobus')) return kMetrobus;
  if (v == 'metro' || v.contains('subterraneo') || v == 'subway') return kMetro;
  if (v.contains('tren ligero') || v.contains('light rail')) return kTrenLigero;
  if (v.contains('trolebus') || v.contains('trolleybus')) return kTrolebus;
  if (v.contains('cablebus') || v.contains('teleferico') || v.contains('gondola')) return kCablebus;
  if (v.contains('tren ligero')) return kTrenLigero;
  if (v.startsWith('corredor')) return kConcesionado;
  if (v == 'rtp') return kRtp;
  switch (vehicleType) {
    case 'SUBWAY':
    case 'METRO_RAIL':
      return kMetro;
    case 'TROLLEYBUS':
      return kTrolebus;
    case 'GONDOLA_LIFT':
    case 'CABLE_CAR':
      return kCablebus;
    case 'COMMUTER_TRAIN':
    case 'HEAVY_RAIL':
      return kSuburbano;
  }
  return null;
}

/// "L12" → "12", "Línea 2" → "2", "MB 4" → "4"; lo demás tal cual.
String normalizeLineName(String? short, String? long) {
  String clean(String s) =>
      s.trim().replaceFirst(RegExp(r'^(l[ií]nea|linea|l|mb|metro|metrob[uú]s)\s*(?=[0-9a-z])', caseSensitive: false), '').trim();
  final sh = clean(short ?? '');
  if (sh.isNotEmpty) return sh.length <= 2 ? sh.toUpperCase() : sh;
  final lo = clean(long ?? '');
  if (lo.isNotEmpty && lo.length <= 3) return lo.toUpperCase();
  return '';
}

int? _parseHex(String? s) {
  if (s == null) return null;
  final h = s.replaceAll('#', '').trim();
  if (h.length != 6) return null;
  final v = int.tryParse(h, radix: 16);
  return v == null ? null : 0xFF000000 | v;
}

double _luminance(int argb) {
  double ch(int c) {
    final v = c / 255.0;
    return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * ch((argb >> 16) & 0xFF) + 0.7152 * ch((argb >> 8) & 0xFF) + 0.0722 * ch(argb & 0xFF);
}

double _contrast(int a, int b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Texto legible sobre [background]: el que se pidió si contrasta bien; si no, blanco o casi negro.
int readableTextOn(int background, {int? preferred}) {
  if (preferred != null && _contrast(background, preferred) >= 3) return preferred;
  return _contrast(background, 0xFFFFFFFF) >= _contrast(background, 0xFF1F2A2A) ? 0xFFFFFFFF : 0xFF1F2A2A;
}

/// Estilo de la línea de un tramo en transporte público.
TransitLineStyle cdmxLineStyle(RouteStep s) {
  final system = cdmxSystemOf(agency: s.agencyName, vehicleName: s.vehicleName, vehicleType: s.vehicleType);
  var line = normalizeLineName(s.lineName, s.lineLongName);
  if (system == kTrenLigero && (line == '1' || line == 'TL')) line = '';
  final official = system == null ? null : kCdmxLineColors[system.id]?[line];
  final google = _parseHex(s.lineColor);
  final color = official ?? google ?? system?.color ?? 0xFF00796B;
  return TransitLineStyle(
    system: system,
    line: line,
    color: color,
    textColor: readableTextOn(color, preferred: official != null ? 0xFFFFFFFF : _parseHex(s.lineTextColor)),
    official: official != null,
  );
}

/// Las estaciones donde se cambia de línea: la llegada de un tramo cuando el siguiente tramo
/// en transporte sale de ahí (o tras caminar un poco). Índice del tramo → tramo siguiente.
Map<int, RouteStep> transferAfter(List<RouteStep> steps) {
  final out = <int, RouteStep>{};
  for (int i = 0; i < steps.length; i++) {
    if (!steps[i].isTransit) continue;
    for (int j = i + 1; j < steps.length; j++) {
      if (steps[j].isTransit) {
        out[i] = steps[j];
        break;
      }
      if (steps[j].mode != 'WALKING') break;
    }
  }
  return out;
}
