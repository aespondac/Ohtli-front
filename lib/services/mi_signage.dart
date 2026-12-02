import 'cdmx_transit.dart';
import 'mi_signage_data.dart';

/// Señalética oficial de Movilidad Integrada (MI) para «Cómo llegar»: el logotipo de cada
/// organismo en su silueta MI, el identificador de línea y el pictograma de cada estación, tal
/// como vienen en el «Manual de integración gráfica y visual para el sistema integrado de
/// transporte» (SEMOVI, 2024). Los recortes y el índice salen de tool/mi_signage/generate.py.
///
/// En la señalética de transbordo de MI cada línea se indica con el logotipo del organismo y,
/// junto, el identificador de la línea (su número en su color): [Metro][1], [MB][7], [STE][2].

/// Logotipo del organismo que opera un sistema (null si no es parte de MI: Suburbano,
/// El Insurgente, Pumabús).
String? miSystemLogo(TransitSystem? system) => switch (system?.id) {
      'metro' => 'assets/mi/sistemas/metro.png',
      'metrobus' => 'assets/mi/sistemas/metrobus.png',
      'cablebus' => 'assets/mi/sistemas/cablebus.png',
      'tren_ligero' || 'trolebus' => 'assets/mi/sistemas/ste.png',
      'rtp' => 'assets/mi/sistemas/rtp.png',
      'concesionado' => 'assets/mi/sistemas/ruta.png',
      _ => null,
    };

/// Clave de la línea en los assets ("metro_12", "tren_ligero_1").
String? _lineKey(TransitSystem? system, String line) {
  if (system == null) return null;
  final l = system == kTrenLigero && line.isEmpty ? '1' : line;
  return l.isEmpty ? null : '${system.id}_$l';
}

/// Identificador oficial de la línea, si el manual lo trae.
String? miLineTile(TransitSystem? system, String line) {
  final key = _lineKey(system, line);
  return key != null && kMiLineTiles.contains(key) ? 'assets/mi/lineas/$key.png' : null;
}

/// Nombre de estación normalizado como en el índice: minúsculas, sin acentos, sin signos ni
/// la "y" de los nombres dobles ("Garibaldi / Lagunilla" = "Garibaldi y Lagunilla").
String miStationKey(String name) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñ';
  const to = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final ch in name.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  final words = b
      .toString()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .split(' ')
      .where((w) => w.isNotEmpty && w != 'y')
      .map((w) => switch (w) { 'taxquena' => 'tasquena', 'blvd' => 'boulevard', _ => w });
  return words.join(' ').replaceFirst(RegExp(r'^(metro|metrobus|estacion|est) '), '');
}

/// Pictograma oficial de una estación en una línea, si lo hay. Prueba el nombre completo y,
/// si no, cada parte ("Zócalo/Tenochtitlan" → "Zócalo").
String? miStationIcon(TransitSystem? system, String line, String? station) {
  final key = _lineKey(system, line);
  final index = key == null ? null : kMiStationIcons[key];
  if (index == null || station == null || station.trim().isEmpty) return null;
  String? file = index[miStationKey(station)];
  if (file == null) {
    for (final part in station.split(RegExp(r'/| - | y ', caseSensitive: false))) {
      file = index[miStationKey(part)];
      if (file != null) break;
    }
  }
  return file == null ? null : 'assets/mi/estaciones/${key}_$file.png';
}

/// ¿Esta línea se muestra con la señalética de MI (logotipo del organismo + identificador)?
bool isMiLine(TransitLineStyle st) => miSystemLogo(st.system) != null;
