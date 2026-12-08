import 'dart:math' as math;

import '../models/trip_model.dart';

/// Distancia (m) por debajo de la cual dos puntos se toman como el mismo lugar.
const double kSameEndpointMeters = 80;

double metersBetween(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// Inicio o fin del recorrido.
class RouteEndpoint {
  final String name;
  final double lat;
  final double lng;

  /// Parada que está en ese mismo punto (la primera para el inicio, la última para el fin):
  /// la línea de tiempo la marca en lugar de agregar otra fila. Null = el punto va aparte.
  final String? sectionId;

  /// true si el viaje no lo guarda (`startPoint`/`endPoint`) y se tomó de las paradas.
  final bool derived;

  const RouteEndpoint({required this.name, required this.lat, required this.lng, this.sectionId, this.derived = false});

  Map<String, dynamic> toPoint() => {'name': name, 'lat': lat, 'lng': lng};

  bool sameAs(RouteEndpoint? o) => o != null && metersBetween(lat, lng, o.lat, o.lng) < kSameEndpointMeters;
}

/// Inicio y fin de un viaje.
class RouteEndpoints {
  final RouteEndpoint? start;
  final RouteEndpoint? end;

  const RouteEndpoints(this.start, this.end);

  /// Ida y vuelta: empieza y termina en el mismo lugar.
  bool get roundTrip => start != null && start!.sameAs(end);

  bool get isEmpty => start == null && end == null;

  /// Etiqueta de una parada marcada como inicio, fin o ambos (null si no es ninguno).
  String? labelFor(String sectionId) {
    final s = start?.sectionId == sectionId, e = end?.sectionId == sectionId;
    if (s && e) return 'Inicio y fin';
    if (s) return 'Inicio';
    if (e) return 'Fin';
    return null;
  }
}

/// Inicio y fin del recorrido: los que guarda el viaje ([startPoint]/[endPoint]) o, si no
/// tiene, los que se deducen de las paradas: el punto de partida y el de llegada de un plan
/// hecho a mano (paradas con id `…_start` / `…_end`), el regreso al punto de partida de un
/// plan con IA (traslado final), o la primera y la última parada con ubicación.
/// [coordsOf] da la ubicación de una parada (por defecto, su lat/lng).
RouteEndpoints routeEndpointsOf({
  Map<String, dynamic>? startPoint,
  Map<String, dynamic>? endPoint,
  required List<TripSection> sections,
  (double, double)? Function(PlaceSection p)? coordsOf,
}) {
  (double, double)? at(PlaceSection p) =>
      coordsOf != null ? coordsOf(p) : (p.lat != null && p.lng != null ? (p.lat!, p.lng!) : null);
  final places = [
    for (final s in sections)
      if (s is PlaceSection && !s.unplanned && s.branchId == null && at(s) != null) s,
  ];
  final PlaceSection? first = places.isEmpty ? null : places.first;
  final PlaceSection? last = places.isEmpty ? null : places.last;

  String? near(PlaceSection? p, double lat, double lng) {
    if (p == null) return null;
    final c = at(p)!;
    return metersBetween(c.$1, c.$2, lat, lng) < kSameEndpointMeters ? p.id : null;
  }

  RouteEndpoint? fromPoint(Map<String, dynamic>? raw, PlaceSection? edge, String fallback) {
    final p = tripPointFrom(raw);
    if (p == null) return null;
    final lat = p['lat'] as double, lng = p['lng'] as double;
    final n = (p['name'] as String).trim();
    final id = near(edge, lat, lng);
    final name = n.isNotEmpty ? n : (id != null ? places.firstWhere((x) => x.id == id).title : fallback);
    return RouteEndpoint(name: name.isEmpty ? fallback : name, lat: lat, lng: lng, sectionId: id);
  }

  RouteEndpoint fromSection(PlaceSection p, String fallback) {
    final c = at(p)!;
    final t = p.title.trim();
    return RouteEndpoint(name: t.isEmpty ? fallback : t, lat: c.$1, lng: c.$2, sectionId: p.id, derived: true);
  }

  // Inicio
  RouteEndpoint? start = fromPoint(startPoint, first, 'Punto de partida');
  if (start == null) {
    final tagged = places.where((p) => p.id.endsWith('_start')).firstOrNull;
    final p = tagged ?? first;
    if (p != null) start = fromSection(p, 'Punto de partida');
  }

  // Fin
  RouteEndpoint? end = fromPoint(endPoint, last, 'Punto de llegada');
  if (end == null) {
    final tagged = places.where((p) => p.id.endsWith('_end')).lastOrNull;
    final lastBlock = sections.where((s) => s is! TextSection && s is! TextImageSection && s is! UnknownSection).lastOrNull;
    final bool returnsHome = lastBlock is TransferSection && lastBlock.notes.contains('Regreso al punto de partida');
    if (tagged != null) {
      end = fromSection(tagged, 'Punto de llegada');
    } else if (returnsHome && start != null) {
      // Plan con IA de ida y vuelta: termina con el traslado de regreso al inicio.
      end = RouteEndpoint(name: start.name, lat: start.lat, lng: start.lng, derived: true);
    } else if (last != null) {
      end = fromSection(last, 'Punto de llegada');
    }
  }
  return RouteEndpoints(start, end);
}

/// Formas de ruta cuyo final lo fija la persona (core/topology.py): «fin» (solo final) y «elipse»
/// (inicio y final). En «radio» y «libre» no hay final dicho, y «anillo» vuelve al inicio. Desde el
/// 8-nov el planificador manda el origen como `destination` cuando no hay final
/// (itinerary_blackboard_service.dart), así que ese campo no basta para saber si hay llegada.
const Set<String> kTopologiesWithOwnEnd = {'fin', 'elipse'};
const Set<String> kTopologiesWithoutOwnEnd = {'radio', 'libre', 'anillo'};

/// Inicio y fin de una alternativa del planificador, para su mapa y para guardarla como viaje.
/// [request] es la solicitud del trabajo (`itinerary_jobs.request`); [route], las paradas de la
/// alternativa, y [finalLeg], su traslado final (`final_leg`, con `to: 'origin'` si regresa).
/// - Inicio: el punto de partida pedido; en «fin» y «libre», la primera parada (el origen de la
///   solicitud solo centra la búsqueda).
/// - Fin: el inicio si es ida y vuelta; el destino pedido si la forma tiene final propio y no es el
///   mismo inicio; si no, la última parada. En formas desconocidas (trabajos viejos) se usa el
///   destino si no coincide con el inicio, como antes.
({Map<String, dynamic>? start, Map<String, dynamic>? end}) optionEndpointsOf({
  required Map<String, dynamic> request,
  required List<dynamic> route,
  Object? finalLeg,
  String fallbackOriginName = '',
}) {
  Map<String, dynamic>? point(Object? raw, String name) {
    if (raw is! Map) return null;
    final lat = raw['lat'] ?? raw['latitude'];
    final lng = raw['lng'] ?? raw['longitude'];
    if (lat is! num || lng is! num) return null;
    return {'name': name, 'lat': lat.toDouble(), 'lng': lng.toDouble()};
  }

  bool same(Map<String, dynamic>? a, Map<String, dynamic>? b) =>
      a != null && b != null && a['lat'] == b['lat'] && a['lng'] == b['lng'];

  final originName = (request['origin_name'] ?? fallbackOriginName).toString();
  final topology = (request['topology'] ?? '').toString();
  // «fin» y «libre» empiezan en la primera parada: el origen de la solicitud no es un punto de paso
  final openStart = topology == 'fin' || topology == 'libre';
  Map<String, dynamic>? firstStop;
  if (openStart && route.isNotEmpty && route.first is Map) {
    final m = route.first as Map;
    firstStop = point(m['location'] ?? m, (m['name'] ?? 'Primera parada').toString());
  }
  final start = openStart ? firstStop : point(request['origin'], originName.isEmpty ? 'Punto de partida' : originName);
  Map<String, dynamic>? lastStop;
  if (route.isNotEmpty && route.last is Map) {
    final m = route.last as Map;
    lastStop = point(m['location'] ?? m, 'Última parada · ${(m['name'] ?? '').toString()}');
  }
  final toOrigin = finalLeg is Map && finalLeg['to'] == 'origin';
  if (toOrigin || topology == 'anillo') return (start: start, end: start);
  final dest = kTopologiesWithoutOwnEnd.contains(topology)
      ? null
      : point(request['destination'], (request['destination_name'] ?? 'Punto final').toString());
  return (start: start, end: (dest != null && !same(dest, start)) ? dest : lastStop);
}

/// Enlace a Google Maps de una alternativa completa: del inicio ([start]) al fin ([end]) pasando por
/// sus paradas ([route]). El inicio y el fin (ver [optionEndpointsOf]) solo se agregan si son un
/// punto aparte de la primera y la última parada. Hasta el 8-dic-2026 el enlace iba de la primera a
/// la última parada: en una ruta abierta no llegaba al punto final y con una sola parada no daba ruta.
/// Vacío si no hay paradas.
String optionGoogleMapsUrl({
  required List<dynamic> route,
  Map<String, dynamic>? start,
  Map<String, dynamic>? end,
  required String travelMode,
}) {
  (double, double)? at(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'] ?? raw['latitude'], lng = raw['lng'] ?? raw['longitude'];
    return lat is num && lng is num ? (lat.toDouble(), lng.toDouble()) : null;
  }

  final stops = <(String, (double, double)?)>[];
  for (int i = 0; i < route.length; i++) {
    final s = route[i];
    if (s is! Map) continue;
    stops.add(((s['name'] ?? 'Parada ${i + 1}').toString(), at(s) ?? at(s['location']) ?? at(s['coords']) ?? at(s['coordinates'])));
  }
  if (stops.isEmpty) return '';
  String q((String, (double, double)?) p) =>
      p.$2 != null ? '${p.$2!.$1},${p.$2!.$2}' : Uri.encodeComponent('${p.$1}, CDMX');
  bool apart((double, double)? e, (double, double)? stop) =>
      e != null && (stop == null || metersBetween(e.$1, e.$2, stop.$1, stop.$2) >= kSameEndpointMeters);

  final s = at(start), e = at(end);
  final points = [
    if (apart(s, stops.first.$2)) ('Inicio', s),
    ...stops,
    if (apart(e, stops.last.$2)) ('Fin', e),
  ];
  // Una sola parada sin inicio ni fin aparte: Google parte de donde esté la persona.
  if (points.length == 1) {
    return 'https://www.google.com/maps/dir/?api=1&destination=${q(points.first)}&travelmode=$travelMode';
  }
  final waypoints = points.length > 2 ? points.sublist(1, points.length - 1).map(q).join('|') : '';
  return 'https://www.google.com/maps/dir/?api=1&origin=${q(points.first)}'
      '&destination=${q(points.last)}${waypoints.isNotEmpty ? '&waypoints=$waypoints' : ''}'
      '&travelmode=$travelMode';
}

/// Un traslado de una alternativa del planificador, para mostrarlo con su «Cómo llegar».
/// [kind]: 'salida' (del inicio a la primera parada), 'entre' (de una parada a la siguiente),
/// 'final' o 'regreso' (de la última parada al fin). [mode] es el medio tal como lo da el motor y
/// [leaveAt], la hora de salida ("HH:mm") si se sabe.
typedef OptionLeg = ({
  String kind,
  String fromName,
  ({double lat, double lng})? from,
  String toName,
  ({double lat, double lng})? to,
  String mode,
  int mins,
  double km,
  String? leaveAt,
});

/// Los traslados de una alternativa ([route]), en orden: la salida si el inicio ([start]) es un
/// punto aparte de la primera parada, los tramos entre paradas y el último ([finalLeg]) al fin
/// ([end]) o de regreso, si se mueve más de 50 m. [start] y [end] son los de [optionEndpointsOf].
List<OptionLeg> optionLegs({
  required List<dynamic> route,
  Map<String, dynamic>? start,
  Map<String, dynamic>? end,
  Object? finalLeg,
  String? optionMode,
}) {
  ({double lat, double lng})? at(Object? raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'] ?? raw['latitude'], lng = raw['lng'] ?? raw['longitude'];
    return lat is num && lng is num ? (lat: lat.toDouble(), lng: lng.toDouble()) : null;
  }

  ({double lat, double lng})? stopAt(Map s) => at(s) ?? at(s['location']) ?? at(s['coords']) ?? at(s['coordinates']);
  String two(int n) => n.toString().padLeft(2, '0');
  int? clock(Object? v) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch((v ?? '').toString().trim());
    return m == null ? null : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  final stops = route.whereType<Map>().toList();
  if (stops.isEmpty) return const [];
  String nameOf(int i) => (stops[i]['name'] ?? 'Parada ${i + 1}').toString();
  String? leaveOf(Map s) => (s['departure_time'] ?? s['arrival_time'])?.toString();
  final out = <OptionLeg>[];

  final first = stops.first;
  final startAt = at(start), firstAt = stopAt(first);
  final dKm = (first['travel_distance_from_prev_km'] as num?)?.toDouble() ?? 0.0;
  final dMins = (first['travel_time_from_prev_mins'] as num?)?.toInt() ?? 0;
  if (dKm > 0.05 &&
      startAt != null &&
      (firstAt == null || metersBetween(startAt.lat, startAt.lng, firstAt.lat, firstAt.lng) >= kSameEndpointMeters)) {
    final arrival = clock(first['arrival_time']);
    final leave = arrival == null || arrival < dMins ? null : arrival - dMins;
    out.add((
      kind: 'salida',
      fromName: (start?['name'] ?? 'Punto de partida').toString(),
      from: startAt,
      toName: nameOf(0),
      to: firstAt,
      mode: (first['transport_mode'] ?? optionMode ?? 'walking').toString(),
      mins: dMins,
      km: dKm,
      leaveAt: leave == null ? null : '${two(leave ~/ 60)}:${two(leave % 60)}',
    ));
  }

  for (int i = 0; i + 1 < stops.length; i++) {
    final next = stops[i + 1];
    out.add((
      kind: 'entre',
      fromName: nameOf(i),
      from: stopAt(stops[i]),
      toName: nameOf(i + 1),
      to: stopAt(next),
      mode: (next['transport_mode'] ?? 'walking').toString(),
      mins: (next['travel_time_from_prev_mins'] as num?)?.toInt() ?? 10,
      km: (next['travel_distance_from_prev_km'] as num?)?.toDouble() ?? 0.8,
      leaveAt: leaveOf(stops[i]),
    ));
  }

  final endAt = at(end);
  if (finalLeg is Map && endAt != null) {
    final km = (finalLeg['km'] as num?)?.toDouble() ?? 0.0;
    final toOrigin = finalLeg['to'] == 'origin';
    if (km > 0.05) {
      out.add((
        kind: toOrigin ? 'regreso' : 'final',
        fromName: nameOf(stops.length - 1),
        from: stopAt(stops.last),
        toName: (end?['name'] ?? (toOrigin ? 'Punto de partida' : 'Punto final')).toString(),
        to: endAt,
        mode: (finalLeg['transport_mode'] ?? 'walking').toString(),
        mins: (finalLeg['mins'] as num?)?.toInt() ?? 0,
        km: km,
        leaveAt: leaveOf(stops.last),
      ));
    }
  }
  return out;
}
