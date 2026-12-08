import 'dart:convert';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../models/trip_model.dart';
import 'itinerary_blackboard_service.dart';
import 'trip_branches.dart';
import 'trip_endpoints.dart';
import 'trip_service.dart';

/// El trazo por calles de cada tramo del viaje. Cada traslado guarda el suyo (`path`) y qué une
/// (`pathKey`): al aceptar un itinerario se parte el trazo que calculó el motor, y al editar
/// se vuelven a trazar solo los tramos cuyas paradas o medio cambiaron.

typedef LatLng = ({double lat, double lng});

// ---------------------------------------------------------------------------
// Polilínea codificada (formato de Google, 5 decimales)
// ---------------------------------------------------------------------------
String encodePath(List<List<double>> points) {
  final out = StringBuffer();
  int lastLat = 0, lastLng = 0;
  // Con aritmética y no con operadores de bits: en la web los bits van en 32 sin signo.
  void put(int v) {
    var n = v < 0 ? -2 * v - 1 : 2 * v;
    while (n >= 32) {
      out.writeCharCode(32 + n % 32 + 63);
      n = n ~/ 32;
    }
    out.writeCharCode(n + 63);
  }

  for (final p in points) {
    final lat = (p[0] * 1e5).round();
    final lng = (p[1] * 1e5).round();
    put(lat - lastLat);
    put(lng - lastLng);
    lastLat = lat;
    lastLng = lng;
  }
  return out.toString();
}

List<List<double>> decodePath(String encoded) {
  final out = <List<double>>[];
  int i = 0, lat = 0, lng = 0;
  int next() {
    int result = 0, factor = 1, b;
    do {
      b = encoded.codeUnitAt(i++) - 63;
      result += (b % 32) * factor;
      factor *= 32;
    } while (b >= 32 && i < encoded.length);
    return result.isOdd ? -((result + 1) ~/ 2) : result ~/ 2;
  }

  try {
    while (i < encoded.length) {
      lat += next();
      lng += next();
      out.add([lat / 1e5, lng / 1e5]);
    }
  } catch (_) {
    // Un trazo dañado no debe tumbar el mapa: se usa lo que se alcanzó a leer.
  }
  return out;
}

// ---------------------------------------------------------------------------
// Qué une cada tramo
// ---------------------------------------------------------------------------

/// Perfil de ruteo para el medio del traslado: a pie, en bici, en auto o en transporte público
/// (el motor lo rutea con el GTFS de la CDMX). Sin perfil ('other'), va en línea recta marcada
/// como estimada. Debe coincidir con route_profile_for del motor: si no, las claves no cuadran
/// y el editor volvería a trazar lo que escribió el motor.
String? routeProfileFor(String mode) {
  switch (mode) {
    case 'metro':
    case 'metrobus':
    case 'bus':
    case 'trolebus':
    case 'tren_ligero':
    case 'cablebus':
    case 'suburbano':
      return 'transit';
    case 'walking':
    case 'trajinera':
      return 'foot';
    case 'bike':
    case 'scooter':
      return 'bike';
    case 'taxi':
    case 'car':
      return 'car';
    default:
      return null;
  }
}

String legKey(LatLng from, LatLng to, String? profile) =>
    '${from.lat.toStringAsFixed(5)},${from.lng.toStringAsFixed(5)}>${to.lat.toStringAsFixed(5)},${to.lng.toStringAsFixed(5)}|${profile ?? 'recta'}';

/// Los extremos guardados en una clave (para la salida y el regreso, que no son paradas).
(LatLng, LatLng)? legEnds(String? key) {
  if (key == null) return null;
  final m = RegExp(r'^(-?[\d.]+),(-?[\d.]+)>(-?[\d.]+),(-?[\d.]+)\|').firstMatch(key);
  if (m == null) return null;
  double d(int g) => double.parse(m.group(g)!);
  return ((lat: d(1), lng: d(2)), (lat: d(3), lng: d(4)));
}

LatLng? _coords(PlaceSection? p) => (p?.lat != null && p?.lng != null) ? (lat: p!.lat!, lng: p.lng!) : null;

/// Un tramo por trazar.
class LegRequest {
  final String transferId;
  final LatLng from;
  final LatLng to;
  final String? profile;
  final String key;
  const LegRequest(this.transferId, this.from, this.to, this.profile, this.key);
}

/// Inicio y fin del recorrido que sirven para trazar la salida y el regreso: solo los que son un
/// punto aparte de las paradas (el punto de partida de un plan, el regreso a casa…). Si el
/// inicio es la primera parada, no hay tramo de salida que trazar.
({LatLng? start, LatLng? end}) legEndpoints(Map<String, dynamic>? startPoint, Map<String, dynamic>? endPoint, List<TripSection> sections) {
  final e = routeEndpointsOf(startPoint: startPoint, endPoint: endPoint, sections: sections);
  LatLng? pt(RouteEndpoint? p) => (p == null || p.sectionId != null) ? null : (lat: p.lat, lng: p.lng);
  return (start: pt(e.start), end: pt(e.end));
}

/// Los extremos de un traslado: sus paradas vecinas; antes de la primera parada, el inicio
/// del recorrido ([start]) y después de la última, el fin ([end]); si no, los que guardó su clave.
(LatLng?, LatLng?) _legEnds(List<TripSection> sections, int i, {LatLng? start, LatLng? end}) {
  final t = sections[i] as TransferSection;
  final (prev, next) = transferEnds(sections, i);
  final stored = legEnds(t.pathKey);
  final firstPlace = sections.indexWhere((s) => s is PlaceSection);
  final lastPlace = sections.lastIndexWhere((s) => s is PlaceSection);
  final bool beforeAll = firstPlace < 0 || i < firstPlace;
  final bool afterAll = lastPlace < 0 || i > lastPlace;
  final from = _coords(prev) ?? (beforeAll ? start : null) ?? stored?.$1;
  final to = _coords(next) ?? (afterAll ? end : null) ?? stored?.$2;
  return (from, to);
}

