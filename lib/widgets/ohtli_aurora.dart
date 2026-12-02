import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Aurora en la parte inferior de «Cuéntanos tu viaje», al estilo de un horizonte que brilla:
/// manchas de luz alargadas que nacen del borde de abajo, se desplazan despacio y mezclan sus
/// colores. Predominan el teal y el xoconostle de Ohtli, con un toque de cempasúchil.
///
/// Cada tema tiene su versión: en oscuro la luz se suma (brilla sobre el fondo); en claro son
/// tonos vivos que se mezclan con «lighten» (cada canal toma el más claro), así el teal y el
/// xoconostle no se vuelven gris al cruzarse. Con [active]
/// (leyendo la descripción o detectando etiquetas) sube, se aviva y se mueve más rápido.
class OhtliAurora extends StatefulWidget {
  final bool active;
  final double height;
  const OhtliAurora({super.key, this.active = false, this.height = 260});

  @override
  State<OhtliAurora> createState() => _OhtliAuroraState();
}

class _OhtliAuroraState extends State<OhtliAurora> with TickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(seconds: 1))..repeat();
  late final AnimationController _energy =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200), value: widget.active ? 1 : 0);
  double _phase = 0;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _clock.addListener(_tick);
  }

  void _tick() {
    final now = _clock.lastElapsedDuration ?? Duration.zero;
    var dt = (now - _last).inMicroseconds / 1e6;
    if (dt < 0 || dt > 0.2) dt = 0.016;
    _last = now;
    _phase += dt * (0.22 + 0.55 * Curves.easeInOut.transform(_energy.value));
  }

  @override
  void didUpdateWidget(covariant OhtliAurora old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) {
      widget.active ? _energy.forward() : _energy.reverse();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    _energy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: Listenable.merge([_clock, _energy]),
            builder: (context, _) => CustomPaint(
              painter: _AuroraPainter(
                phase: reduceMotion ? 0 : _phase,
                energy: Curves.easeInOut.transform(_energy.value),
                dark: dark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Una mancha de luz: su color (índice en la paleta), velocidad, desfase y ancho.
class _Blob {
  final int color;
  final double speed;
  final double offset;
  final double width;
  final double height;
  const _Blob(this.color, this.speed, this.offset, this.width, this.height);
}

class _AuroraPainter extends CustomPainter {
  final double phase;
  final double energy;
  final bool dark;
  _AuroraPainter({required this.phase, required this.energy, required this.dark});

  // Oscuro: tonos saturados que se suman y brillan. Teal y xoconostle dominan; cempasúchil acentúa.
  static const List<Color> _darkPalette = [
    Color(0xFF19B8C4), // teal luminoso
    Color(0xFFD2468E), // xoconostle luminoso
    Color(0xFF138E99), // teal intenso
    Color(0xFFA8326F), // xoconostle intenso
    Color(0xFFF07A22), // cempasúchil (acento)
  ];

  // Claro: pasteles luminosos, sin grises (sobre el fondo cálido los tonos oscuros se veían sucios).
  static const List<Color> _lightPalette = [
    Color(0xFF14AEBB), // teal vivo
    Color(0xFFE0569A), // xoconostle vivo
    Color(0xFF2496A1), // teal medio
    Color(0xFFC8407F), // xoconostle medio
    Color(0xFFF58A3A), // cempasúchil (acento)
  ];

  // Cinco manchas: tres de teal, dos de xoconostle; el cempasúchil solo aparece al rotar los tonos
  static const List<_Blob> _blobs = [
    _Blob(0, 0.50, 0.0, 0.40, 0.78),
    _Blob(1, -0.38, 1.9, 0.36, 0.70),
    _Blob(2, 0.31, 3.7, 0.48, 0.60),
    _Blob(3, -0.57, 5.1, 0.30, 0.66),
    _Blob(0, 0.44, 2.6, 0.32, 0.55),
  ];

  /// Color de una mancha: rota muy despacio hacia el siguiente de la paleta (el cempasúchil entra
  /// poco: solo en la transición de la última posición).
  Color _colorOf(int index, double shift) {
    final p = dark ? _darkPalette : _lightPalette;
    // Ciclo entre los cuatro predominantes; el acento solo se asoma a mitad del ciclo
    final main = [p[0], p[1], p[2], p[3]];
    final x = ((index + shift) % 4 + 4) % 4;
    final i = x.floor();
    var c = Color.lerp(main[i], main[(i + 1) % 4], Curves.easeInOut.transform(x - i))!;
    final accent = math.max(0.0, math.sin(shift * 0.9 + index)) * 0.22;
    c = Color.lerp(c, p[4], accent)!;
    return c;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());

    final grow = 1 + 0.45 * energy;
    final strength = dark ? (0.55 + 0.3 * energy) : 1.0;
    for (var k = 0; k < _blobs.length; k++) {
      final b = _blobs[k];
      final x = w * (0.5 + 0.48 * math.sin(phase * b.speed + b.offset));
      final breathe = 1 + 0.12 * math.sin(phase * 0.9 + k * 1.3);
      final rx = w * b.width * breathe;
      final ry = h * b.height * grow;
      final color = _colorOf(b.color, phase * 0.12 + k * 0.4);
      canvas.save();
      // Centro un poco por debajo del borde: se ve la mitad de arriba, como un horizonte
      canvas.translate(x, h * 1.02);
      canvas.scale(rx / ry, 1);
      canvas.drawCircle(
        Offset.zero,
        ry,
        Paint()
          ..blendMode = dark ? BlendMode.plus : BlendMode.lighten
          ..shader = ui.Gradient.radial(Offset.zero, ry, [
            color.withValues(alpha: strength),
            color.withValues(alpha: strength * (dark ? 0.45 : 0.7)),
            color.withValues(alpha: 0),
          ], const [0.0, 0.55, 1.0])
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, dark ? 24 : 18),
      );
      // Núcleo más claro y brillante: le da profundidad y luz a cada mancha
      final core = Color.lerp(color, Colors.white, dark ? 0.35 : 0.25)!;
      canvas.drawCircle(
        Offset(0, -ry * 0.12),
        ry * (0.42 + 0.1 * energy),
        Paint()
          ..blendMode = dark ? BlendMode.plus : BlendMode.lighten
          ..shader = ui.Gradient.radial(Offset(0, -ry * 0.12), ry * (0.42 + 0.1 * energy), [
            core.withValues(alpha: dark ? 0.3 + 0.25 * energy : 0.6 + 0.3 * energy),
            core.withValues(alpha: 0),
          ])
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      );
      canvas.restore();
    }

    // Línea de horizonte: un brillo fino a lo largo del borde con los mismos tonos
    final edge = [for (var i = 0; i < 5; i++) _colorOf(i % 4, phase * 0.12 + i * 0.5)];
    canvas.drawRect(
      Rect.fromLTWH(0, h - 10, w, 10),
      Paint()
        ..blendMode = dark ? BlendMode.plus : BlendMode.lighten
        ..shader = ui.Gradient.linear(Offset(-w * 0.2 + w * 0.2 * math.sin(phase * 0.3), 0), Offset(w * 1.2, 0), [
          for (final c in edge) c.withValues(alpha: (dark ? 0.28 : 0.45) + (dark ? 0.2 : 0.3) * energy),
        ], const [0.0, 0.25, 0.5, 0.75, 1.0])
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    // Se desvanece hacia arriba
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: dark ? 0.35 : 0.5),
          Colors.white,
        ], const [0.0, 0.45, 0.8]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter old) => old.phase != phase || old.energy != energy || old.dark != dark;
}
