import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// Aurora en la parte inferior de «Cuéntanos tu viaje», al estilo de los asistentes de voz: bandas
/// de luz suaves que ondulan y van cambiando de tono con los colores predominantes de Ohtli
/// (teal tormenta y xoconostle, con destellos de sus tonos claros). Con [active] (leyendo la
/// descripción o detectando etiquetas) sube, se aviva y se mueve más rápido.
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
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: widget.active ? 1 : 0);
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
    _phase += dt * (0.35 + 0.9 * Curves.easeInOut.transform(_energy.value));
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuroraPainter extends CustomPainter {
  final double phase;
  final double energy;
  _AuroraPainter({required this.phase, required this.energy});

  // Predominantes de Ohtli: teal y xoconostle; sus tonos claros solo como luz
  static const Color _teal = OhtliColors.stormyTeal; // 2C666E
  static const Color _tealLight = Color(0xFF4FA3AC);
  static const Color _xoco = OhtliColors.xoconostle; // 6C3953
  static const Color _xocoLight = Color(0xFFB0678A);

  /// Paleta que se desliza: la banda cambia de tono poco a poco de un lado a otro.
  List<Color> _shifted(double shift, double alpha) {
    const base = [_teal, _xoco, _tealLight, _xoco, _teal, _xocoLight, _teal];
    return [
      for (var i = 0; i < base.length; i++)
        Color.lerp(base[i], base[(i + 1) % base.length], (shift % 1.0))!.withValues(alpha: alpha),
    ];
  }

  Path _ribbon(Size size, double baseY, double amp, double freq, double speed, double offset) {
    final w = size.width;
    final h = size.height;
    final path = Path()..moveTo(0, h);
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final x = w * i / steps;
      final u = i / steps;
      final y = h * (baseY
          - amp * math.sin(u * math.pi * 2 * freq + phase * speed + offset)
          - amp * 0.45 * math.sin(u * math.pi * 2 * (freq * 2.3) - phase * speed * 1.4 + offset * 2));
      path.lineTo(x, y);
    }
    path
      ..lineTo(w, h)
      ..close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());

    // Resplandor de fondo pegado al borde inferior
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, h), Offset(0, h * 0.2), [
          _teal.withValues(alpha: 0.55 + 0.25 * energy),
          _teal.withValues(alpha: 0),
        ]),
    );

    // Tres bandas que ondulan con su propia velocidad; con energía suben y se separan más
    final lift = 0.10 * energy;
    final bands = [
      (base: 0.62 - lift, amp: 0.07 + 0.05 * energy, freq: 0.9, speed: 0.8, off: 0.0, alpha: 0.55, blur: 38.0),
      (base: 0.70 - lift, amp: 0.06 + 0.05 * energy, freq: 1.3, speed: -1.1, off: 2.1, alpha: 0.50, blur: 30.0),
      (base: 0.80 - lift * 0.6, amp: 0.05 + 0.03 * energy, freq: 1.7, speed: 1.5, off: 4.2, alpha: 0.65, blur: 22.0),
    ];
    for (var k = 0; k < bands.length; k++) {
      final b = bands[k];
      final shift = phase * 0.06 + k * 0.33;
      final slide = (phase * 0.08 * (k.isEven ? 1 : -1)) % 1.0;
      final colors = _shifted(shift, (b.alpha + 0.2 * energy).clamp(0.0, 1.0));
      final stops = [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)];
      canvas.drawPath(
        _ribbon(size, b.base, b.amp, b.freq, b.speed, b.off),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(-w * slide, 0),
            Offset(w * (2 - slide), 0),
            colors,
            stops,
            TileMode.mirror,
          )
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, b.blur),
      );
    }

    // Brillo fino en la cresta (más visible con energía)
    if (energy > 0.01) {
      canvas.drawPath(
        _ribbon(size, 0.62 - lift, 0.07 + 0.05 * energy, 0.9, 0.8, 0.0),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..shader = ui.Gradient.linear(Offset.zero, Offset(w, 0), _shifted(phase * 0.1, 0.5 * energy),
              [for (var i = 0; i < 7; i++) i / 6])
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }

    // Se desvanece hacia arriba
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [Colors.transparent, Colors.white], [0.0, 0.55]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter old) => old.phase != phase || old.energy != energy;
}
