// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'package:web/web.dart' as web;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:ui_web' as ui_web;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/route_paths.dart';
import '../services/trip_transfers.dart';
import '../theme/colors.dart';
import 'route_style.dart';

/// Visor cartográfico de rutas de Ohtli.
///
/// Combina la cartografía oficial de Google Maps (usando `mapsApiKey`) con el trazado
/// peatonal calle por calle y tiempos calculados en backend mediante OSRM / OpenStreetMap.
/// Si no hay `mapsApiKey` disponible en el entorno actual, utiliza automáticamente el
/// respaldo dibujado por Ohtli sobre el lienzo gris de Esri (ver route_style.dart).
class OsrmMapWidget extends StatefulWidget {
  final List<dynamic>? stops;
  final Map<String, dynamic>? origin;
  final Map<String, dynamic>? destination;
  /// Inicio y fin del recorrido ({name, lat, lng}), dibujados aparte de las paradas. Si están
  /// en el mismo lugar (ida y vuelta) se dibuja un solo marcador "Inicio y fin".
  final Map<String, dynamic>? startPoint;
  final Map<String, dynamic>? endPoint;
  final List<dynamic>? routeCoordinates; // Array of [lng, lat]
  final List<dynamic>? routeGeometry; // Lista de [lat, lng] o [[lat, lng], ...]
  /// Tramos con su medio: cada uno se pinta de su color, los transbordos (cambio de medio) se
  /// marcan y abajo va la leyenda. Si es null se dibuja [routeGeometry] de un solo color.
  final List<RouteLegDraw>? routeLegs;
  final double height;
  final bool isDark;
  final String? title;
  final VoidCallback? onResetView;
  final void Function(Map<String, dynamic> stop)? onStopSelected;
  /// Oculta la etiqueta de ruta y los botones de mapas externos (p. ej. en el modal de un lugar,
  /// que ya ofrece "Cómo llegar"). Por defecto se muestran.
  final bool compact;
  /// Medio de traslado de la ruta (ícono, etiqueta y modo de Google Maps). Por defecto, a pie.
  final IconData modeIcon;
  final String modeLabel;
  final String googleTravelMode;

  const OsrmMapWidget({
    super.key,
    this.stops,
    this.origin,
    this.destination,
    this.startPoint,
    this.endPoint,
    this.routeCoordinates,
    this.routeGeometry,
    this.routeLegs,
    this.height = 320,
    this.isDark = false,
    this.title,
    this.onResetView,
    this.onStopSelected,
    this.compact = false,
    this.modeIcon = Icons.directions_walk_rounded,
    this.modeLabel = 'Caminando',
    this.googleTravelMode = 'walking',
  });

  @override
  State<OsrmMapWidget> createState() => _OsrmMapWidgetState();
}

class _OsrmMapWidgetState extends State<OsrmMapWidget> {
  static int _nextInstanceId = 0;

  late final int _instanceId;
  late final String _viewType;
  late final String _containerId;
  late final String _clickCallbackName;

  // API Key de Google Maps inyectada en compilación (--dart-define=mapsApiKey=...)
  static const String _mapsApiKeyEnv = String.fromEnvironment('mapsApiKey');
  static const String _fallbackApiKeyEnv = String.fromEnvironment('apiKey');

  String get _activeMapsKey => _mapsApiKeyEnv.isNotEmpty ? _mapsApiKeyEnv : _fallbackApiKeyEnv;
  bool get _useGoogleMaps => kIsWeb && _activeMapsKey.isNotEmpty;

  // Centro y zoom del viewport (usado como estado inicial y en modo fallback)
  double _centerLat = 19.4326;
  double _centerLng = -99.1332;
  double _zoom = 14.0;

  double _initialCenterLat = 19.4326;
  double _initialCenterLng = -99.1332;
  double _initialZoom = 14.0;

  Offset _panOffset = Offset.zero;
  int? _hoveredStopIndex;

  // Puntos procesados
  List<Map<String, dynamic>> _parsedStops = [];
  List<List<double>> _parsedPath = [];
  // Inicio / fin: {kind: start|end|both, name, lat, lng}
  List<Map<String, dynamic>> _endpoints = [];

  static (double, double)? _latLngOf(Map<String, dynamic>? p) {
    if (p == null) return null;
    final loc = p['location'] ?? p['coords'];
    final src = loc is Map ? loc : p;
    final lat = (src['lat'] ?? src['latitude']) as num?;
    final lng = (src['lng'] ?? src['longitude']) as num?;
    if (lat == null || lng == null) return null;
    return (lat.toDouble(), lng.toDouble());
  }

  @override
  void initState() {
    super.initState();
    _instanceId = _nextInstanceId++;
    _viewType = 'ohtli-route-gmap-$_instanceId';
    _containerId = 'ohtli-route-gmap-container-$_instanceId';
    _clickCallbackName = 'ohtliRouteMapClick_$_instanceId';

    _processCoordinatesAndFitBounds();

    if (_useGoogleMaps) {
      _registerGoogleMapPlatformView();
      _ensureGoogleMapsScriptAndHelpers();
      _registerMarkerClickCallback();
      WidgetsBinding.instance.addPostFrameCallback((_) => _renderGoogleMap());
    }
  }

