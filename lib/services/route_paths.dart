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
    if (key != t.pathKey) out.add(LegRequest(t.id, from, to, profile, key));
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
  const LegRoute(this.points, {this.km, this.mins, this.estimated = false});

  factory LegRoute.straight(LatLng a, LatLng b) => LegRoute([
        [a.lat, a.lng],
        [b.lat, b.lng],
      ], estimated: true);
}

/// Pone el trazo en el traslado. Si los minutos y km los había calculado Ohtli, se cambian por
/// los de la ruta; si los escribió la persona, se respetan.
TransferSection applyLeg(TransferSection t, LegRequest req, LegRoute route) {
  final useRoute = t.isEstimated && !route.estimated;
  return t.copyWith(
    path: encodePath(route.points),
    pathKey: req.key,
    pathEstimated: route.estimated,
    durationMins: useRoute ? route.mins : null,
    distanceKm: useRoute ? route.km : null,
  );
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

/// Un tramo del recorrido para dibujarlo con el color de su medio.
class RouteLegDraw {
  final List<List<double>> points;
  final String mode;
  /// Línea recta: no hay trazo guardado (o el guardado es de respaldo).
  final bool estimated;
  const RouteLegDraw(this.points, this.mode, {this.estimated = false});
}

/// Lo mismo que [fullRoute], pero tramo por tramo y con su medio, para pintar cada uno de su
/// color y marcar los transbordos. Donde dos paradas no tienen traslado entre ellas va una recta
/// estimada ('other'). Null en los mismos casos que [fullRoute].
List<RouteLegDraw>? fullRouteLegs(List<TripSection> sections) {
  if (fullRoute(sections) == null) return null;
  final out = <RouteLegDraw>[];
  PlaceSection? last;
  bool legDrawn = false;
  for (final s in sections) {
    if (s is TransferSection) {
      if (s.path != null) {
        final pts = decodePath(s.path!);
        if (pts.length >= 2) out.add(RouteLegDraw(pts, s.mode, estimated: s.pathEstimated));
        legDrawn = true;
      }
    } else if (s is PlaceSection) {
      final c = _coords(s);
      if (c == null) continue;
      if (last != null && !legDrawn) {
        out.add(RouteLegDraw([[last.lat!, last.lng!], [c.lat, c.lng]], 'other', estimated: true));
      }
      last = s;
      legDrawn = false;
    }
  }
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
      (s is TransferSection && results[s.id] != null) ? applyLeg(s, results[s.id]!.$1, results[s.id]!.$2) : s,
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
        (s is TransferSection && results[s.id] != null && current[s.id] == results[s.id]!.$1.key)
            ? applyLeg(s, results[s.id]!.$1, results[s.id]!.$2)
            : s,
    ];
  }, editorUid: me?.uid, editorName: me?.displayName);
  return after;
}
