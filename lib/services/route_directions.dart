import '../models/trip_model.dart';
import 'trip_transfers.dart';

/// Indicaciones de "Cómo llegar" entre dos paradas, según el modo del traslado.
///
/// Las rutas las calcula Google Maps (servicio de indicaciones de Maps JS, ver
/// `route_directions_web.dart`); aquí está lo que no depende del navegador: qué se le pide
/// según el modo, cómo se lee la respuesta y el enlace para abrir la ruta en Google Maps.

/// Qué pedirle a Google según el modo del traslado.
class DirectionsSpec {
  /// WALKING | BICYCLING | DRIVING | TRANSIT
  final String travelMode;

  /// Solo en TRANSIT: los transportes a preferir (SUBWAY, BUS, TRAM, TRAIN, RAIL). Vacío = cualquiera.
  final List<String> transitModes;

  const DirectionsSpec(this.travelMode, [this.transitModes = const []]);

  bool get isTransit => travelMode == 'TRANSIT';

  /// travelmode de los enlaces de Google Maps (walking, bicycling, driving, transit).
  String get urlMode => travelMode.toLowerCase();
}

DirectionsSpec directionsSpecFor(String transferModeId) {
  switch (normalizeTransferMode(transferModeId)) {
    case 'walking':
    case 'trajinera':
      return const DirectionsSpec('WALKING');
    case 'bike':
    case 'scooter':
      return const DirectionsSpec('BICYCLING');
    case 'taxi':
    case 'car':
      return const DirectionsSpec('DRIVING');
    case 'metro':
      return const DirectionsSpec('TRANSIT', ['SUBWAY']);
    case 'metrobus':
    case 'bus':
    case 'trolebus':
      return const DirectionsSpec('TRANSIT', ['BUS']);
    case 'tren_ligero':
      return const DirectionsSpec('TRANSIT', ['TRAM', 'RAIL']);
    case 'suburbano':
      return const DirectionsSpec('TRANSIT', ['TRAIN', 'RAIL']);
    default: // cablebús, otro: el transporte público que convenga
      return const DirectionsSpec('TRANSIT');
  }
}

/// Punto de una parada para pedir la ruta: coordenadas si las tiene, si no su nombre.
String placeQuery(PlaceSection p) =>
    (p.lat != null && p.lng != null) ? '${p.lat},${p.lng}' : '${p.title.trim().isEmpty ? 'Parada' : p.title.trim()}, Ciudad de México';

/// Enlace para revisar la ruta en Google Maps (app o web).
String googleMapsDirectionsUrl({required String origin, required String destination, required String travelMode}) =>
    'https://www.google.com/maps/dir/?api=1'
    '&origin=${Uri.encodeComponent(origin)}'
    '&destination=${Uri.encodeComponent(destination)}'
    '&travelmode=${travelMode.toLowerCase()}';

/// Un tramo de la ruta: caminar, manejar o ir en un transporte.
class RouteStep {
  /// WALKING | TRANSIT | DRIVING | BICYCLING
  final String mode;
  final String instruction;
  final String distanceText;
  final String durationText;
  final int durationSecs;

  // Solo en transporte público
  final String? lineName;
  final String? lineLongName;
  final String? vehicleType;
  final String? vehicleName;
  final String? lineColor;
  final String? lineTextColor;
  final String? departureStop;
  final String? arrivalStop;
  final String? headsign;
  final int? numStops;
  final String? departureTime;

  /// Quién opera la línea según Google ("Sistema de Transporte Colectivo Metro", "Metrobús"…).
  final String? agencyName;

  /// Indicaciones finas dentro de un tramo a pie o en auto ("Gira a la derecha en…").
  final List<String> details;

  /// Cada cuánto pasa el transporte (minutos), si se sabe (GTFS del motor).
  final int? headwayMins;

  const RouteStep({
    required this.mode,
    required this.instruction,
    this.distanceText = '',
    this.durationText = '',
    this.durationSecs = 0,
    this.lineName,
    this.lineLongName,
    this.vehicleType,
    this.vehicleName,
    this.lineColor,
    this.lineTextColor,
    this.departureStop,
    this.arrivalStop,
    this.headsign,
    this.numStops,
    this.departureTime,
    this.agencyName,
    this.details = const [],
    this.headwayMins,
  });

  bool get isTransit => mode == 'TRANSIT';