  @override
  void didUpdateWidget(covariant OsrmMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dataChanged = oldWidget.stops != widget.stops ||
        oldWidget.startPoint != widget.startPoint ||
        oldWidget.endPoint != widget.endPoint ||
        oldWidget.origin != widget.origin ||
        oldWidget.destination != widget.destination ||
        oldWidget.routeCoordinates != widget.routeCoordinates ||
        oldWidget.routeGeometry != widget.routeGeometry ||
        oldWidget.routeLegs != widget.routeLegs;
    final themeChanged = oldWidget.isDark != widget.isDark;

    if (dataChanged) {
      _processCoordinatesAndFitBounds();
    }
    if (_useGoogleMaps && (dataChanged || themeChanged)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _renderGoogleMap());
    }
  }

  @override
  void dispose() {
    if (kIsWeb) {
      try {
        globalContext.delete((_clickCallbackName).toJS);
        if (globalContext.has('destroyOhtliRouteMap')) {
          globalContext.callMethodVarArgs('destroyOhtliRouteMap'.toJS, <JSAny?>[(_containerId).jsify()]);
        }
      } catch (_) {}
    }
    super.dispose();
  }

  void _registerGoogleMapPlatformView() {
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final element = web.HTMLDivElement()
        ..id = _containerId
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.margin = '0'
        ..style.padding = '0';
      return element;
    });
  }

  void _registerMarkerClickCallback() {
    globalContext[_clickCallbackName] = (((JSAny? idxArg) {
      if (!mounted) return;
      final raw = idxArg.dartify();
      final idx = (raw is num) ? raw.toInt() : int.tryParse('$raw');
      if (idx != null && idx >= 0 && idx < _parsedStops.length) {
        widget.onStopSelected?.call(_parsedStops[idx]);
      }
    })).toJS;
  }

  void _ensureGoogleMapsScriptAndHelpers() {
    final key = _activeMapsKey;
    if (key.isEmpty) return;

    if (web.document.getElementById('google-maps-places-script') == null) {
      final script = web.HTMLScriptElement()
        ..id = 'google-maps-places-script'
        ..src = 'https://maps.googleapis.com/maps/api/js?key=$key&libraries=places&language=es&region=MX'
        ..async = true;
      web.document.head?.append(script);
    }

    if (web.document.getElementById('ohtli-route-gmap-helpers') == null ||
        !globalContext.has('renderOhtliRouteMap')) {
      web.document.getElementById('ohtli-route-gmap-helpers')?.remove();
      final helperScript = web.HTMLScriptElement()
        ..id = 'ohtli-route-gmap-helpers'
        ..text = '''
        window.ohtliRouteMaps = window.ohtliRouteMaps || {};

        window.destroyOhtliRouteMap = function(containerId) {
          const state = window.ohtliRouteMaps[containerId];
          if (state) {
            state.markers.forEach(m => m.setMap(null));
            state.polylines.forEach(p => p.setMap(null));
            delete window.ohtliRouteMaps[containerId];
          }
        };

        window.renderOhtliRouteMap = function(containerId, configJson, clickCallbackName) {
          const cfg = JSON.parse(configJson);
          const tryMount = function(attemptsLeft) {
            const el = document.getElementById(containerId);
            if (!el || el.offsetWidth === 0 || el.offsetHeight === 0 || !window.google || !window.google.maps) {
              if (attemptsLeft > 0) {
                setTimeout(function() { tryMount(attemptsLeft - 1); }, 120);
              }
              return;
            }

            // Mapa limpio: sin íconos de comercios, hospitales, escuelas ni estaciones; calles en
            // blanco sobre un fondo cálido (claro) o grafito (oscuro) y nombres discretos.
            const darkStyles = [
              { elementType: "geometry", stylers: [{ color: "#1b1c21" }] },
              { elementType: "labels.icon", stylers: [{ visibility: "off" }] },
              { elementType: "labels.text.fill", stylers: [{ color: "#7c818c" }] },
              { elementType: "labels.text.stroke", stylers: [{ color: "#1b1c21" }] },
              { featureType: "administrative", elementType: "geometry", stylers: [{ visibility: "off" }] },
              { featureType: "administrative.neighborhood", elementType: "labels.text.fill", stylers: [{ color: "#62666f" }] },
              { featureType: "poi", stylers: [{ visibility: "off" }] },
              { featureType: "poi.park", elementType: "geometry", stylers: [{ visibility: "on" }, { color: "#1f2a26" }] },
              { featureType: "road", elementType: "geometry", stylers: [{ color: "#2b2d35" }] },
              { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#6b707a" }] },
              { featureType: "road.arterial", elementType: "geometry", stylers: [{ color: "#33363f" }] },
              { featureType: "road.highway", elementType: "geometry", stylers: [{ color: "#3b3f4a" }] },
              { featureType: "road.local", elementType: "labels", stylers: [{ visibility: "off" }] },
              { featureType: "transit", stylers: [{ visibility: "off" }] },
              { featureType: "water", elementType: "geometry", stylers: [{ color: "#16282c" }] },
              { featureType: "water", elementType: "labels", stylers: [{ visibility: "off" }] }
            ];

            const lightStyles = [
              { elementType: "geometry", stylers: [{ color: "#F2EFE9" }] },
              { elementType: "labels.icon", stylers: [{ visibility: "off" }] },
              { elementType: "labels.text.fill", stylers: [{ color: "#8A8780" }] },
              { elementType: "labels.text.stroke", stylers: [{ color: "#F7F5F0" }, { weight: 3 }] },
              { featureType: "administrative", elementType: "geometry", stylers: [{ visibility: "off" }] },
              { featureType: "administrative.neighborhood", elementType: "labels.text.fill", stylers: [{ color: "#A6A299" }] },
              { featureType: "poi", stylers: [{ visibility: "off" }] },
              { featureType: "poi.park", elementType: "geometry", stylers: [{ visibility: "on" }, { color: "#E2EBDF" }] },
              { featureType: "road", elementType: "geometry", stylers: [{ color: "#FFFFFF" }] },
              { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#9A968E" }] },
              { featureType: "road.highway", elementType: "geometry", stylers: [{ color: "#E9E4DA" }] },
              { featureType: "road.local", elementType: "labels", stylers: [{ visibility: "off" }] },
              { featureType: "transit", stylers: [{ visibility: "off" }] },
              { featureType: "water", elementType: "geometry", stylers: [{ color: "#C9DEDD" }] },
              { featureType: "water", elementType: "labels", stylers: [{ visibility: "off" }] }
            ];

            const styles = cfg.isDark ? darkStyles : lightStyles;
            const bgColor = cfg.isDark ? "#1b1c21" : "#F2EFE9";

            let state = window.ohtliRouteMaps[containerId];
            if (!state || state.el !== el) {
              const map = new google.maps.Map(el, {
                center: { lat: cfg.centerLat, lng: cfg.centerLng },
                zoom: cfg.zoom || 14,
                styles: styles,
                disableDefaultUI: true,
                zoomControl: true,
                fullscreenControl: true,
                gestureHandling: "cooperative",
                clickableIcons: false,
                backgroundColor: bgColor
              });
              state = { map: map, el: el, markers: [], polylines: [] };
              window.ohtliRouteMaps[containerId] = state;
            } else {
              state.map.setOptions({ styles: styles, backgroundColor: bgColor });
              state.markers.forEach(m => m.setMap(null));
              state.polylines.forEach(p => p.setMap(null));
              state.markers = [];
              state.polylines = [];
            }

            const map = state.map;
            const bounds = new google.maps.LatLngBounds();
            let hasBounds = false;

            if (cfg.legs && cfg.legs.length > 0) {
              // A pie, puntos; en un vehículo, línea continua del color de su medio; sin trazo por
              // calles, guiones. Donde se sube o se baja de un vehículo a media ruta, un círculo.
              const halo = cfg.isDark ? "#0E0F12" : "#FFFFFF";
              cfg.legs.forEach((leg) => {
                const pts = leg.points.map(pt => {
                  const ll = { lat: pt[0], lng: pt[1] };
                  bounds.extend(ll);
                  hasBounds = true;
                  return ll;
                });
                if (pts.length < 2) return;
                let line;
                if (leg.stroke === "dotted") {
                  line = new google.maps.Polyline({
                    path: pts, strokeOpacity: 0, zIndex: 3,
                    icons: [{ icon: { path: google.maps.SymbolPath.CIRCLE, scale: 2.6, fillColor: leg.color, fillOpacity: 1, strokeColor: halo, strokeOpacity: 1, strokeWeight: 1.3 }, offset: "0", repeat: "10px" }]
                  });
                } else if (leg.stroke === "dashed") {
                  line = new google.maps.Polyline({
                    path: pts, strokeOpacity: 0, zIndex: 2,
                    icons: [{ icon: { path: "M 0,-1 0,1", strokeOpacity: 0.85, strokeColor: leg.color, strokeWeight: 3, scale: 3 }, offset: "0", repeat: "13px" }]
                  });
                } else {
                  const casing = new google.maps.Polyline({
                    path: pts, strokeColor: halo, strokeOpacity: cfg.isDark ? 0.8 : 0.95, strokeWeight: 9, zIndex: 1
                  });
                  casing.setMap(map);
                  state.polylines.push(casing);
                  line = new google.maps.Polyline({ path: pts, strokeColor: leg.color, strokeOpacity: 1, strokeWeight: 5.5, zIndex: 2 });
                }
                line.setMap(map);
                state.polylines.push(line);
                if (leg.change) {
                  const marker = new google.maps.Marker({
                    position: pts[0], map: map, zIndex: 4, clickable: false,
                    title: leg.mode === "walking" ? "Bajas aquí" : "Subes aquí: " + leg.label,
                    icon: { path: google.maps.SymbolPath.CIRCLE, scale: 4.2, fillColor: "#FFFFFF", fillOpacity: 1, strokeColor: "#1F2A2A", strokeWeight: 2 }
                  });
                  state.markers.push(marker);
                }
              });
            } else if (cfg.path && cfg.path.length >= 2) {
              const latLngPath = cfg.path.map(pt => {
                const ll = { lat: pt[0], lng: pt[1] };
                bounds.extend(ll);
                hasBounds = true;
                return ll;
              });

              if (cfg.routeStroke !== "dotted") {
                const casing = new google.maps.Polyline({
                  path: latLngPath,
                  strokeColor: cfg.isDark ? "#0E0F12" : "#FFFFFF",
                  strokeOpacity: cfg.isDark ? 0.8 : 0.95,
                  strokeWeight: 9,
                  zIndex: 1
                });
                casing.setMap(map);
                state.polylines.push(casing);
              }

              const routeLine = cfg.routeStroke === "dotted"
                ? new google.maps.Polyline({
                    path: latLngPath, strokeOpacity: 0, zIndex: 3,
                    icons: [{ icon: { path: google.maps.SymbolPath.CIRCLE, scale: 2.6, fillColor: cfg.routeColor, fillOpacity: 1, strokeColor: cfg.isDark ? "#0E0F12" : "#FFFFFF", strokeOpacity: 1, strokeWeight: 1.3 }, offset: "0", repeat: "10px" }]
                  })
                : new google.maps.Polyline({ path: latLngPath, strokeColor: cfg.routeColor, strokeOpacity: 1, strokeWeight: 5.5, zIndex: 2 });
              routeLine.setMap(map);
              state.polylines.push(routeLine);
            }

            if (cfg.stops && cfg.stops.length > 0) {
              cfg.stops.forEach((s, idx) => {
                const pos = { lat: s.lat, lng: s.lng };
                bounds.extend(pos);
                hasBounds = true;

                const fillColor = "#2C666E";

                const marker = new google.maps.Marker({
                  position: pos,
                  map: map,
                  title: s.index + ". " + s.name + (s.time ? " (" + s.time + ")" : ""),
                  zIndex: 10 + idx,
                  label: {
                    text: String(s.index),
                    color: "#FFFFFF",
                    fontWeight: "800",
                    fontSize: "11px"
                  },
                  icon: {
                    path: google.maps.SymbolPath.CIRCLE,
                    scale: 11,
                    fillColor: fillColor,
                    fillOpacity: 1,
                    strokeColor: "#FFFFFF",
                    strokeWeight: 2.5
                  }
                });

                marker.addListener("click", function() {
                  if (clickCallbackName && typeof window[clickCallbackName] === "function") {
                    window[clickCallbackName](idx);
                  }
                });

                state.markers.push(marker);
              });
            }

            // Inicio y fin del recorrido con el pin de Ohtli (assets/pin.svg): verde azulado el
            // inicio, morado el fin y uno solo si es el mismo lugar. La letra va en el hueco del pin.
            if (cfg.endpoints && cfg.endpoints.length > 0) {
              const pinPath = "M32.64,24.01L32.64,24.02C32.705,28.54 32.801,32.354 32.828,35.433C32.951,49.412 31.663,48.222 19.69,28.98C16.846,22.571 21.191,19.329 23.747,18.7C28.433,17.548 32.603,20.375 32.64,24.01ZM25.85,23.32C22.2,23.13 22.17,29.15 25.85,28.93C29.49,29.11 29.52,23.11 25.85,23.32Z";
              const pinUrl = (fill) => "data:image/svg+xml;charset=UTF-8," + encodeURIComponent(
                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 61 114"><g transform="matrix(1,0,0,1,-1146.94832,-1388.552012)"><g transform="matrix(4.311286,0,0,4.311286,1066.071409,1309.053892)">' +
                '<path d="' + pinPath + '" fill="' + fill + '" stroke="#FFFFFF" stroke-width="0.6"/></g></g></svg>');
              cfg.endpoints.forEach((e) => {
                const pos = { lat: e.lat, lng: e.lng };
                bounds.extend(pos);
                hasBounds = true;
                const fill = e.kind === "end" ? "#6C3953" : "#2C666E";
                const letter = e.kind === "both" ? "" : (e.kind === "start" ? "I" : "F");
                const title = (e.kind === "both" ? "Inicio y fin" : (e.kind === "start" ? "Inicio" : "Fin")) + ": " + e.name;
                // El punto exacto: ahí empieza o acaba el trazo.
                const dot = new google.maps.Marker({
                  position: pos, map: map, zIndex: 6, clickable: false,
                  icon: { path: google.maps.SymbolPath.CIRCLE, scale: 4.5, fillColor: fill, fillOpacity: 1, strokeColor: "#FFFFFF", strokeWeight: 2 }
                });
                state.markers.push(dot);
                const marker = new google.maps.Marker({
                  position: pos,
                  map: map,
                  title: title,
                  zIndex: 7,
                  label: letter ? { text: letter, color: fill, fontWeight: "900", fontSize: "9px" } : null,
                  // La punta del pin (va inclinado) está en (25, 52) de sus 28 × 52.
                  icon: {
                    url: pinUrl(fill),
                    scaledSize: new google.maps.Size(28, 52),
                    anchor: new google.maps.Point(25, 52),
                    labelOrigin: new google.maps.Point(14, 15)
                  }
                });
                state.markers.push(marker);
              });
            }

            const onlyOnePoint = (!cfg.stops || cfg.stops.length === 0) && cfg.endpoints && cfg.endpoints.length === 1;
            if (onlyOnePoint) {
              map.setCenter({ lat: cfg.endpoints[0].lat, lng: cfg.endpoints[0].lng });
              map.setZoom(15);
            } else if (hasBounds) {
              if (cfg.stops && cfg.stops.length === 1 && (!cfg.path || cfg.path.length < 2)) {
                map.setCenter({ lat: cfg.stops[0].lat, lng: cfg.stops[0].lng });
                map.setZoom(15);
              } else {
                map.fitBounds(bounds, { top: 64, right: 36, bottom: 28, left: 36 });
              }
            }
          };
          tryMount(50);
        };
        ''';
      web.document.head?.append(helperScript);
    }
  }

  /// Los pedazos para el mapa de Google: puntos, color, trazo (puntos a pie, línea o guiones),
  /// si ahí se sube o se baja de un vehículo y el nombre del medio.
  List<Map<String, dynamic>>? _legsConfig() {
    final legs = widget.routeLegs;
    if (legs == null || legs.isEmpty) return null;
    return [
      for (final l in legs)
        {
          'points': l.points,
          'color': colorHex(routeColorOf(l.mode, isDark: widget.isDark)),
          'stroke': routeStrokeOf(l).name,
          'change': l.change,
          'mode': l.mode,
          'label': transferModeOf(l.mode).label,
        }
    ];
  }

  /// Medio del trazo cuando llega de un solo color (sin [OsrmMapWidget.routeLegs]).
  String get _singleMode => switch (widget.googleTravelMode) {
        'walking' => 'walking',
        'bicycling' => 'bike',
        'driving' => 'car',
        _ => 'metro',
      };

  /// Medios distintos del recorrido, en orden de aparición (para la leyenda).
  List<String> get _legendModes => routeLegendModes(widget.routeLegs ?? const <RouteLegDraw>[]);

  bool get _hasChanges => (widget.routeLegs ?? const <RouteLegDraw>[]).any((l) => l.change);

  /// Leyenda: cómo se ve cada medio en el mapa y, si hay, dónde se sube o se baja.
  Widget _buildLegend({required bool inline}) {
    final fg = widget.isDark ? Colors.white70 : OhtliColors.onyx;
    final legs = widget.routeLegs ?? const <RouteLegDraw>[];
    Widget item(Widget swatch, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          swatch,
          const SizedBox(width: 6),
          Text(text, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
        ]);
    final items = [
      for (final m in _legendModes)
        item(
          RouteSwatch(mode: m, isDark: widget.isDark, estimated: m == 'other' || legs.where((l) => l.mode == m).every((l) => l.estimated)),
          m == 'other' ? 'Sin trazo' : transferModeOf(m).label,
        ),
      if (_hasChanges)
        item(
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF1F2A2A), width: 2),
            ),
          ),
          'Subes o bajas',
        ),
    ];
    final wrap = Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: items);
    if (inline) return wrap;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: widget.isDark ? const Color(0xFF1A1B20) : Colors.white,
        border: Border(top: BorderSide(color: widget.isDark ? Colors.white12 : OhtliColors.cardBorder)),
      ),
      child: wrap,
    );
  }

  void _renderGoogleMap() {
    if (!mounted || !_useGoogleMaps) return;
    if (!globalContext.has('renderOhtliRouteMap')) return;

    final config = <String, dynamic>{
      'centerLat': _centerLat,
      'centerLng': _centerLng,
      'zoom': _zoom,
      'isDark': widget.isDark,
      'stops': _parsedStops
          .map((s) => {
                'index': s['index'],
                'name': s['name'],
                'lat': s['lat'],
                'lng': s['lng'],
                'time': s['time'],
              })
          .toList(),
      'path': _parsedPath,
      'legs': _legsConfig(),
      'routeColor': colorHex(routeColorOf(_singleMode, isDark: widget.isDark)),
      'routeStroke': _singleMode == 'walking' ? 'dotted' : 'solid',
      'endpoints': _endpoints,
    };

    try {
      globalContext.callMethodVarArgs('renderOhtliRouteMap'.toJS, <JSAny?>[(_containerId).jsify(), (json.encode(config)).jsify(), (_clickCallbackName).jsify()]);
    } catch (_) {}
  }

  void _processCoordinatesAndFitBounds() {
    _parsedStops = [];
    _parsedPath = [];
    _endpoints = [];
    final a = _latLngOf(widget.startPoint);
    final b = _latLngOf(widget.endPoint);
    String nameOf(Map<String, dynamic>? p, String fallback) {
      final n = (p?['name'] ?? '').toString().trim();
      return n.isEmpty ? fallback : n;
    }
    if (a != null && b != null && _metersBetween(a, b) < 80) {
      _endpoints.add({'kind': 'both', 'name': nameOf(widget.startPoint, 'Inicio y fin'), 'lat': a.$1, 'lng': a.$2});
    } else {
      if (a != null) _endpoints.add({'kind': 'start', 'name': nameOf(widget.startPoint, 'Inicio'), 'lat': a.$1, 'lng': a.$2});
      if (b != null) _endpoints.add({'kind': 'end', 'name': nameOf(widget.endPoint, 'Fin'), 'lat': b.$1, 'lng': b.$2});
    }

    // Determinar la lista efectiva de paradas
    final effectiveStops = <dynamic>[];
    if (widget.stops != null && widget.stops!.isNotEmpty) {
      effectiveStops.addAll(widget.stops!);
    } else {
      if (widget.origin != null) {
        effectiveStops.add({
          'name': 'Origen',
          'lat': widget.origin!['lat'] ?? widget.origin!['latitude'],
          'lng': widget.origin!['lng'] ?? widget.origin!['longitude'],
        });
      }
      if (widget.destination != null) {
        effectiveStops.add({
          'name': 'Destino',
          'lat': widget.destination!['lat'] ?? widget.destination!['latitude'],
          'lng': widget.destination!['lng'] ?? widget.destination!['longitude'],
        });
      }
    }

    // 1. Extraer paradas válidas conservando todos los metadatos para el modal de lugar
    for (int i = 0; i < effectiveStops.length; i++) {
      final s = effectiveStops[i];
      if (s is! Map) continue;
      final m = Map<String, dynamic>.from(s);

      double? lat;
      double? lng;

      final loc = m['location'] ?? m['coords'] ?? m['coordinates'];
      if (loc is Map) {
        lat = (loc['lat'] as num?)?.toDouble() ?? (loc['latitude'] as num?)?.toDouble();
        lng = (loc['lng'] as num?)?.toDouble() ?? (loc['longitude'] as num?)?.toDouble();
      } else {
        lat = (m['lat'] as num?)?.toDouble() ?? (m['latitude'] as num?)?.toDouble();
        lng = (m['lng'] as num?)?.toDouble() ?? (m['longitude'] as num?)?.toDouble();
      }

      if (lat != null && lng != null) {
        _parsedStops.add({
          ...m,
          'index': i + 1,
          'name': (m['name'] ?? m['title'] ?? 'Parada ${i + 1}').toString(),
          'lat': lat,
          'lng': lng,
          'time': (m['arrival_time'] ?? m['time'] ?? '').toString(),
          'category': (m['category'] ?? m['type'] ?? 'cultural').toString(),
          'price_mxn': (m['price_mxn'] as num?)?.toDouble() ?? 0.0,
        });
      }
    }

    // 2. Extraer o interpolar la geometría de ruta OSRM (OpenStreetMap)
    final effectiveGeometry = widget.routeGeometry ?? widget.routeCoordinates;
    if (effectiveGeometry != null && effectiveGeometry.isNotEmpty) {
      for (final pt in effectiveGeometry) {
        if (pt is List && pt.length >= 2) {
          final p0 = (pt[0] as num).toDouble();
          final p1 = (pt[1] as num).toDouble();
          if (p0 < 0 && p1 > 0) {
            _parsedPath.add([p1, p0]);
          } else {
            _parsedPath.add([p0, p1]);
          }
        }
      }
    }

    // Sin geometría: línea recta del inicio, por las paradas, al fin
    if (_parsedPath.isEmpty) {
      final start = _endpoints.where((e) => e['kind'] != 'end').firstOrNull;
      final end = _endpoints.where((e) => e['kind'] != 'start').firstOrNull;
      final pts = [?start, ..._parsedStops, ?end];
      if (pts.length >= 2) {
        for (final p in pts) {
          _parsedPath.add([p['lat'] as double, p['lng'] as double]);
        }
      }
    }

    // 3. Calcular Bounding Box y Zoom Óptimo
    final allPoints = <List<double>>[];
    for (final s in _parsedStops) {
      allPoints.add([s['lat'] as double, s['lng'] as double]);
    }
    allPoints.addAll(_parsedPath);
    for (final e in _endpoints) {
      allPoints.add([e['lat'] as double, e['lng'] as double]);
    }

    if (allPoints.isNotEmpty) {
      double minLat = allPoints.first[0];
      double maxLat = allPoints.first[0];
      double minLng = allPoints.first[1];
      double maxLng = allPoints.first[1];

      for (final p in allPoints) {
        if (p[0] < minLat) minLat = p[0];
        if (p[0] > maxLat) maxLat = p[0];
        if (p[1] < minLng) minLng = p[1];
        if (p[1] > maxLng) maxLng = p[1];
      }

      _centerLat = (minLat + maxLat) / 2.0;
      _centerLng = (minLng + maxLng) / 2.0;

      final latSpan = (maxLat - minLat).abs();
      final lngSpan = (maxLng - minLng).abs();
      final maxSpan = math.max(latSpan, lngSpan * 0.7);

      if (maxSpan > 0.15) {
        _zoom = 12.0;
      } else if (maxSpan > 0.08) {
        _zoom = 13.0;
      } else if (maxSpan > 0.04) {
        _zoom = 14.0;
      } else if (maxSpan > 0.018) {
        _zoom = 15.0;
      } else {
        _zoom = 16.0;
      }

      _initialCenterLat = _centerLat;
      _initialCenterLng = _centerLng;
      _initialZoom = _zoom;
      _panOffset = Offset.zero;
    }
  }

  static double _metersBetween((double, double) a, (double, double) b) {
    const r = 6371000.0;
    final dLat = (b.$1 - a.$1) * math.pi / 180;
    final dLng = (b.$2 - a.$2) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.$1 * math.pi / 180) * math.cos(b.$1 * math.pi / 180) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  void _resetView() {
    if (_useGoogleMaps) {
      _renderGoogleMap();
    } else {
      setState(() {
        _centerLat = _initialCenterLat;
        _centerLng = _initialCenterLng;
        _zoom = _initialZoom;
        _panOffset = Offset.zero;
      });
    }
    widget.onResetView?.call();
  }

  void _zoomIn() {
    setState(() {
      _zoom = math.min(_zoom + 1.0, kCleanBasemapMaxZoom.toDouble());
    });
  }

  void _zoomOut() {
    setState(() {
      _zoom = math.max(_zoom - 1.0, 11.0);
    });
  }

  void _openInOpenStreetMap() {
    if (_parsedStops.isEmpty) return;
    final first = _parsedStops.first;
    final last = _parsedStops.last;
    final url =
        'https://www.openstreetmap.org/directions?engine=fossgis_osrm_foot&route=${first['lat']}%2C${first['lng']}%3B${last['lat']}%2C${last['lng']}';
    if (kIsWeb) {
      web.window.open(url, '_blank');
    }
  }

  void _openInGoogleMaps() {
    if (_parsedStops.isEmpty) return;
    // Con inicio y fin marcados, el recorrido va de uno al otro pasando por todas las paradas
    final start = _endpoints.where((e) => e['kind'] != 'end').firstOrNull;
    final end = _endpoints.where((e) => e['kind'] != 'start').firstOrNull;
    final points = [?start, ..._parsedStops, ?end];
    final origin = '${points.first['lat']},${points.first['lng']}';
    final destination = '${points.last['lat']},${points.last['lng']}';
    final waypoints = points.length > 2
        ? points.sublist(1, points.length - 1).map((s) => '${s['lat']},${s['lng']}').join('|')
        : '';
    final url =
        'https://www.google.com/maps/dir/?api=1&origin=$origin&destination=$destination${waypoints.isNotEmpty ? '&waypoints=$waypoints' : ''}&travelmode=${widget.googleTravelMode}';
    if (kIsWeb) {
      web.window.open(url, '_blank');
    }
  }

  // ==========================================
  // MATEMÁTICAS DE PROYECCIÓN WEB MERCATOR (MODO FALLBACK)
  // ==========================================
  static double _latToY(double lat, double zoom) {
    final latRad = lat * math.pi / 180.0;
    final clamped = latRad.clamp(-1.4844, 1.4844);
    return (1.0 - math.log(math.tan(clamped) + (1.0 / math.cos(clamped))) / math.pi) /
        2.0 *
        math.pow(2.0, zoom) *
        256.0;
  }

  static double _lngToX(double lng, double zoom) {
    return (lng + 180.0) / 360.0 * math.pow(2.0, zoom) * 256.0;
  }

  Offset _geoToPixel(double lat, double lng, Size viewportSize) {
    final centerX = _lngToX(_centerLng, _zoom);
    final centerY = _latToY(_centerLat, _zoom);

    final x = _lngToX(lng, _zoom) - centerX + (viewportSize.width / 2.0) + _panOffset.dx;
    final y = _latToY(lat, _zoom) - centerY + (viewportSize.height / 2.0) + _panOffset.dy;

    return Offset(x, y);
  }

  @override
  Widget build(BuildContext context) {
    if (_useGoogleMaps) {
      return _buildGoogleMapsContainer();
    }
    return _buildOsmFallbackContainer();
  }

  /// Visor interactivo Google Maps API con ruta OSRM y barra de estado inferior
  Widget _buildGoogleMapsContainer() {
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: widget.isDark ? const Color(0xFF141418) : const Color(0xFFF0EEE9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: widget.isDark ? Colors.white12 : OhtliColors.cardBorder,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(widget.isDark ? 0.35 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: Column(
          children: [
            // Área cartográfica principal de Google Maps
            Expanded(
              child: HtmlElementView(viewType: _viewType),
            ),
            // En el mapa compacto (sin barra), la leyenda va sola debajo.
            if (_legendModes.isNotEmpty && widget.compact) _buildLegend(inline: false),

            // Barra inferior compacta con controles fuera del PlatformView para garantizar clics
            if (!widget.compact)
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: widget.isDark ? const Color(0xFF1A1B20) : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: widget.isDark ? Colors.white12 : OhtliColors.cardBorder,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _legendModes.isNotEmpty
                        ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: _buildLegend(inline: true))
                        : Row(children: [
                            RouteSwatch(mode: _singleMode, isDark: widget.isDark),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                widget.title ??
                                    '${widget.modeLabel}${_parsedStops.isEmpty ? '' : ' · ${_parsedStops.length} ${_parsedStops.length == 1 ? 'parada' : 'paradas'}'}',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: widget.isDark ? Colors.white70 : OhtliColors.onyx,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ]),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Centrar ruta completa',
                    child: InkWell(
                      onTap: _resetView,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.center_focus_strong_rounded,
                              size: 14,
                              color: widget.isDark ? Colors.white70 : OhtliColors.onyx,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Centrar',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: widget.isDark ? Colors.white70 : OhtliColors.onyx,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: _openInOpenStreetMap,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      child: Text(
                        'OSM',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: OhtliColors.stormyTeal,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: _openInGoogleMaps,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: OhtliColors.stormyTeal,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.navigation_rounded, size: 12, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(
                            'Google Maps',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Respaldo sobre el lienzo gris de Esri (con datos de OpenStreetMap) si no hay API key
  Widget _buildOsmFallbackContainer() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewWidth = constraints.maxWidth;
        final viewHeight = widget.height;
        final viewSize = Size(viewWidth, viewHeight);

        final intZoom = _zoom.floor();
        final centerX = _lngToX(_centerLng, intZoom.toDouble());
        final centerY = _latToY(_centerLat, intZoom.toDouble());

        final worldLeft = centerX - (viewWidth / 2.0) - _panOffset.dx;
        final worldRight = centerX + (viewWidth / 2.0) - _panOffset.dx;
        final worldTop = centerY - (viewHeight / 2.0) - _panOffset.dy;
        final worldBottom = centerY + (viewHeight / 2.0) - _panOffset.dy;

        final minTileX = (worldLeft / 256.0).floor();
        final maxTileX = (worldRight / 256.0).floor();
        final minTileY = (worldTop / 256.0).floor();
        final maxTileY = (worldBottom / 256.0).floor();

        final maxTileIndex = (1 << intZoom) - 1;

        final tileWidgets = <Widget>[];
        for (int tx = minTileX; tx <= maxTileX; tx++) {
          for (int ty = minTileY; ty <= maxTileY; ty++) {
            if (tx < 0 || tx > maxTileIndex || ty < 0 || ty > maxTileIndex) continue;

            final tileViewX = (tx * 256.0) - centerX + (viewWidth / 2.0) + _panOffset.dx;
            final tileViewY = (ty * 256.0) - centerY + (viewHeight / 2.0) + _panOffset.dy;

            final Widget tileImage = cleanBasemapTile(intZoom, tx, ty,
                dark: widget.isDark, fallback: widget.isDark ? const Color(0xFF1B1C21) : const Color(0xFFF2EFE9));

            tileWidgets.add(
              Positioned(
                left: tileViewX,
                top: tileViewY,
                width: 256,
                height: 256,
                child: tileImage,
              ),
            );
          }
        }

        final stopOffsets = <Map<String, dynamic>>[];
        for (final s in _parsedStops) {
          final offset = _geoToPixel(s['lat'] as double, s['lng'] as double, viewSize);
          stopOffsets.add({
            ...s,
            'offset': offset,
          });
        }

        // Lo mismo que en Google: a pie, puntos; en un vehículo, línea del color de su medio.
        final legs = widget.routeLegs;
        final routeLines = <RouteLine>[
          if (legs != null && legs.isNotEmpty)
            for (final l in legs)
              if (l.points.length >= 2)
                RouteLine([for (final pt in l.points) _geoToPixel(pt[0], pt[1], viewSize)],
                    routeColorOf(l.mode, isDark: widget.isDark), routeStrokeOf(l),
                    change: l.change)
          else if (_parsedPath.length >= 2)
            RouteLine([for (final pt in _parsedPath) _geoToPixel(pt[0], pt[1], viewSize)],
                routeColorOf(_singleMode, isDark: widget.isDark),
                _singleMode == 'walking' ? RouteStroke.dotted : RouteStroke.solid),
        ];

        return Container(
          width: viewWidth,
          height: viewHeight,
          decoration: BoxDecoration(
            color: widget.isDark ? const Color(0xFF141418) : const Color(0xFFE9ECEF),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: widget.isDark ? Colors.white12 : OhtliColors.cardBorder,
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(widget.isDark ? 0.35 : 0.08),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      setState(() {
                        _panOffset += details.delta;
                      });
                    },
                    child: Stack(
                      children: [
                        ...tileWidgets,
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _OsmRoutePainter(
                              lines: routeLines,
                              isDark: widget.isDark,
                              ends: [
                                for (final e in _endpoints)
                                  (
                                    _geoToPixel(e['lat'] as double, e['lng'] as double, viewSize),
                                    e['kind'] == 'end' ? OhtliColors.xoconostle : OhtliColors.stormyTeal,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        for (final e in _endpoints)
                          Builder(builder: (_) {
                            final pt = _geoToPixel(e['lat'] as double, e['lng'] as double, viewSize);
                            final kind = e['kind'] as String;
                            final title = kind == 'both' ? 'Inicio y fin' : (kind == 'start' ? 'Inicio' : 'Fin');
                            // La punta del pin queda justo sobre el punto.
                            return Positioned(
                              left: pt.dx - _EndpointPin.width * kPinTip.dx,
                              top: pt.dy - _EndpointPin.height * kPinTip.dy,
                              child: Tooltip(
                                message: '$title: ${e['name']}',
                                child: _EndpointPin(kind: kind),
                              ),
                            );
                          }),
                        ...stopOffsets.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final s = entry.value;
                          final Offset pt = s['offset'] as Offset;
                          final bool isHovered = _hoveredStopIndex == idx;
                          // Todas las paradas iguales: el inicio y el fin los marcan sus pines.
                          const Color pinColor = OhtliColors.stormyTeal;

                          return Positioned(
                            left: pt.dx - 16,
                            top: pt.dy - 16,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: (_) => setState(() => _hoveredStopIndex = idx),
                              onExit: (_) => setState(() => _hoveredStopIndex = null),
                              child: GestureDetector(
                                onTap: () {
                                  if (idx < _parsedStops.length) {
                                    widget.onStopSelected?.call(_parsedStops[idx]);
                                  }
                                },
                                child: AnimatedScale(
                                  scale: isHovered ? 1.18 : 1.0,
                                  duration: const Duration(milliseconds: 160),
                                  child: Tooltip(
                                    message: '${s['index']}. ${s['name']}',
                                    child: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: pinColor,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white, width: 2.5),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withOpacity(0.45),
                                            blurRadius: 8,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                      child: Center(
                                        child: Text(
                                          '${s['index']}',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),

                if (!widget.compact)
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: (widget.isDark ? const Color(0xFF141418) : Colors.white).withOpacity(0.92),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: OhtliColors.stormyTeal.withOpacity(0.35)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.14),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    // Leyenda de medios (como en el mapa de Google) o el medio de la ruta.
                    child: _legendModes.isNotEmpty
                        ? _buildLegend(inline: true)
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            RouteSwatch(mode: _singleMode, isDark: widget.isDark),
                            const SizedBox(width: 6),
                            Text(
                              widget.title ??
                                  '${widget.modeLabel}${_parsedStops.isEmpty ? '' : ' · ${_parsedStops.length} ${_parsedStops.length == 1 ? 'parada' : 'paradas'}'}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: widget.isDark ? Colors.white : OhtliColors.onyx,
                              ),
                            ),
                          ]),
                  ),
                ),

                Positioned(
                  top: 12,
                  right: 12,
                  child: Column(
                    children: [
                      _buildMapIconButton(
                        icon: Icons.add_rounded,
                        tooltip: 'Acercar mapa',
                        onTap: _zoomIn,
                      ),
                      const SizedBox(height: 6),
                      _buildMapIconButton(
                        icon: Icons.remove_rounded,
                        tooltip: 'Alejar mapa',
                        onTap: _zoomOut,
                      ),
                      const SizedBox(height: 6),
                      _buildMapIconButton(
                        icon: Icons.center_focus_strong_rounded,
                        tooltip: 'Centrar ruta completa',
                        onTap: _resetView,
                      ),
                    ],
                  ),
                ),

                if (!widget.compact)
                Positioned(
                  bottom: 12,
                  right: 12,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _openInOpenStreetMap,
                        icon: const Icon(Icons.map_outlined, size: 14, color: Colors.white),
                        label: Text(
                          'Ver en OpenStreetMap',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2C666E),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          elevation: 3,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _openInGoogleMaps,
                        icon: Icon(
                          Icons.navigation_rounded,
                          size: 13,
                          color: widget.isDark ? Colors.white70 : OhtliColors.onyx,
                        ),
                        label: Text(
                          'Google Maps',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: widget.isDark ? Colors.white70 : OhtliColors.onyx,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: (widget.isDark ? Colors.black : Colors.white).withOpacity(0.85),
                          side: BorderSide(color: widget.isDark ? Colors.white24 : OhtliColors.cardBorder),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                      ),
                    ],
                  ),
                ),

                Positioned(
                  bottom: 8,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (widget.isDark ? Colors.black : Colors.white).withOpacity(0.65),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      kCleanBasemapCredit,
                      style: GoogleFonts.inter(
                        fontSize: 9,
                        color: widget.isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMapIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: (widget.isDark ? const Color(0xFF1E1E22) : Colors.white).withOpacity(0.92),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.isDark ? Colors.white12 : OhtliColors.cardBorder,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.12),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              icon,
              size: 18,
              color: widget.isDark ? Colors.white : OhtliColors.onyx,
            ),
          ),
        ),
      ),
    );
  }
}

/// Pintor del recorrido en el mapa sin Google: los pedazos como en el mapa de Google y el punto
/// exacto del inicio y el fin bajo la punta de su pin.
class _OsmRoutePainter extends CustomPainter {
  final List<RouteLine> lines;
  final bool isDark;
  final List<(Offset, Color)> ends;

  _OsmRoutePainter({required this.lines, required this.isDark, this.ends = const []});

  @override
  void paint(Canvas canvas, Size size) {
    paintRouteLines(canvas, lines, isDark: isDark, width: 4.4);
    for (final (p, color) in ends) {
      canvas.drawCircle(p, 5, Paint()..color = Colors.white);
      canvas.drawCircle(p, 3.4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _OsmRoutePainter oldDelegate) =>
      oldDelegate.lines != lines || oldDelegate.isDark != isDark || oldDelegate.ends != ends;
}

/// Pin de Ohtli (assets/pin.svg) para el inicio y el fin en el mapa sin Google. La punta queda
/// abajo a la derecha (el pin va inclinado); la letra, en el hueco.
class _EndpointPin extends StatelessWidget {
  const _EndpointPin({required this.kind});
  final String kind;

  static const double width = 28;
  static const double height = 52;

  @override
  Widget build(BuildContext context) {
    final color = kind == 'end' ? OhtliColors.xoconostle : OhtliColors.stormyTeal;
    final letter = kind == 'both' ? '' : (kind == 'start' ? 'I' : 'F');
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: SvgPicture.asset('assets/pin.svg', colorFilter: ColorFilter.mode(color, BlendMode.srcIn)),
          ),
          if (letter.isNotEmpty)
            Positioned(
              left: 14 - 6,
              top: 15 - 7,
              width: 12,
              height: 14,
              child: Center(
                child: Text(letter, style: GoogleFonts.inter(fontSize: 9, fontWeight: FontWeight.w900, color: color)),
              ),
            ),
        ],
      ),
    );
  }
}