/// Un extremo de «Cómo llegar»: una parada o el inicio o fin del recorrido. [query] es lo que se
/// le pasa a Google Maps (coordenadas si las hay; si no, el nombre) y [leaveAt], la hora de salida
/// ("HH:mm") si se sabe.
typedef DirectionsStop = ({String name, String query, LatLng? point, String? leaveAt});

/// Los extremos de «Cómo llegar» del traslado [i]: sus paradas vecinas y, en la salida y el
/// regreso, el inicio y el fin del recorrido ([ends]) cuando son un punto aparte de las paradas
/// (el punto de partida de un plan, el regreso a casa). Null si le falta alguno. [coordsOf] da la
/// ubicación de una parada (por defecto, su lat/lng).
({DirectionsStop from, DirectionsStop to})? directionsEnds(
  List<TripSection> sections,
  int i,
  RouteEndpoints ends, {
  (double, double)? Function(PlaceSection p)? coordsOf,
}) {
  if (i < 0 || i >= sections.length || sections[i] is! TransferSection) return null;
  final (prev, next) = transferEnds(sections, i);
  final firstPlace = sections.indexWhere((s) => s is PlaceSection);
  final lastPlace = sections.lastIndexWhere((s) => s is PlaceSection);
  final bool beforeAll = firstPlace < 0 || i < firstPlace;
  final bool afterAll = lastPlace < 0 || i > lastPlace;

  DirectionsStop place(PlaceSection p, String fallback) {
    final c = coordsOf != null ? coordsOf(p) : (p.lat != null && p.lng != null ? (p.lat!, p.lng!) : null);
    final name = p.title.trim().isEmpty ? fallback : p.title.trim();
    return (
      name: name,
      query: c != null ? '${c.$1},${c.$2}' : '$name, Ciudad de México',
      point: c == null ? null : (lat: c.$1, lng: c.$2),
      leaveAt: p.departureTime ?? p.arrivalTime,
    );
  }

  DirectionsStop? point(RouteEndpoint? e) => (e == null || e.sectionId != null)
      ? null
      : (name: e.name, query: '${e.lat},${e.lng}', point: (lat: e.lat, lng: e.lng), leaveAt: null);

  // Viajes que no guardan su inicio o fin (startPoint/endPoint): los puntos con que se trazó el
  // tramo (su clave), como en el mapa.
  final t = sections[i] as TransferSection;
  final stored = legEnds(t.pathKey);
  DirectionsStop? storedPoint(LatLng? p, RouteEndpoint? saved, String name) => (p == null || (saved != null && !saved.derived))
      ? null
      : (name: name, query: '${p.lat},${p.lng}', point: p, leaveAt: null);

  final from = prev != null
      ? place(prev, 'Parada anterior')
      : (beforeAll ? point(ends.start) ?? storedPoint(stored?.$1, ends.start, 'Punto de partida') : null);
  final to = next != null
      ? place(next, 'Siguiente parada')
      : (afterAll
          ? point(ends.end) ??
              storedPoint(stored?.$2, ends.end, t.notes.contains('Regreso') ? 'Punto de partida' : 'Punto final')
          : null);
  return from == null || to == null ? null : (from: from, to: to);
}

/// Los tramos cuyo trazo ya no corresponde (o nunca se trazó): sus paradas vecinas o su medio
/// cambiaron. La salida y el regreso van del inicio ([start]) y al fin ([end]) del recorrido
/// (ver [legEndpoints]); sin ellos, conservan los puntos que guardó su clave.
List<LegRequest> staleLegs(List<TripSection> sections, {LatLng? start, LatLng? end}) {
  final out = <LegRequest>[];
  for (int i = 0; i < sections.length; i++) {
    final t = sections[i];
    if (t is! TransferSection) continue;
    final (from, to) = _legEnds(sections, i, start: start, end: end);
    if (from == null || to == null) continue;
    final profile = routeProfileFor(t.mode);
    final key = legKey(from, to, profile);
    // En transporte público trazado antes de guardar qué partes son a pie y en qué va cada una,
    // se vuelve a trazar para dibujarlas punteadas y del color de su medio.
    final bool missingParts = profile == 'transit' && t.path != null && !t.pathEstimated && pathPartsIncomplete(t.pathParts);
    if (key != t.pathKey || missingParts) out.add(LegRequest(t.id, from, to, profile, key));
  }
  return out;
}

/// Un tramo trazado.
class LegRoute {
  final List<List<double>> points;
  final double? km;
  final int? mins;

  /// Línea recta de respaldo (sin ruteo por calles).
  final bool estimated;

  /// En transporte público, las partes a pie y a bordo (ver [encodePathParts]).
  final String? parts;
  const LegRoute(this.points, {this.km, this.mins, this.estimated = false, this.parts});

  factory LegRoute.straight(LatLng a, LatLng b) => LegRoute([
        [a.lat, a.lng],
        [b.lat, b.lng],
      ], estimated: true);
}

/// Un trazo nuevo que no mejora el guardado: es la recta de respaldo (el motor falló) y el
/// tramo ya tenía trazo por calles entre los mismos puntos. Pasa al volver a trazar un tramo en
/// transporte público solo para saber qué partes son a pie: se conserva el que había.
bool keepsSavedPath(TransferSection t, LegRequest req, LegRoute route) =>
    route.estimated && t.path != null && !t.pathEstimated && t.pathKey == req.key;

