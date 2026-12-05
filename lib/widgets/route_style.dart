import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/route_paths.dart';
import '../services/trip_transfers.dart';

/// Mapa base limpio para los mapas que dibuja Ohtli (el mismo del PDF): el lienzo gris claro u
/// oscuro de Esri, sin íconos, y encima su capa de nombres. Llega hasta el nivel 16.
const int kCleanBasemapMaxZoom = 16;

List<String> cleanBasemapUrls(int z, int x, int y, {bool dark = false}) {
  const base = 'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas';
  final tone = dark ? 'Dark' : 'Light';
  return [
    '$base/World_${tone}_Gray_Base/MapServer/tile/$z/$y/$x',
    '$base/World_${tone}_Gray_Reference/MapServer/tile/$z/$y/$x',
  ];
}

const String kCleanBasemapCredit = '© Esri · OpenStreetMap';

/// Suaviza el lienzo de Esri hacia los tonos de Ohtli: claro y cálido, u oscuro grafito.
ColorFilter cleanBasemapFilter({bool dark = false}) => ColorFilter.matrix(dark
    ? const <double>[0.55, 0, 0, 0, -4, 0, 0.55, 0, 0, -3, 0, 0, 0.58, 0, 0, 0, 0, 0, 1, 0]
    : const <double>[0.55, 0, 0, 0, 111, 0, 0.55, 0, 0, 109, 0, 0, 0.55, 0, 106, 0, 0, 0, 1, 0]);

/// Una tesela del mapa base limpio: el lienzo y sus nombres, ya suavizados.
Widget cleanBasemapTile(int z, int x, int y, {bool dark = false, Color? fallback}) {
  Widget img(String url) => Image.network(
        url,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback == null ? const SizedBox.shrink() : ColoredBox(color: fallback),
      );
  final urls = cleanBasemapUrls(z, x, y, dark: dark);
  return ColorFiltered(
    colorFilter: cleanBasemapFilter(dark: dark),
    child: Stack(fit: StackFit.expand, children: [img(urls[0]), img(urls[1])]),
  );
}

/// Punta del pin de Ohtli (assets/pin.svg) dentro de su caja: va inclinado, abajo casi a la derecha.
const Offset kPinTip = Offset(0.892, 0.998);

/// Cómo se ve un pedazo del recorrido en los mapas de Ohtli (minimapas, mapa completo y PDF):
/// a pie, puntos; en un vehículo, línea continua del color de su medio; una recta sin trazo
/// por calles, guiones.
enum RouteStroke { solid, dotted, dashed }

RouteStroke routeStrokeOf(RouteLegDraw p) {
  if (p.mode == 'walking') return RouteStroke.dotted;
  if (p.estimated) return RouteStroke.dashed;
  return RouteStroke.solid;
}

/// Color de un medio en el mapa; a pie, en modo oscuro, más claro para que se lea.
Color routeColorOf(String mode, {bool isDark = false}) {
  if (isDark && mode == 'walking') return const Color(0xFFCBD5E1);
  if (isDark && mode == 'other') return const Color(0xFFA8B3C2);
  return transferModeColor(mode);
}

/// Un pedazo ya proyectado a la pantalla.
class RouteLine {
  final List<Offset> points;
  final Color color;
  final RouteStroke stroke;

  /// Se sube o se baja de un vehículo en su primer punto.
  final bool change;
  const RouteLine(this.points, this.color, this.stroke, {this.change = false});
}