  /// "Metro Línea 2", "Metrobús Línea 4", "Ruta 12"…
  String get lineLabel {
    final vehicle = (vehicleName ?? '').trim();
    final line = (lineName ?? lineLongName ?? '').trim();
    if (vehicle.isEmpty) return line;
    if (line.isEmpty) return vehicle;
    return line.toLowerCase().contains(vehicle.toLowerCase()) ? line : '$vehicle $line';
  }

  /// La indicación de un tramo en transporte, en una línea.
  String get transitSentence {
    final b = StringBuffer('Toma ${lineLabel.isEmpty ? 'el transporte' : lineLabel}');
    if ((headsign ?? '').isNotEmpty) b.write(' dirección $headsign');
    if ((departureStop ?? '').isNotEmpty) b.write(' en $departureStop');
    if ((arrivalStop ?? '').isNotEmpty) {
      b.write('; baja en $arrivalStop');
      if (numStops != null && numStops! > 0) b.write(' (${numStops == 1 ? '1 parada' : '$numStops paradas'})');
    }
    return b.toString();
  }
}

/// Una ruta posible entre las dos paradas.
class RouteOption {
  final String summary;
  final String durationText;
  final int durationSecs;
  final String distanceText;
  final int distanceMeters;
  final String? departureTime;
  final String? arrivalTime;
  final List<RouteStep> steps;
  final List<String> warnings;

  /// Trazo de la ruta ([lat, lng]) para dibujarla en un mapa.
  final List<List<double>> path;

  /// Quién la calculó (p. ej. "GTFS de la CDMX" o "Google Maps").
  final String provider;

  const RouteOption({
    required this.summary,
    required this.durationText,
    required this.durationSecs,
    required this.distanceText,
    required this.distanceMeters,
    this.departureTime,
    this.arrivalTime,
    this.steps = const [],
    this.warnings = const [],
    this.path = const [],
    this.provider = '',
  });

  List<RouteStep> get transitSteps => [for (final s in steps) if (s.isTransit) s];

  /// Transbordos: cuántas veces se cambia de transporte.
  int get transfers => transitSteps.isEmpty ? 0 : transitSteps.length - 1;

  int get walkingSecs => steps.where((s) => s.mode == 'WALKING').fold(0, (a, s) => a + s.durationSecs);

  int get durationMins => (durationSecs / 60).round();
  double get distanceKm => (distanceMeters / 100).round() / 10;

  /// Texto para las notas del traslado ("Metro Línea 2 de Zócalo a Pino Suárez; luego…").
  String get notesText {
    final t = transitSteps;
    if (t.isEmpty) return summary.isEmpty ? '' : 'Por $summary';
    final parts = [
      for (final s in t)
        [
          s.lineLabel.isEmpty ? 'Transporte' : s.lineLabel,
          if ((s.headsign ?? '').isNotEmpty) 'dir. ${s.headsign}',
          if ((s.departureStop ?? '').isNotEmpty && (s.arrivalStop ?? '').isNotEmpty) 'de ${s.departureStop} a ${s.arrivalStop}',
        ].join(' '),
    ];
    return parts.join('; luego ');
  }
}

/// Quita las etiquetas HTML de una indicación de Google ("Gira a la <b>derecha</b>…").
String plainInstruction(String html) {
  var s = html.replaceAll(RegExp(r'<div[^>]*>'), ' · ').replaceAll(RegExp(r'<[^>]+>'), '');
  const entities = {'&nbsp;': ' ', '&amp;': '&', '&quot;': '"', '&#39;': "'", '&lt;': '<', '&gt;': '>'};
  entities.forEach((k, v) => s = s.replaceAll(k, v));
  return s.replaceAll(RegExp(r'\s+'), ' ').replaceAll(' · ·', ' ·').trim();
}

String _text(Object? v) => v is Map ? (v['text'] ?? '').toString() : '';
int _value(Object? v) => v is Map && v['value'] is num ? (v['value'] as num).round() : 0;
String? _str(Object? v) => (v is String && v.trim().isNotEmpty) ? v.trim() : null;