/// Pone el trazo en el traslado. Si los minutos y km los había calculado Ohtli, se cambian por
/// los de la ruta; si los escribió la persona, se respetan.
TransferSection applyLeg(TransferSection t, LegRequest req, LegRoute route) {
  final useRoute = t.isEstimated && !route.estimated;
  return t.copyWith(
    path: encodePath(route.points),
    pathKey: req.key,
    pathEstimated: route.estimated,
    pathParts: route.parts,
    clearPathParts: route.parts == null,
    durationMins: useRoute ? route.mins : null,
    distanceKm: useRoute ? route.km : null,
  );
}

// ---------------------------------------------------------------------------
// Partes a pie y a bordo de un tramo en transporte público
// ---------------------------------------------------------------------------

/// Una parte del trazo de un traslado: a pie o a bordo, entre dos puntos del trazo (índices).
/// A bordo, [mode] es el medio en que se va (metro, metrobus, trolebus, bus…): un tramo «en
/// metro» puede llevar también trolebús o metrobús, y cada uno se pinta de su color.
typedef PathPart = ({bool walk, int from, int to, String? mode});

/// «w0-30,r30-68:metro,w68-69,r69-99:trolebus,w99-108».
String encodePathParts(List<PathPart> parts) => parts
    .map((p) => '${p.walk ? 'w' : 'r'}${p.from}-${p.to}${!p.walk && p.mode != null ? ':${p.mode}' : ''}')
    .join(',');

/// Lee las partes guardadas; null si no hay o si no cuadran con un trazo de [length] puntos.
List<PathPart>? decodePathParts(String? raw, int length) {
  if (raw == null || raw.isEmpty || length < 2) return null;
  final out = <PathPart>[];
  for (final m in RegExp(r'([wr])(\d+)-(\d+)(?::([a-z_]+))?').allMatches(raw)) {
    final a = int.parse(m.group(2)!), b = int.parse(m.group(3)!);
    if (b <= a || b >= length || (out.isNotEmpty && out.last.to != a)) return null;
    final walk = m.group(1) == 'w';
    out.add((walk: walk, from: a, to: b, mode: walk ? null : m.group(4)));
  }
  return out.isEmpty ? null : out;
}

/// Faltan las partes o alguna parte a bordo no dice en qué medio va (las guardadas antes de
/// que el motor lo dijera): hay que volver a trazar el tramo.
bool pathPartsIncomplete(String? raw) => raw == null || RegExp(r'r\d+-\d+(?![\d:])').hasMatch(raw);

/// El medio de una indicación a bordo del motor («Toma el Trolebús Línea 1…»); null si es a pie.
String? transitModeOfStep(String instruction) {
  if (!isRideStep(instruction)) return null;
  final t = instruction.toLowerCase();
  if (t.contains('metrobús') || t.contains('metrobus')) return 'metrobus';
  if (t.contains('trolebús') || t.contains('trolebus')) return 'trolebus';
  if (t.contains('tren ligero')) return 'tren_ligero';
  if (t.contains('cablebús') || t.contains('cablebus')) return 'cablebus';
  if (t.contains('suburbano') || t.contains('interurbano')) return 'suburbano';
  if (t.contains('metro')) return 'metro';
  return 'bus';
}

const _kRideModes = {'metro', 'metrobus', 'trolebus', 'tren_ligero', 'cablebus', 'suburbano', 'bus'};

/// Una indicación del motor en transporte público es a bordo si dice qué tomar o dónde bajar;
/// lo demás («Camina 200 m…», los transbordos a pie) es a pie.
bool isRideStep(String instruction) {
  final t = instruction.trim().toLowerCase();
  return t.startsWith('toma') || t.startsWith('aborda') || t.startsWith('sube') || t.contains(' baja en ');
}

/// Parte el trazo de un tramo en transporte público según sus indicaciones ([steps]: a pie o
/// no y metros, en orden). Las caminatas de las orillas se miden desde cada extremo (van por
/// calles y miden lo que dicen); lo que queda en medio se reparte en proporción.
List<PathPart> transitParts(List<List<double>> pts, List<({bool walk, double meters, String? mode})> steps) {
  final n = pts.length;
  if (n < 2) return const [];
  final legs = [for (final st in steps) if (st.meters > 0) st];
  if (legs.isEmpty) return [(walk: false, from: 0, to: n - 1, mode: null)];
  final cum = <double>[0];
  for (int i = 1; i < n; i++) {
    cum.add(cum.last + metersBetween(pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]));
  }
  final total = cum.last;
  int lead = 0;
  while (lead < legs.length && legs[lead].walk) {
    lead++;
  }
  int tail = legs.length;
  while (tail > lead && legs[tail - 1].walk) {
    tail--;
  }
  // Distancia desde el inicio en la que termina cada pedazo.
  final ends = List<double>.filled(legs.length, total);
  double acc = 0;
  for (int k = 0; k < lead; k++) {
    acc += legs[k].meters;
    ends[k] = math.min(acc, total);
  }
  double back = 0;
  for (int k = legs.length - 1; k >= tail; k--) {
    ends[k] = math.max(0, total - back);
    back += legs[k].meters;
  }
  final double s0 = lead > 0 ? ends[lead - 1] : 0;
  final double e0 = math.max(s0, total - back);
  final double middle = [for (int k = lead; k < tail; k++) legs[k].meters].fold(0.0, (a, b) => a + b);
  double run = 0;
  for (int k = lead; k < tail; k++) {
    run += legs[k].meters;
    ends[k] = middle > 0 ? s0 + (e0 - s0) * run / middle : e0;
  }
  ends[legs.length - 1] = total;

  int nearest(double d, int from) {
    int best = from;
    for (int i = from; i < n; i++) {
      if ((cum[i] - d).abs() < (cum[best] - d).abs()) best = i;
      if (cum[i] > d) break;
    }
    return best;
  }

  final out = <PathPart>[];
  int at = 0;
  for (int k = 0; k < legs.length; k++) {
    final to = k == legs.length - 1 ? n - 1 : nearest(ends[k], at);
    if (to <= at) continue;
    final mode = legs[k].walk ? null : legs[k].mode;
    if (out.isNotEmpty && out.last.walk == legs[k].walk && out.last.mode == mode) {
      out[out.length - 1] = (walk: legs[k].walk, from: out.last.from, to: to, mode: mode);
    } else {
      out.add((walk: legs[k].walk, from: at, to: to, mode: mode));
    }
    at = to;
  }
  return out;
}

