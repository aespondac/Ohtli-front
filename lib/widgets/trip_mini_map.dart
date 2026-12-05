import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/route_paths.dart';
import '../services/trip_endpoints.dart';
import '../theme/colors.dart';
import 'route_endpoint_pin.dart';
import 'route_style.dart';

/// Parada que se dibuja en el mini mapa.
class MiniMapStop {
  final double lat;
  final double lng;
  final int number;
  final bool visited;
  final bool isNext;

  /// Desvío (lugar no previsto): punto pequeño sin número.
  final bool unplanned;

  /// Color de la rama cuando el grupo se separa (null = turquesa, todo el grupo).
  final Color? color;

  const MiniMapStop({
    required this.lat,
    required this.lng,
    required this.number,
    this.visited = false,
    this.isNext = false,
    this.unplanned = false,
    this.color,
  });
}

/// Mapa estático y limpio (lienzo gris claro u oscuro de Esri, como el del PDF) con el
/// recorrido como en el mapa completo: a pie, puntos; en un vehículo, línea del color de su
/// medio. Paradas numeradas e inicio y fin con el pin de Ohtli. No captura gestos: quien lo usa
/// decide qué pasa al tocarlo (p. ej. abrir la ruta completa).
class TripMiniMap extends StatelessWidget {
  final List<MiniMapStop> stops;
  final bool isDark;

  /// Centro por defecto cuando no hay paradas con ubicación (Centro Histórico).
  static const double _defaultLat = 19.4326;
  static const double _defaultLng = -99.1332;

  /// Pedazos del recorrido (ver [routePieces]). Sin ellos, rectas entre las paradas en orden.
  final List<RouteLegDraw>? pieces;

  /// Inicio y fin del recorrido ({name, lat, lng}): se marcan con el pin de Ohtli, aparte de
  /// las paradas (uno solo si es el mismo lugar).
  final Map<String, dynamic>? startPoint;
  final Map<String, dynamic>? endPoint;

  const TripMiniMap({
    super.key,
    required this.stops,
    this.isDark = false,
    this.pieces,
    this.startPoint,
    this.endPoint,
  });

  /// Pines del inicio y el fin: (tipo, lat, lng).
  List<(EndpointKind, double, double)> get _endpoints {
    (double, double)? c(Map<String, dynamic>? p) {
      final lat = p?['lat'], lng = p?['lng'];
      return lat is num && lng is num ? (lat.toDouble(), lng.toDouble()) : null;
    }

    final a = c(startPoint), b = c(endPoint);
    if (a != null && b != null && metersBetween(a.$1, a.$2, b.$1, b.$2) < kSameEndpointMeters) {
      return [(EndpointKind.both, a.$1, a.$2)];
    }
    return [
      if (a != null) (EndpointKind.start, a.$1, a.$2),
      if (b != null) (EndpointKind.end, b.$1, b.$2),
    ];
  }

  static const double _tile = 256;