RouteStep _parseStep(Map<String, dynamic> s) {
  final mode = (s['travel_mode'] ?? s['travelMode'] ?? 'WALKING').toString().toUpperCase();
  final transit = (s['transit'] ?? s['transit_details']) as Map?;
  final line = transit?['line'] as Map?;
  final vehicle = line?['vehicle'] as Map?;
  final details = [
    for (final sub in (s['steps'] as List? ?? const []))
      if (sub is Map && _str(sub['instructions']) != null) plainInstruction(sub['instructions'] as String),
  ];
  return RouteStep(
    mode: mode,
    instruction: plainInstruction((s['instructions'] ?? '').toString()),
    distanceText: _text(s['distance']),
    durationText: _text(s['duration']),
    durationSecs: _value(s['duration']),
    lineName: _str(line?['short_name']),
    lineLongName: _str(line?['name']),
    vehicleType: _str(vehicle?['type']),
    vehicleName: _str(vehicle?['name']),
    lineColor: _str(line?['color']),
    lineTextColor: _str(line?['text_color']),
    departureStop: _str((transit?['departure_stop'] as Map?)?['name']),
    arrivalStop: _str((transit?['arrival_stop'] as Map?)?['name']),
    headsign: _str(transit?['headsign']),
    numStops: (transit?['num_stops'] as num?)?.toInt(),
    departureTime: _str(_text(transit?['departure_time'])),
    agencyName: _str(((line?['agencies'] as List?)?.whereType<Map>().firstOrNull)?['name']),
    details: details,
  );
}

/// Lee la respuesta del servicio de indicaciones (DirectionsResult pasado por JSON.stringify).
/// Las rutas salen ordenadas de la más rápida a la más lenta.
List<RouteOption> parseDirectionsResult(Map<String, dynamic> json) {
  final out = <RouteOption>[];
  for (final r in (json['routes'] as List? ?? const [])) {
    if (r is! Map) continue;
    final legs = [for (final l in (r['legs'] as List? ?? const [])) if (l is Map) l];
    if (legs.isEmpty) continue;
    final steps = [
      for (final l in legs)
        for (final s in (l['steps'] as List? ?? const []))
          if (s is Map) _parseStep(Map<String, dynamic>.from(s)),
    ];
    final int secs = legs.fold(0, (a, l) => a + _value(l['duration']));
    final int meters = legs.fold(0, (a, l) => a + _value(l['distance']));
    final transit = [for (final s in steps) if (s.isTransit) s];
    final summary = transit.isNotEmpty
        ? transit.map((s) => s.lineLabel.isEmpty ? 'Transporte' : s.lineLabel).join(' → ')
        : (_str(r['summary']) ?? '');
    out.add(RouteOption(
      summary: summary,
      durationText: legs.length == 1 ? _text(legs.first['duration']) : '${(secs / 60).round()} min',
      durationSecs: secs,
      distanceText: legs.length == 1 ? _text(legs.first['distance']) : '${(meters / 100).round() / 10} km',
      distanceMeters: meters,
      departureTime: _str(_text(legs.first['departure_time'])),
      arrivalTime: _str(_text(legs.last['arrival_time'])),
      steps: steps,
      warnings: [for (final w in (r['warnings'] as List? ?? const [])) if (w is String && w.trim().isNotEmpty) w.trim()],
      path: _latLngList(r['overview_path']),
      provider: 'Google Maps',
    ));
  }
  out.sort((a, b) => a.durationSecs.compareTo(b.durationSecs));
  return out;
}

/// Puntos [lat, lng] de una lista que puede venir como {lat, lng} (Maps JS) o [lat, lng].
List<List<double>> _latLngList(Object? raw) => [
      for (final p in (raw as List? ?? const []))
        if (p is Map && p['lat'] is num && p['lng'] is num)
          [(p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()]
        else if (p is List && p.length >= 2 && p[0] is num && p[1] is num)
          [(p[0] as num).toDouble(), (p[1] as num).toDouble()],
    ];

String _minsText(num secs) {
  final m = (secs / 60).round().clamp(1, 1 << 20);
  return m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}';
}

String _metersText(num meters) =>
    meters < 1000 ? '${((meters / 10).round() * 10).clamp(10, 990)} m' : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';