/// Las partes de un tramo en transporte público a partir de la respuesta del motor. Si el
/// motor las da ([rawParts]: tipo, índices del trazo y medio), se usan tal cual; si no, se
/// estiman con sus indicaciones.
String? transitPartsFromEngine(List<List<double>> pts, Object? rawSteps, {Object? rawParts}) {
  if (pts.length < 2) return null;
  final exact = _engineParts(pts.length, rawParts);
  if (exact != null) return encodePathParts(exact);
  final steps = <({bool walk, double meters, String? mode})>[
    for (final st in rawSteps is List ? rawSteps : const [])
      if (st is Map)
        (
          walk: !isRideStep((st['instruction'] ?? '').toString()),
          meters: ((st['distance_m'] ?? st['distance']) as num?)?.toDouble() ?? 0,
          mode: transitModeOfStep((st['instruction'] ?? '').toString()),
        ),
  ];
  if (steps.isEmpty) return null;
  return encodePathParts(transitParts(pts, steps));
}

/// Las partes que da el motor ([{kind: walk|ride, from, to, mode}]), si cuadran con el trazo.
List<PathPart>? _engineParts(int length, Object? raw) {
  if (raw is! List || raw.isEmpty) return null;
  final out = <PathPart>[];
  for (final p in raw) {
    if (p is! Map) return null;
    final a = (p['from'] as num?)?.toInt(), b = (p['to'] as num?)?.toInt();
    if (a == null || b == null || b <= a || b >= length || (out.isEmpty ? a != 0 : out.last.to != a)) return null;
    final walk = p['kind'] != 'ride';
    final mode = p['mode']?.toString();
    out.add((walk: walk, from: a, to: b, mode: walk ? null : (_kRideModes.contains(mode) ? mode : 'bus')));
  }
  return out.last.to == length - 1 ? out : null;
}

// ---------------------------------------------------------------------------
// Al aceptar: partir el trazo del motor por tramos
// ---------------------------------------------------------------------------

double _d2(List<double> p, LatLng q) {
  final dy = p[0] - q.lat, dx = (p[1] - q.lng) * math.cos(q.lat * math.pi / 180);
  return dx * dx + dy * dy;
}

/// Parte un trazo continuo (salida → paradas → llegada) en un tramo por cada hueco: antes de
/// la primera parada, entre paradas y después de la última. Cada corte es el punto del trazo
/// más cercano a la parada, siempre hacia adelante.
List<List<List<double>>> splitRouteAtStops(List<List<double>> geometry, List<LatLng> stops) {
  if (geometry.length < 2) return const [];
  final cuts = <int>[0];
  int from = 0;
  for (final s in stops) {
    int best = from;
    double bestD = double.infinity;
    for (int i = from; i < geometry.length; i++) {
      final d = _d2(geometry[i], s);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    cuts.add(best);
    from = best;
  }
  cuts.add(geometry.length - 1);
  final last = geometry.length - 1;
  return [
    for (int k = 0; k + 1 < cuts.length; k++)
      geometry.sublist(math.min(cuts[k], last - 1), math.min(geometry.length, math.max(cuts[k] + 1, cuts[k + 1]) + 1)),
  ];
}

/// Lee el trazo de una opción del motor como puntos [lat, lng].
List<List<double>> optionGeometry(Map option) {
  final raw = (option['osm_route_geometry'] as List?) ??
      (option['osm_route'] is Map ? (option['osm_route']['coordinates'] as List?) : null) ??
      const [];
  final out = <List<double>>[];
  for (final pt in raw) {
    if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num) {
      final a = (pt[0] as num).toDouble(), b = (pt[1] as num).toDouble();
      // El motor da [lat, lng]; por si llega GeoJSON ([lng, lat]) en la CDMX (lat > 0, lng < 0).
      out.add(a < 0 && b > 0 ? [b, a] : [a, b]);
    }
  }
  return out;
}

/// Al aceptar un itinerario: cada traslado se queda con su pedazo del trazo del motor.
List<TripSection> withEngineRoute(List<TripSection> sections, List<List<double>> geometry) {
  final places = sections.whereType<PlaceSection>().toList();
  final stops = [for (final p in places) _coords(p)];
  if (geometry.length < 2 || stops.any((c) => c == null)) return sections;
  final legs = splitRouteAtStops(geometry, stops.cast<LatLng>());
  if (legs.length != places.length + 1) return sections;
  final start = (lat: geometry.first[0], lng: geometry.first[1]);
  final end = (lat: geometry.last[0], lng: geometry.last[1]);
  final out = <TripSection>[];
  int seen = 0;
  for (int i = 0; i < sections.length; i++) {
    final s = sections[i];
    if (s is PlaceSection) seen++;
    if (s is! TransferSection) {
      out.add(s);
      continue;
    }
    final bool anyPlaceAfter = sections.skip(i + 1).any((x) => x is PlaceSection);
    final int leg = seen == 0 ? 0 : (anyPlaceAfter ? seen : places.length);
    final profile = routeProfileFor(s.mode);
    // El trazo del motor es a pie: en transporte público el tramo se deja sin trazo para que
    // se rutee con su línea (traceStaleLegs / el editor).
    if (profile == 'transit') {
      out.add(s);
      continue;
    }
    final from = seen == 0 ? start : stops[seen - 1]!;
    final to = anyPlaceAfter ? stops[seen]! : end;
    final key = legKey(from, to, profile);
    out.add(s.copyWith(path: encodePath(legs[leg]), pathKey: key, pathEstimated: false));
  }
  return out;
}