/// Pinta los pedazos del recorrido: primero el borde claro de las líneas, luego las líneas, los
/// guiones y al final los puntos, para que lo que va a pie se lea encima de todo.
void paintRouteLines(Canvas canvas, List<RouteLine> lines, {bool isDark = false, double width = 3.6}) {
  final halo = isDark ? const Color(0xFF0E0F12) : Colors.white;
  Path pathOf(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    return path;
  }

  final solids = [for (final l in lines) if (l.stroke == RouteStroke.solid && l.points.length >= 2) l];
  for (final l in solids) {
    canvas.drawPath(
        pathOf(l.points),
        Paint()
          ..color = halo.withValues(alpha: isDark ? 0.75 : 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width + 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }
  for (final l in solids) {
    canvas.drawPath(
        pathOf(l.points),
        Paint()
          ..color = l.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  // Guiones: recta estimada, más delgada.
  for (final l in lines) {
    if (l.stroke != RouteStroke.dashed || l.points.length < 2) continue;
    _along(l.points, width * 2.2, width * 1.6, (a, b) {
      canvas.drawLine(a, b, Paint()
        ..color = halo.withValues(alpha: 0.85)
        ..strokeWidth = width * 0.75 + 2
        ..strokeCap = StrokeCap.round);
      canvas.drawLine(a, b, Paint()
        ..color = l.color.withValues(alpha: 0.9)
        ..strokeWidth = width * 0.75
        ..strokeCap = StrokeCap.round);
    });
  }

  // Puntos: a pie.
  final r = math.max(1.6, width * 0.52);
  for (final l in lines) {
    if (l.stroke != RouteStroke.dotted || l.points.isEmpty) continue;
    final dots = <Offset>[];
    if (l.points.length == 1) {
      dots.add(l.points.first);
    } else {
      _spaced(l.points, r * 3.4, dots.add);
    }
    canvas.drawPoints(
        ui.PointMode.points,
        dots,
        Paint()
          ..color = halo.withValues(alpha: isDark ? 0.8 : 1)
          ..strokeWidth = (r + 1.1) * 2
          ..strokeCap = StrokeCap.round);
    canvas.drawPoints(
        ui.PointMode.points,
        dots,
        Paint()
          ..color = l.color
          ..strokeWidth = r * 2
          ..strokeCap = StrokeCap.round);
  }

  // Donde se sube o se baja de un vehículo a media ruta.
  for (final l in lines) {
    if (!l.change || l.points.isEmpty) continue;
    final p = l.points.first;
    canvas.drawCircle(p, width + 0.6, Paint()..color = Colors.white);
    canvas.drawCircle(
        p,
        width + 0.6,
        Paint()
          ..color = const Color(0xFF1F2A2A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
  }
}

/// Recorre la polilínea y llama a [onDash] con cada guion ([dash] de largo, [gap] de hueco).
void _along(List<Offset> pts, double dash, double gap, void Function(Offset, Offset) onDash) {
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
      if (inDash) onDash(a + dir * t, a + dir * (t + step));
      t += step;
      phase = (phase + step) % (dash + gap);
    }
  }
}

/// Puntos a la misma distancia ([every]) a lo largo de la polilínea, incluidos sus extremos.
void _spaced(List<Offset> pts, double every, void Function(Offset) onPoint) {
  double total = 0, next = 0;
  for (int i = 0; i + 1 < pts.length; i++) {
    final a = pts[i];
    final d = pts[i + 1] - a;
    final len = d.distance;
    if (len < 0.01) continue;
    while (next <= total + len) {
      onPoint(a + d / len * (next - total));
      next += every;
    }
    total += len;
  }
  if (total - (next - every) > every * 0.45) onPoint(pts.last);
}

/// Los medios distintos del recorrido, en orden de aparición, para la leyenda.
List<String> routeLegendModes(Iterable<RouteLegDraw> pieces) {
  final seen = <String>[];
  for (final p in pieces) {
    if (!seen.contains(p.mode)) seen.add(p.mode);
  }
  return seen;
}

/// Muestra de cómo se ve un medio en el mapa (para la leyenda): puntos, guiones o línea.
class RouteSwatch extends StatelessWidget {
  const RouteSwatch({super.key, required this.mode, this.estimated = false, this.isDark = false, this.width = 20});

  final String mode;
  final bool estimated;
  final bool isDark;
  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, 8),
      painter: _SwatchPainter(
        RouteLine([const Offset(3, 4), Offset(width - 3, 4)], routeColorOf(mode, isDark: isDark),
            mode == 'walking' ? RouteStroke.dotted : (estimated ? RouteStroke.dashed : RouteStroke.solid)),
        isDark,
      ),
    );
  }
}

class _SwatchPainter extends CustomPainter {
  _SwatchPainter(this.line, this.isDark);
  final RouteLine line;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) => paintRouteLines(canvas, [line], isDark: isDark, width: 3);

  @override
  bool shouldRepaint(covariant _SwatchPainter old) => old.line.color != line.color || old.line.stroke != line.stroke;
}
