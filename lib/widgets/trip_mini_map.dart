import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/trip_endpoints.dart';
import '../theme/colors.dart';
import 'route_endpoint_pin.dart';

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

/// Tramo de la ruta entre dos paradas (posiciones en la lista de paradas).
class MiniMapSegment {
  final int from;
  final int to;
  final Color? color;

  /// Trazo por calles del tramo ([lat, lng]); sin él, línea recta entre las dos paradas.
  final List<List<double>>? path;

  const MiniMapSegment(this.from, this.to, {this.color, this.path});
}

/// Mapa estático con teselas de OpenStreetMap, la ruta punteada y las paradas numeradas.
/// No captura gestos: quien lo usa decide qué pasa al tocarlo (p. ej. abrir la ruta completa).
class TripMiniMap extends StatelessWidget {
  final List<MiniMapStop> stops;
  final bool isDark;

  /// Centro por defecto cuando no hay paradas con ubicación (Centro Histórico).
  static const double _defaultLat = 19.4326;
  static const double _defaultLng = -99.1332;

  /// Tramos a dibujar. Sin ellos, la ruta une las paradas en orden; con ramas, cada una
  /// lleva su línea de su color.
  final List<MiniMapSegment>? segments;

  /// Inicio y fin del recorrido ({name, lat, lng}): se marcan con el pin de Ohtli, aparte de
  /// las paradas (uno solo si es el mismo lugar).
  final Map<String, dynamic>? startPoint;
  final Map<String, dynamic>? endPoint;

  /// Trazo de los tramos que no unen dos paradas ([lat, lng]): la salida desde el punto de
  /// partida y el regreso.
  final List<List<List<double>>> outerPaths;

  const TripMiniMap({
    super.key,
    required this.stops,
    this.isDark = false,
    this.segments,
    this.startPoint,
    this.endPoint,
    this.outerPaths = const [],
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
      // El encuadre incluye el inicio y el fin aunque no sean paradas.
      final frame = [...stops, for (final e in ends) MiniMapStop(lat: e.$2, lng: e.$3, number: 0)];
      // Con pines, más margen: el pin sobresale hacia arriba del punto.
      final double fit = frame.isEmpty ? 12 : fitZoom(frame, size, pad: ends.isEmpty ? 30 : 40);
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
      final double lift = ends.isEmpty ? 0 : 12;
      Offset toView(Offset world) => (world - center) * k + Offset(size.width / 2, size.height / 2 + lift);

      // En pantallas densas se piden teselas de un nivel más y se dibujan a la mitad: el mapa se ve nítido.
      final double dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1;
      final int tileZoom = math.min(19, zoom + (dpr >= 1.5 ? 1 : 0));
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
          Widget img = Image.network(
            'https://tile.openstreetmap.org/$tileZoom/$wrappedX/$ty.png',
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          );
          if (isDark) {
            img = ColorFiltered(
              colorFilter: const ColorFilter.matrix(<double>[
                -0.17, -0.57, -0.06, 0, 222, //
                -0.17, -0.57, -0.06, 0, 228, //
                -0.17, -0.57, -0.06, 0, 234, //
                0, 0, 0, 1, 0,
              ]),
              child: img,
            );
          }
          tiles.add(Positioned(
            left: (tx * _tile - left) / factor * k,
            top: (ty * _tile - top) / factor * k,
            width: shown + 0.5,
            height: shown + 0.5,
            child: img,
          ));
        }
      }

      final points = [for (final s in stops) toView(_world(s.lat, s.lng, zoom))];
      // Los tramos con trazo por calles se proyectan igual que las paradas.
      final paths = [
        for (final seg in segments ?? const <MiniMapSegment>[])
          seg.path == null || seg.path!.length < 2 ? null : [for (final pt in seg.path!) toView(_world(pt[0], pt[1], zoom))],
      ];
      final outer = [
        for (final path in outerPaths)
          if (path.length >= 2) [for (final pt in path) toView(_world(pt[0], pt[1], zoom))],
      ];