// ---------------------------------------------------------------------------
// Para dibujar
// ---------------------------------------------------------------------------

/// El trazo del traslado que une [fromId] con [toId], si lo hay.
List<List<double>>? pathBetween(List<TripSection> sections, String fromId, String toId) {
  for (int i = 0; i < sections.length; i++) {
    final t = sections[i];
    if (t is! TransferSection || t.path == null) continue;
    final (prev, next) = transferEnds(sections, i);
    if (prev?.id == fromId && next?.id == toId) return decodePath(t.path!);
  }
  return null;
}

/// El trazo de los tramos que no unen dos paradas: la salida desde el punto de partida (antes
/// de la primera parada) y el regreso o la llegada (después de la última).
List<List<List<double>>> outerLegPaths(List<TripSection> sections) {
  final firstPlace = sections.indexWhere((s) => s is PlaceSection);
  final lastPlace = sections.lastIndexWhere((s) => s is PlaceSection);
  return [
    for (int i = 0; i < sections.length; i++)
      if (sections[i] is TransferSection &&
          (sections[i] as TransferSection).path != null &&
          (firstPlace < 0 || i < firstPlace || i > lastPlace))
        decodePath((sections[i] as TransferSection).path!),
  ];
}

/// El recorrido completo sin ramas, de la salida a la llegada: el trazo guardado de cada tramo
/// o una línea recta donde no lo hay. Null si ningún tramo tiene trazo (se dibuja como antes).
List<List<double>>? fullRoute(List<TripSection> sections) {
  if (hasBranches(sections) || !sections.any((s) => s is TransferSection && s.path != null)) return null;
  final out = <List<double>>[];
  void add(List<List<double>> pts) {
    for (final p in pts) {
      if (out.isNotEmpty && out.last[0] == p[0] && out.last[1] == p[1]) continue;
      out.add(p);
    }
  }

  PlaceSection? last;
  bool legDrawn = false;
  for (int i = 0; i < sections.length; i++) {
    final s = sections[i];
    if (s is TransferSection) {
      if (s.path != null) {
        add(decodePath(s.path!));
        legDrawn = true;
      }
    } else if (s is PlaceSection) {
      final c = _coords(s);
      if (c == null) continue;
      if (last != null && !legDrawn) add([[last.lat!, last.lng!], [c.lat, c.lng]]);
      if (out.isEmpty) add([[c.lat, c.lng]]);
      last = s;
      legDrawn = false;
    }
  }
  return out.length >= 2 ? out : null;
}

/// Un pedazo del recorrido para dibujarlo: a pie va punteado y en un vehículo, como línea del
/// color de su medio.
class RouteLegDraw {
  final List<List<double>> points;
  final String mode;

  /// Línea recta: no hay trazo guardado (o el guardado es de respaldo).
  final bool estimated;

  /// Aquí se sube o se baja de un vehículo a media ruta (dentro de un traslado): se marca.
  final bool change;

  /// Paradas que une el traslado al que pertenece (null = el inicio o el fin del recorrido).
  final String? fromId;
  final String? toId;

  const RouteLegDraw(this.points, this.mode, {this.estimated = false, this.change = false, this.fromId, this.toId});
}

/// Distancia (m) a partir de la cual el trazo no toca la parada (el motor lo ajusta a la calle
/// más cercana) y se une con un pedazo a pie.
const double kRouteConnectorMeters = 12;

/// Más lejos que esto, el hueco no es el ajuste a la calle: se une con una recta estimada.
const double _kConnectorWalkMeters = 250;

double _gap(LatLng a, List<double> b) => metersBetween(a.lat, a.lng, b[0], b[1]);