  static Offset _world(double lat, double lng, num zoom) {
    final scale = _tile * math.pow(2, zoom);
    final x = (lng + 180) / 360 * scale;
    final s = math.sin(lat * math.pi / 180).clamp(-0.9999, 0.9999);
    final y = (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * scale;
    return Offset(x, y);
  }

  /// Zoom (con decimales) que encuadra todas las paradas dentro de [size] con [pad] de margen.
  static double fitZoom(List<MiniMapStop> stops, Size size, {double pad = 30}) {
    if (stops.length < 2) return 15;
    double minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final s in stops) {
      final p = _world(s.lat, s.lng, 0);
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    final availW = math.max(40.0, size.width - pad * 2);
    final availH = math.max(40.0, size.height - pad * 2);
    final zx = math.log(availW / math.max(maxX - minX, 1e-9)) / math.ln2;
    final zy = math.log(availH / math.max(maxY - minY, 1e-9)) / math.ln2;
    return math.min(zx, zy).clamp(3.0, 16.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      final ends = _endpoints;
      final drawn = pieces ?? const <RouteLegDraw>[];
      // El encuadre incluye el inicio, el fin y todo el trazo, aunque no sean paradas.
      final frame = [
        ...stops,
        for (final e in ends) MiniMapStop(lat: e.$2, lng: e.$3, number: 0),
        for (final p in drawn)
          for (final pt in p.points) MiniMapStop(lat: pt[0], lng: pt[1], number: 0),
      ];
      // Con pines, más margen: el pin sobresale hacia arriba del punto.
      final double fit = frame.isEmpty ? 12 : fitZoom(frame, size, pad: ends.isEmpty ? 26 : 34);
      final int zoom = fit.floor();
      // Escala entre el nivel entero de teselas y el encuadre exacto (1 ≤ k < 2).
      final double k = math.pow(2, fit - zoom).toDouble();

      // Centro: punto medio del encuadre (en píxeles del mundo).
      Offset center;
      if (frame.isEmpty) {
        center = _world(_defaultLat, _defaultLng, zoom);
      } else {
        double minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
        for (final s in frame) {
          final p = _world(s.lat, s.lng, zoom);
          minX = math.min(minX, p.dx);
          maxX = math.max(maxX, p.dx);
          minY = math.min(minY, p.dy);
          maxY = math.max(maxY, p.dy);
        }
        center = Offset((minX + maxX) / 2, (minY + maxY) / 2);
      }
      // Con pines se baja un poco el dibujo para que el de más arriba no se corte.
      final double lift = ends.isEmpty ? 0 : 10;
      Offset toView(Offset world) => (world - center) * k + Offset(size.width / 2, size.height / 2 + lift);

      // En pantallas densas se piden teselas de un nivel más y se dibujan a la mitad: el mapa se ve nítido.
      final double dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1;
      final int tileZoom = math.min(kCleanBasemapMaxZoom, zoom + (dpr >= 1.5 ? 1 : 0));
      final double factor = math.pow(2, tileZoom - zoom).toDouble();
      final double shown = _tile / factor * k;
      final double left = (center.dx - size.width / 2 / k) * factor;
      final double top = (center.dy - (size.height / 2 + lift) / k) * factor;
      final int maxIndex = (1 << tileZoom) - 1;

      final tiles = <Widget>[];
      for (int tx = (left / _tile).floor(); tx <= ((left + size.width / k * factor) / _tile).floor(); tx++) {
        for (int ty = (top / _tile).floor(); ty <= ((top + size.height / k * factor) / _tile).floor(); ty++) {
          if (ty < 0 || ty > maxIndex) continue;
          final wrappedX = ((tx % (maxIndex + 1)) + (maxIndex + 1)) % (maxIndex + 1);
          tiles.add(Positioned(
            left: (tx * _tile - left) / factor * k,
            top: (ty * _tile - top) / factor * k,
            width: shown + 0.5,
            height: shown + 0.5,
            child: cleanBasemapTile(tileZoom, wrappedX, ty, dark: isDark),
          ));
        }
      }

      final points = [for (final s in stops) toView(_world(s.lat, s.lng, zoom))];
      final lines = <RouteLine>[
        if (pieces != null)
          for (final p in pieces!)
            if (p.points.length >= 2)
              RouteLine(
                [for (final pt in p.points) toView(_world(pt[0], pt[1], zoom))],
                routeColorOf(p.mode, isDark: isDark),
                routeStrokeOf(p),
                change: p.change,
              )
        else
          // Sin trazo: rectas estimadas entre las paradas, en orden.
          for (int i = 0; i + 1 < points.length; i++)
            RouteLine([points[i], points[i + 1]], routeColorOf('other', isDark: isDark), RouteStroke.dashed),
      ];

      return ClipRect(
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: isDark ? const Color(0xFF1B1C20) : const Color(0xFFF2F0EB))),
            ...tiles,
            Positioned.fill(
              child: CustomPaint(
                painter: _RoutePainter(points: points, stops: stops, isDark: isDark, lines: lines, ends: [
                  for (final e in ends) (e.$1, toView(_world(e.$2, e.$3, zoom))),
                ]),
              ),
            ),
            for (final e in ends)
              Builder(builder: (_) {
                const pin = RouteEndpointPin(kind: EndpointKind.start, height: 30);
                final p = toView(_world(e.$2, e.$3, zoom));
                // La punta del pin queda justo sobre el punto.
                return Positioned(
                  left: p.dx - pin.width * kPinTip.dx,
                  top: p.dy - pin.height * kPinTip.dy,
                  child: RouteEndpointPin(kind: e.$1, height: pin.height),
                );
              }),
            Positioned(
              left: 6,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(kCleanBasemapCredit,
                    style: GoogleFonts.inter(fontSize: 8.5, color: isDark ? Colors.white60 : OhtliColors.subtleText)),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _RoutePainter extends CustomPainter {
  final List<Offset> points;
  final List<MiniMapStop> stops;
  final bool isDark;
  final List<RouteLine> lines;

  /// Inicio y fin ya proyectados: se marca el punto exacto bajo la punta del pin.
  final List<(EndpointKind, Offset)> ends;

  _RoutePainter({required this.points, required this.stops, required this.isDark, required this.lines, this.ends = const []});

  @override
  void paint(Canvas canvas, Size size) {
    paintRouteLines(canvas, lines, isDark: isDark, width: 3.2);

    for (final (kind, p) in ends) {
      canvas.drawCircle(p, 4.2, Paint()..color = Colors.white);
      canvas.drawCircle(p, 2.8, Paint()..color = endpointColor(kind));
    }

    const teal = OhtliColors.stormyTeal;
    for (int i = 0; i < points.length; i++) {
      final s = stops[i];
      final p = points[i];
      if (s.unplanned) {
        canvas.drawCircle(p, 5.5, Paint()..color = Colors.white);
        canvas.drawCircle(p, 3.8, Paint()..color = OhtliColors.accent);
        continue;
      }
      final Color tone = s.color ?? teal;
      final Color fill = s.isNext ? OhtliColors.accent : (s.visited ? tone : Colors.white);
      const double r = 10;
      canvas.drawCircle(p + const Offset(0, 1.2), r + 0.6, Paint()..color = Colors.black.withValues(alpha: 0.16));
      canvas.drawCircle(p, r, Paint()..color = fill);
      canvas.drawCircle(
        p,
        r,
        Paint()
          ..color = s.visited || s.isNext ? Colors.white : tone
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.color != null ? 2.6 : 2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${s.number}',
          style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w800, color: s.visited || s.isNext ? Colors.white : tone),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _RoutePainter old) =>
      old.points != points || old.isDark != isDark || old.stops != stops || old.lines != lines || old.ends != ends;
}
