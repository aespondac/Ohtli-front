import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import '../utils/web_helpers.dart';
import 'google_directions_quota.dart';
import 'route_directions.dart';
import 'route_paths.dart' show LatLng, engineRouteJson, routeProfileFor;
import 'trip_transfers.dart' show normalizeTransferMode;

/// Pide a Google Maps (servicio de indicaciones de Maps JS) las rutas entre dos puntos.
/// Usa la misma clave y el mismo `<script>` que el mapa de la ruta (OsrmMapWidget).

const String _mapsKey = String.fromEnvironment('mapsApiKey');
const String _fallbackKey = String.fromEnvironment('apiKey');

/// Por qué no hubo rutas.
enum DirectionsFailure {
  /// Google no encontró ninguna ruta con ese modo.
  noRoutes,

  /// La clave no permite el servicio, no cargó Maps o no hay conexión.
  unavailable,
}

class DirectionsException implements Exception {
  final DirectionsFailure reason;
  final String detail;
  const DirectionsException(this.reason, this.detail);
  @override
  String toString() => 'DirectionsException($reason): $detail';
}

class DirectionsResult {
  final List<RouteOption> routes;

  /// Se pidió un transporte (p. ej. solo Metro) y no hubo ruta; estas combinan otros.
  final bool widenedTransit;
  const DirectionsResult(this.routes, {this.widenedTransit = false});
}

bool _mapsReady() {
  final google = globalContext['google'];
  if (google == null || !google.isA<JSObject>()) return false;
  final maps = (google as JSObject)['maps'];
  return maps != null && maps.isA<JSObject>() && (maps as JSObject).has('DirectionsService');
}

/// Carga Maps JS si todavía no está (con el mismo id de script que el mapa de la ruta).
Future<bool> ensureGoogleMapsJs({Duration timeout = const Duration(seconds: 12)}) async {
  if (!kIsWeb) return false;
  if (_mapsReady()) return true;
  final key = _mapsKey.isNotEmpty ? _mapsKey : _fallbackKey;
  if (key.isEmpty) return false;
  ensureScript(
    id: 'google-maps-places-script',
    src: 'https://maps.googleapis.com/maps/api/js?key=$key&libraries=places&language=es&region=MX',
  );
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    if (_mapsReady()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  return _mapsReady();
}

Future<Map<String, dynamic>> _route(Map<String, Object?> request, DateTime? departure) async {
  final maps = (globalContext['google'] as JSObject)['maps'] as JSObject;
  final service = (maps['DirectionsService'] as JSFunction).callAsConstructor<JSObject>();
  final req = request.jsify() as JSObject;
  if (departure != null && request['travelMode'] == 'TRANSIT') {
    final options = (req['transitOptions'] as JSObject?) ?? JSObject();
    options['departureTime'] = (globalContext['Date'] as JSFunction).callAsConstructor<JSObject>(departure.millisecondsSinceEpoch.toJS);
    req['transitOptions'] = options;
  }
  final result = await service.callMethod<JSPromise<JSObject>>('route'.toJS, req).toDart;
  final text = (globalContext['JSON'] as JSObject).callMethod<JSString>('stringify'.toJS, result).toDart;
  return Map<String, dynamic>.from(jsonDecode(text) as Map);
}

/// Las rutas que convienen para ir de [origin] a [destination] con el modo del traslado
/// ([spec]), en español y con alternativas. Si se pidió un transporte concreto (p. ej. solo
/// Metro) y no hay ruta, se vuelve a pedir con cualquier transporte público.
Future<DirectionsResult> fetchRouteOptions({
  required String origin,
  required String destination,
  required DirectionsSpec spec,
  DateTime? departure,
}) async {
  if (!await ensureGoogleMapsJs()) {
    throw const DirectionsException(DirectionsFailure.unavailable, 'Google Maps no cargó');
  }
  Map<String, Object?> request(List<String> transitModes) => {
        'origin': origin,
        'destination': destination,
        'travelMode': spec.travelMode,
        'provideRouteAlternatives': true,
        'region': 'mx',
        if (spec.isTransit) 'transitOptions': {if (transitModes.isNotEmpty) 'modes': transitModes},
      };

  Future<List<RouteOption>?> attempt(List<String> transitModes) async {
    try {
      final routes = parseDirectionsResult(await _route(request(transitModes), departure));
      return routes.isEmpty ? null : routes;
    } catch (e) {
      final s = '$e';
      if (s.contains('ZERO_RESULTS') || s.contains('NOT_FOUND')) return null;
      throw DirectionsException(DirectionsFailure.unavailable, s);
    }
  }

  final first = await attempt(spec.transitModes);
  if (first != null) return DirectionsResult(first);
  if (spec.isTransit && spec.transitModes.isNotEmpty) {
    final wider = await attempt(const []);
    if (wider != null) return DirectionsResult(wider, widenedTransit: true);
  }
  throw const DirectionsException(DirectionsFailure.noRoutes, 'Sin rutas');
}

/// Las rutas de la hoja «Cómo llegar»: por defecto, una gratis del motor de Ohtli (OSM y GTFS
/// de la CDMX) y la mejor de Google Maps. Google solo se consulta si quedan consultas gratis
/// en el mes ([GoogleDirectionsQuota]); si no, o si falla, queda solo la del motor. Si el motor
/// no da ruta (p. ej. una parada sin ubicación), queda la de Google.
Future<DirectionsResult> fetchRouteChoices({
  required String origin,
  required String destination,
  required String modeId,
  LatLng? from,
  LatLng? to,
  DateTime? departure,
}) async {
  final spec = directionsSpecFor(modeId);
  final profile = routeProfileFor(normalizeTransferMode(modeId));

  Future<RouteOption?> engine() async {
    if (from == null || to == null || profile == null) return null;
    try {
      final json = await engineRouteJson(from, to, profile);
      return json == null ? null : parseEngineRoute(json);
    } catch (e) {
      debugPrint('[Cómo llegar] el motor no dio ruta: $e');
      return null;
    }
  }

  Future<RouteOption?> google() async {
    // Primero que cargue Maps: así no se aparta una consulta que no se va a hacer.
    if (!await ensureGoogleMapsJs()) return null;
    if (!await GoogleDirectionsQuota.tryReserve()) return null;
    try {
      final request = <String, Object?>{
        'origin': origin,
        'destination': destination,
        'travelMode': spec.travelMode,
        'provideRouteAlternatives': true,
        'region': 'mx',
        if (spec.isTransit) 'transitOptions': {if (spec.transitModes.isNotEmpty) 'modes': spec.transitModes},
      };
      final routes = parseDirectionsResult(await _route(request, departure));
      return routes.isEmpty ? null : routes.first;
    } catch (e) {
      debugPrint('[Cómo llegar] Google no dio ruta: $e');
      return null;
    }
  }

  final (free, paid) = await (engine(), google()).wait;
  final routes = [?free, ?paid];
  if (routes.isEmpty) throw const DirectionsException(DirectionsFailure.noRoutes, 'Sin rutas');
  return DirectionsResult(routes);
}