/// El recorrido en pedazos para dibujarlo, de la salida a la llegada y por cada rama: el trazo
/// guardado de cada traslado partido en lo que va a pie y lo que va a bordo, o una recta donde
/// no hay trazo. El trazo se une con la parada, el inicio y el fin cuando no los toca, para que
/// la ruta empiece y acabe justo en sus marcas. [start] y [end] son el inicio y el fin del
/// recorrido; [coordsOf], la ubicación de cada parada (por defecto, su lat/lng).
List<RouteLegDraw> routePieces(
  List<TripSection> sections, {
  LatLng? start,
  LatLng? end,
  LatLng? Function(PlaceSection p)? coordsOf,
}) {
  LatLng? at(PlaceSection p) => coordsOf != null ? coordsOf(p) : _coords(p);
  final layout = branchLayout(sections);
  final places = {for (final s in sections) if (s is PlaceSection) s.id: s};
  final firstPlace = sections.indexWhere((s) => s is PlaceSection);
  final lastPlace = sections.lastIndexWhere((s) => s is PlaceSection);

  // Traslados de cada par de paradas («a>b»), de la salida («>b») y de la llegada («a>»).
  final legs = <String, List<TransferSection>>{};
  for (int i = 0; i < sections.length; i++) {
    final t = sections[i];
    if (t is! TransferSection) continue;
    final (prev, next) = transferEnds(sections, i);
    final from = firstPlace >= 0 && i < firstPlace ? '' : prev?.id ?? '';
    final to = i > lastPlace ? '' : next?.id ?? '';
    legs.putIfAbsent('$from>$to', () => []).add(t);
  }

  final out = <RouteLegDraw>[];
  void straight(LatLng a, LatLng b, String mode, String? fromId, String? toId) {
    if (metersBetween(a.lat, a.lng, b.lat, b.lng) < 1) return;
    out.add(RouteLegDraw([
      [a.lat, a.lng],
      [b.lat, b.lng],
    ], mode, estimated: true, fromId: fromId, toId: toId));
  }

  void connect(LatLng a, List<double> b, String? fromId, String? toId) {
    final d = _gap(a, b);
    if (d < kRouteConnectorMeters) return;
    out.add(RouteLegDraw([
      [a.lat, a.lng],
      b,
    ], d > _kConnectorWalkMeters ? 'other' : 'walking', estimated: d > _kConnectorWalkMeters, fromId: fromId, toId: toId));
  }

  /// Los traslados [ts] de [a] a [b], uno tras otro.
  void chain(List<TransferSection> ts, LatLng a, LatLng b, String? fromId, String? toId) {
    List<double>? cursor;
    for (final t in ts) {
      final pts = t.path == null ? const <List<double>>[] : decodePath(t.path!);
      if (pts.length < 2) continue;
      if (cursor == null) {
        connect(a, pts.first, fromId, toId);
      } else if (metersBetween(cursor[0], cursor[1], pts.first[0], pts.first[1]) >= kRouteConnectorMeters) {
        out.add(RouteLegDraw([cursor, pts.first], 'walking', fromId: fromId, toId: toId));
      }
      final parts = t.pathEstimated ? null : decodePathParts(t.pathParts, pts.length);
      if (parts == null) {
        out.add(RouteLegDraw(pts, t.mode, estimated: t.pathEstimated, fromId: fromId, toId: toId));
      } else {
        for (final (k, part) in parts.indexed) {
          out.add(RouteLegDraw(pts.sublist(part.from, part.to + 1), part.walk ? 'walking' : (part.mode ?? t.mode),
              change: k > 0, fromId: fromId, toId: toId));
        }
      }
      cursor = pts.last;
    }
    if (cursor == null) {
      // Sin trazo: recta del medio del traslado (o de ninguno si no hay traslado).
      straight(a, b, ts.isEmpty ? 'other' : ts.first.mode, fromId, toId);
    } else {
      final d = _gap(b, cursor);
      if (d >= kRouteConnectorMeters) {
        out.add(RouteLegDraw([cursor, [b.lat, b.lng]], d > _kConnectorWalkMeters ? 'other' : 'walking',
            estimated: d > _kConnectorWalkMeters, fromId: fromId, toId: toId));
      }
    }
  }

  // La parada con ubicación desde la que se llega a [id] (si no tiene, la anterior que sí).
  String? anchor(String? id) {
    var cur = id;
    for (int guard = 0; cur != null && guard < 500; guard++) {
      final p = places[cur];
      if (p != null && at(p) != null) return cur;
      final f = layout.from[cur];
      cur = (f == null || f.isEmpty) ? null : f.first;
    }
    return null;
  }

  List<double>? firstPoint(List<TransferSection> ts) {
    for (final t in ts) {
      final pts = t.path == null ? const <List<double>>[] : decodePath(t.path!);
      if (pts.isNotEmpty) return pts.first;
    }
    return null;
  }

  List<double>? lastPoint(List<TransferSection> ts) {
    for (final t in ts.reversed) {
      final pts = t.path == null ? const <List<double>>[] : decodePath(t.path!);
      if (pts.isNotEmpty) return pts.last;
    }
    return null;
  }

  // La salida: del inicio del recorrido a la primera parada con ubicación.
  final withCoords = [for (final s in sections) if (s is PlaceSection && at(s) != null) s];
  if (withCoords.isNotEmpty) {
    final first = withCoords.first;
    final here = at(first)!;
    final ts = [for (final e in legs.entries) if (e.key.startsWith('>')) ...e.value];
    final fp = firstPoint(ts);
    final from = start ?? legEnds(ts.firstOrNull?.pathKey)?.$1 ?? (fp == null ? null : (lat: fp[0], lng: fp[1]));
    if (from != null) {
      if (ts.isNotEmpty) {
        chain(ts, from, here, null, first.id);
      } else if (metersBetween(from.lat, from.lng, here.lat, here.lng) >= kSameEndpointMeters) {
        straight(from, here, 'other', null, first.id);
      }
    }
  }

  // De parada en parada, por cada rama.
  for (final s in withCoords) {
    final here = at(s)!;
    for (final f in layout.from[s.id] ?? const <String>[]) {
      final a = anchor(f);
      if (a == null || a == s.id) continue;
      chain(legs['$f>${s.id}'] ?? const <TransferSection>[], at(places[a]!)!, here, a, s.id);
    }
  }

  // La llegada: de donde termina el recorrido (o cada rama) al fin.
  bool returned = false;
  for (final e in legs.entries) {
    if (!e.key.endsWith('>') || e.key == '>') continue;
    final a = anchor(e.key.substring(0, e.key.length - 1));
    if (a == null) continue;
    final lp = lastPoint(e.value);
    final b = end ?? legEnds(e.value.last.pathKey)?.$2 ?? (lp == null ? null : (lat: lp[0], lng: lp[1]));
    if (b == null) continue;
    chain(e.value, at(places[a]!)!, b, a, null);
    returned = true;
  }
  if (!returned && end != null && withCoords.isNotEmpty && !hasBranches(sections)) {
    final last = withCoords.last;
    final here = at(last)!;
    if (metersBetween(here.lat, here.lng, end.lat, end.lng) >= kSameEndpointMeters) {
      straight(here, end, 'other', last.id, null);
    }
  }
  return out;
}