/// Lee la ruta del motor de Ohtli (`/v1/osrm/route` con `steps: true`): OSRM por calles a pie,
/// en bici o en auto, y el ruteador del GTFS de la CDMX en transporte público (con sus líneas,
/// estaciones, frecuencia y colores). El motor da una sola ruta.
RouteOption? parseEngineRoute(Map<String, dynamic> json) {
  final route = ((json['routes'] as List?) ?? const []).whereType<Map>().firstOrNull;
  if (route == null) return null;
  final profile = (json['profile'] ?? '').toString();
  final walkMode = switch (profile) { 'bike' => 'BICYCLING', 'car' => 'DRIVING', _ => 'WALKING' };
  final transit = [for (final t in (json['transit'] as List? ?? const [])) if (t is Map) t];
  var next = 0;
  final steps = <RouteStep>[];
  for (final raw in (json['steps'] as List? ?? const [])) {
    if (raw is! Map) continue;
    final text = (raw['instruction'] ?? '').toString().trim();
    final meters = (raw['distance_m'] as num?) ?? 0;
    final secs = (raw['duration_s'] as num?) ?? 0;
    final name = (raw['name'] ?? '').toString();
    // Los tramos en transporte llevan el nombre de su línea ("Metro Línea 2").
    if (next < transit.length && name.isNotEmpty && name == transit[next]['line']) {
      final t = transit[next++];
      final ride = (t['ride_s'] as num?) ?? secs;
      final headway = (t['headway_s'] as num?);
      final lineLabel = (t['line'] ?? '').toString();
      final short = RegExp(r'(?:L[ií]nea\s+)?([0-9A-Z]{1,4}(?:-[A-Z0-9]+)?)\s*$').firstMatch(lineLabel)?.group(1);
      steps.add(RouteStep(
        mode: 'TRANSIT',
        instruction: text,
        distanceText: _metersText(meters),
        durationText: _minsText(ride),
        durationSecs: ride.round(),
        lineName: short,
        lineLongName: lineLabel,
        vehicleName: (t['system'] ?? '').toString(),
        agencyName: (t['system'] ?? '').toString(),
        lineColor: (t['color'] as String?),
        departureStop: (t['from'] as String?),
        arrivalStop: (t['to'] as String?),
        headsign: (t['headsign'] as String?),
        numStops: (t['stops'] as num?)?.toInt(),
        headwayMins: headway == null ? null : (headway / 60).round().clamp(1, 120),
      ));
      continue;
    }
    if (meters <= 0 && text.startsWith('Llegaste')) continue;
    steps.add(RouteStep(
      mode: walkMode,
      instruction: text,
      distanceText: _metersText(meters),
      durationText: _minsText(secs),
      durationSecs: secs.round(),
    ));
  }
  final secs = (route['duration'] as num?) ?? 0;
  final meters = (route['distance'] as num?) ?? 0;
  final geo = route['geometry'];
  final coords = geo is Map ? (geo['coordinates'] as List?) : null;
  final transitSteps = [for (final s in steps) if (s.isTransit) s];
  return RouteOption(
    summary: transitSteps.isNotEmpty ? transitSteps.map((s) => s.lineLongName ?? s.lineLabel).join(' → ') : (json['profile_label'] ?? '').toString(),
    durationText: _minsText(secs),
    durationSecs: secs.round(),
    distanceText: _metersText(meters),
    distanceMeters: meters.round(),
    steps: steps,
    path: [
      for (final c in coords ?? const [])
        if (c is List && c.length >= 2) [(c[1] as num).toDouble(), (c[0] as num).toDouble()],
    ],
    provider: (json['provider'] ?? 'Motor de Ohtli').toString(),
  );
}

/// Etiquetas que ayudan a elegir entre las rutas ("Más rápida", "Menos transbordos"…).
Map<int, List<String>> routeBadges(List<RouteOption> routes) {
  final out = <int, List<String>>{for (int i = 0; i < routes.length; i++) i: []};
  if (routes.length < 2) return out;
  int best(int Function(RouteOption) f) {
    var bi = 0;
    for (int i = 1; i < routes.length; i++) {
      if (f(routes[i]) < f(routes[bi])) bi = i;
    }
    return bi;
  }

  out[best((r) => r.durationSecs)]!.add('Más rápida');
  if (routes.any((r) => r.transitSteps.isNotEmpty)) {
    final t = best((r) => r.transfers);
    if (routes.where((r) => r.transfers == routes[t].transfers).length < routes.length) out[t]!.add('Menos transbordos');
    final w = best((r) => r.walkingSecs);
    if (routes.where((r) => r.walkingSecs == routes[w].walkingSecs).length < routes.length) out[w]!.add('Menos caminata');
  } else {
    final d = best((r) => r.distanceMeters);
    if (d != best((r) => r.durationSecs)) out[d]!.add('Más corta');
  }
  return out;
}

/// Hora de salida planeada de un traslado: el día del viaje a la hora de salida de la parada
/// ("HH:mm"). Null si falta algo o si ya pasó (entonces Google usa la hora actual).
DateTime? plannedDeparture(DateTime? travelDate, String? hhmm, {DateTime? now}) {
  if (travelDate == null || hhmm == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(hhmm.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return null;
  final at = DateTime(travelDate.year, travelDate.month, travelDate.day, h, min);
  return at.isAfter(now ?? DateTime.now()) ? at : null;
}