      return ClipRect(
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: isDark ? const Color(0xFF1E1E22) : const Color(0xFFE9ECEA))),
            ...tiles,
            // Velo suave para que la ruta resalte sobre el mapa.
            Positioned.fill(
              child: ColoredBox(color: (isDark ? Colors.black : Colors.white).withValues(alpha: isDark ? 0.18 : 0.22)),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: _RoutePainter(points: points, stops: stops, isDark: isDark, segments: segments, paths: paths, outer: outer),
              ),
            ),
            for (final e in ends)
              Builder(builder: (_) {
                const pin = RouteEndpointPin(kind: EndpointKind.start, height: 34);
                final p = toView(_world(e.$2, e.$3, zoom));
                // La punta del pin (abajo a la derecha) queda sobre el punto.
                return Positioned(
                  left: p.dx - pin.width + 1,
                  top: p.dy - pin.height,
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
                child: Text('© OpenStreetMap',
                    style: GoogleFonts.inter(fontSize: 9, color: isDark ? Colors.white70 : OhtliColors.subtleText)),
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
  final List<MiniMapSegment>? segments;

  /// Trazo proyectado de cada tramo de [segments] (null = línea recta).
  final List<List<Offset>?> paths;

  /// Salida y regreso, ya proyectados.
  final List<List<Offset>> outer;

  _RoutePainter({required this.points, required this.stops, required this.isDark, this.segments, this.paths = const [], this.outer = const []});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const teal = OhtliColors.stormyTeal;
    final halo = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? 0.35 : 0.9)
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final tramos = segments ??
        [for (int i = 0; i + 1 < points.length; i++) MiniMapSegment(i, i + 1)];
    const dash = 7.0, gap = 5.0;
    void dashed(List<Offset> pts, Paint line) {
      double phase = 0;
      for (int i = 0; i + 1 < pts.length; i++) {
        final a = pts[i];
        final d = pts[i + 1] - a;
        final len = d.distance;
        if (len < 0.01) continue;
        final dir = d / len;
        double t = 0;
        while (t < len) {
          final inDash = phase < dash;
          final step = math.min(len - t, inDash ? dash - phase : dash + gap - phase);
          if (inDash) {
            final p1 = a + dir * t;
            final p2 = a + dir * (t + step);
            canvas.drawLine(p1, p2, halo);
            canvas.drawLine(p1, p2, line);
          }
          t += step;
          phase = (phase + step) % (dash + gap);
        }
      }
    }

    // La salida y el regreso, con el mismo trazo.
    for (final pts in outer) {
      dashed(
          pts,
          Paint()
            ..color = teal
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke);
    }
    for (final (j, seg) in tramos.indexed) {
      if (seg.from < 0 || seg.to < 0 || seg.from >= points.length || seg.to >= points.length) continue;
      final line = Paint()
        ..color = seg.color ?? teal
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      // Por calles si el tramo tiene trazo; si no, recto entre las dos paradas. Los guiones
      // siguen de un pedazo al otro para que la línea punteada se vea pareja.
      dashed((j < paths.length ? paths[j] : null) ?? [points[seg.from], points[seg.to]], line);
    }

    for (int i = 0; i < points.length; i++) {
      final s = stops[i];
      final p = points[i];
      if (s.unplanned) {
        canvas.drawCircle(p, 6.5, Paint()..color = Colors.white);
        canvas.drawCircle(p, 4.5, Paint()..color = OhtliColors.accent);
        continue;
      }
      final Color tone = s.color ?? teal;
      final Color fill = s.isNext ? OhtliColors.accent : (s.visited ? tone : Colors.white);
      canvas.drawCircle(p + const Offset(0, 1.5), 12.5, Paint()..color = Colors.black.withValues(alpha: 0.18));
      canvas.drawCircle(p, 12, Paint()..color = fill);
      canvas.drawCircle(
        p,
        12,
        Paint()
          ..color = s.visited || s.isNext ? Colors.white : tone
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.color != null ? 3 : 2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${s.number}',
          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w800, color: s.visited || s.isNext ? Colors.white : tone),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _RoutePainter old) =>
      old.points != points ||
      old.isDark != isDark ||
      old.stops != stops ||
      old.segments != segments ||
      old.paths != paths ||
      old.outer != outer;
}