/// Los pedazos de una propuesta del motor (antes de aceptarla): su trazo partido en cada
/// parada, cada tramo con el medio que dice el motor (`transport_mode` de la parada a la que
/// llega y el del tramo final) y unido al inicio, a las paradas y al fin. Null si no trae trazo.
List<RouteLegDraw>? optionPieces(Map option, {LatLng? start, LatLng? end}) {
  final geometry = optionGeometry(option);
  if (geometry.length < 2) return null;
  LatLng? pt(Object? raw) {
    if (raw is! Map) return null;
    final loc = raw['location'] is Map ? raw['location'] as Map : raw;
    final lat = loc['lat'] ?? loc['latitude'], lng = loc['lng'] ?? loc['longitude'];
    return lat is num && lng is num ? (lat: lat.toDouble(), lng: lng.toDouble()) : null;
  }

  final route = [for (final r in (option['route'] as List?) ?? const []) if (r is Map && pt(r) != null) r];
  final stops = [for (final r in route) pt(r)!];
  final legs = splitRouteAtStops(geometry, stops);
  if (legs.length != stops.length + 1) return null;
  final finalLeg = option['final_leg'];
  String modeOf(Object? raw) => normalizeLegMode(raw?.toString());
  final out = <RouteLegDraw>[];
  for (int k = 0; k < legs.length; k++) {
    final pts = legs[k];
    final mode = k < route.length ? modeOf(route[k]['transport_mode']) : modeOf(finalLeg is Map ? finalLeg['transport_mode'] : null);
    final LatLng? a = k == 0 ? start : stops[k - 1];
    final LatLng? b = k < stops.length ? stops[k] : end;
    final fromId = k == 0 ? null : 'stop$k';
    final toId = k < stops.length ? 'stop${k + 1}' : null;
    if (pts.length < 2) continue;
    // Si el tramo casi no se mueve (sale de la primera parada o ya está en el fin), solo se une.
    final len = metersBetween(pts.first[0], pts.first[1], pts.last[0], pts.last[1]);
    if (a != null && _gap(a, pts.first) >= kRouteConnectorMeters) {
      out.add(RouteLegDraw([[a.lat, a.lng], pts.first], 'walking', fromId: fromId, toId: toId));
    }
    if (len >= 1 || pts.length > 2) out.add(RouteLegDraw(pts, mode, fromId: fromId, toId: toId));
    if (b != null && _gap(b, pts.last) >= kRouteConnectorMeters) {
      out.add(RouteLegDraw([pts.last, [b.lat, b.lng]], 'walking', fromId: fromId, toId: toId));
    }
  }
  return out.isEmpty ? null : out;
}

/// Medio de un tramo del motor como medio de traslado (walking, bike, transit → metro…).
String normalizeLegMode(String? raw) {
  final r = (raw ?? '').toLowerCase();
  if (r.isEmpty || r.contains('walk') || r.contains('foot') || r.contains('pie')) return 'walking';
  if (r.contains('bik') || r.contains('bici') || r.contains('cycl')) return 'bike';
  if (r.contains('taxi')) return 'taxi';
  if (r == 'car' || r.contains('driv') || r.contains('auto')) return 'car';
  if (r.contains('metrob')) return 'metrobus';
  if (r.contains('bus') || r.contains('cami')) return 'bus';
  return 'metro';
}

/// Lo mismo que [routePieces] sin inicio ni fin aparte; null si ningún traslado tiene trazo
/// (US-33: el mapa se dibuja como antes).
List<RouteLegDraw>? fullRouteLegs(List<TripSection> sections) {
  if (fullRoute(sections) == null) return null;
  final out = routePieces(sections);
  return out.isEmpty ? null : out;
}

// ---------------------------------------------------------------------------
// Ruteo con el motor
// ---------------------------------------------------------------------------

/// Traza un tramo con el servicio de rutas del motor (/v1/osrm/route). Sin perfil (transporte
/// público) o si el servicio no responde, devuelve la línea recta marcada como estimada.
Future<LegRoute> routeLeg(LegRequest req) async {
  if (req.profile == null) return LegRoute.straight(req.from, req.to);
  String? token;
  try {
    token = await FirebaseAuth.instance.currentUser?.getIdToken();
  } catch (_) {}
  for (final base in ItineraryBlackboardService.apiBases) {
    try {
      final res = await http
          .post(
            Uri.parse('$base/v1/osrm/route'),
            headers: {'Content-Type': 'application/json', 'Authorization': ?(token == null ? null : 'Bearer $token')},
            body: jsonEncode({
              'origin': {'lat': req.from.lat, 'lng': req.from.lng},
              'destination': {'lat': req.to.lat, 'lng': req.to.lng},
              'profile': req.profile,
              // En transporte público, las indicaciones dicen qué partes son a pie.
              if (req.profile == 'transit') 'steps': true,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) continue;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final route = ((data['routes'] as List?) ?? const []).firstOrNull;
      if (route is! Map) continue;
      final geo = route['geometry'];
      final coords = geo is Map ? (geo['coordinates'] as List?) : null;
      final pts = <List<double>>[
        for (final c in coords ?? const [])
          if (c is List && c.length >= 2) [(c[1] as num).toDouble(), (c[0] as num).toDouble()],
      ];
      if (pts.length < 2) continue;
      final estimated = data['estimated'] == true;
      return LegRoute(
        pts,
        km: double.parse((((route['distance'] as num?)?.toDouble() ?? 0) / 1000).toStringAsFixed(2)),
        mins: (((route['duration'] as num?)?.toDouble() ?? 0) / 60).round().clamp(1, 1 << 20),
        estimated: estimated,
        parts: req.profile == 'transit' && !estimated
            ? transitPartsFromEngine(pts, data['steps'] ?? route['steps'], rawParts: data['parts'])
            : null,
      );
    } catch (_) {}
  }
  return LegRoute.straight(req.from, req.to);
}

// ---------------------------------------------------------------------------
// Indicaciones paso a paso (para el PDF «con indicaciones»)
// ---------------------------------------------------------------------------

String _meters(num m) => m < 1000 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(1)} km';

/// Indicaciones de un tramo según el servicio de rutas del motor (steps: true). Vacío si el
/// medio no tiene ruteo (transporte público) o si el servicio no las da.
Future<List<String>> legSteps(LatLng from, LatLng to, String profile) async {
  final data = await engineRouteJson(from, to, profile);
  if (data == null) return const [];
  final route = ((data['routes'] as List?) ?? const []).firstOrNull;
  final raw = (data['steps'] as List?) ?? (route is Map ? route['steps'] as List? : null) ?? const [];
  final out = <String>[];
  for (final st in raw) {
    if (st is! Map) continue;
    final text = (st['instruction'] ?? '').toString().trim();
    if (text.isEmpty) continue;
    final d = (st['distance_m'] ?? st['distance']) as num?;
    out.add(d != null && d >= 20 ? '$text · ${_meters(d)}' : text);
  }
  return out;
}

/// La ruta completa del motor (`/v1/osrm/route` con `steps: true`): trazo, distancia, tiempo,
/// indicaciones y, en transporte público, las líneas del GTFS de la CDMX. Null si no responde
/// o si solo pudo estimar una recta.
Future<Map<String, dynamic>?> engineRouteJson(LatLng from, LatLng to, String profile) async {
  String? token;
  try {
    token = await FirebaseAuth.instance.currentUser?.getIdToken();
  } catch (_) {}
  for (final base in ItineraryBlackboardService.apiBases) {
    try {
      final res = await http
          .post(
            Uri.parse('$base/v1/osrm/route'),
            headers: {'Content-Type': 'application/json', 'Authorization': ?(token == null ? null : 'Bearer $token')},
            body: jsonEncode({
              'origin': {'lat': from.lat, 'lng': from.lng},
              'destination': {'lat': to.lat, 'lng': to.lng},
              'profile': profile,
              'steps': true,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) continue;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      if (data['estimated'] == true) return null;
      return data;
    } catch (_) {}
  }
  return null;
}

/// Indicaciones de cada traslado que se pueda rutear, por id de traslado.
Future<Map<String, List<String>>> legDirections(List<TripSection> sections, {LatLng? start, LatLng? end}) async {
  final out = <String, List<String>>{};
  for (int i = 0; i < sections.length; i++) {
    final t = sections[i];
    if (t is! TransferSection) continue;
    final profile = routeProfileFor(t.mode);
    if (profile == null) continue;
    final (from, to) = _legEnds(sections, i, start: start, end: end);
    if (from == null || to == null) continue;
    final steps = await legSteps(from, to, profile);
    if (steps.isNotEmpty) out[t.id] = steps;
  }
  return out;
}

/// Traza varios tramos de 4 en 4 (el motor limita las peticiones seguidas).
Future<Map<String, (LegRequest, LegRoute)>> _routeAll(List<LegRequest> legs) async {
  final results = <String, (LegRequest, LegRoute)>{};
  for (int i = 0; i < legs.length; i += 4) {
    await Future.wait([
      for (final r in legs.skip(i).take(4)) routeLeg(r).then((route) => results[r.transferId] = (r, route)),
    ]);
  }
  return results;
}

/// Traza (sin guardar) los tramos que no tienen trazo o lo tienen viejo, hasta [max]. Sirve
/// para dibujar el mapa o el PDF de un viaje que todavía no los tiene.
Future<List<TripSection>> traceLegsInMemory(List<TripSection> sections, {LatLng? start, LatLng? end, int max = 20}) async {
  final stale = staleLegs(sections, start: start, end: end);
  if (stale.isEmpty) return sections;
  final results = await _routeAll(stale.take(max).toList());
  return [
    for (final s in sections)
      (s is TransferSection && results[s.id] != null && !keepsSavedPath(s, results[s.id]!.$1, results[s.id]!.$2))
          ? applyLeg(s, results[s.id]!.$1, results[s.id]!.$2)
          : s,
  ];
}

/// Traza en segundo plano los tramos de un viaje que no tienen trazo o lo tienen viejo (p. ej.
/// los de transporte público recién aceptados, o la salida y el regreso al punto de partida).
/// Escribe en transacción y solo donde el tramo sigue uniendo lo mismo, para no pisar a quien
/// edite mientras tanto. Devuelve el contenido como quedó (null si no había nada que trazar).
Future<List<TripSection>?> traceStaleLegs(String ownerId, String tripId) async {
  final service = TripService();
  final content = await service.getTripContent(ownerId, tripId);
  if (content == null) return null;
  final trip = await service.getTrip(ownerId, tripId);
  final ends = legEndpoints(trip?.startPoint, trip?.endPoint, content.sections);
  final stale = staleLegs(content.sections, start: ends.start, end: ends.end);
  if (stale.isEmpty) return null;
  final results = await _routeAll(stale.take(20).toList());
  final me = FirebaseAuth.instance.currentUser;
  final (_, after) = await service.changeTripContent(ownerId, tripId, (sections) {
    final current = {for (final r in staleLegs(sections, start: ends.start, end: ends.end)) r.transferId: r.key};
    return [
      for (final s in sections)
        (s is TransferSection &&
                results[s.id] != null &&
                current[s.id] == results[s.id]!.$1.key &&
                !keepsSavedPath(s, results[s.id]!.$1, results[s.id]!.$2))
            ? applyLeg(s, results[s.id]!.$1, results[s.id]!.$2)
            : s,
    ];
  }, editorUid: me?.uid, editorName: me?.displayName);
  return after;
}
