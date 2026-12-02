import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// Aurora en la parte inferior de «Cuéntanos tu viaje»: manchas de luz con los colores de Ohtli
/// (teal, xoconostle, cempasúchil) que se mueven despacio y van cambiando de color. Con [active]
/// (leyendo la descripción o detectando etiquetas) se aviva y se mueve más rápido.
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
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: widget.active ? 1 : 0);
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
    // Más energía, más velocidad
    _phase += dt * (0.18 + 0.55 * _energy.value);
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
              painter: _AuroraPainter(phase: reduceMotion ? 0 : _phase, energy: _energy.value),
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

  static const List<Color> _palette = [
    OhtliColors.stormyTeal,
    OhtliColors.xoconostle,
    OhtliColors.cempasuchil,
    Color(0xFF3E8C95), // teal claro
    OhtliColors.accentLight,
  ];

  Color _colorAt(double t) {
    final n = _palette.length;
    final x = (t % 1.0) * n;
    final i = x.floor() % n;
    return Color.lerp(_palette[i], _palette[(i + 1) % n], x - x.floor())!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final base = 0.32 + 0.38 * energy;
    canvas.saveLayer(Offset.zero & size, Paint());
    // Cinco manchas que cruzan de lado a lado a distintas velocidades y con su propio color
    for (var k = 0; k < 5; k++) {
      final speed = 0.6 + k * 0.23;
      final x = w * (0.5 + 0.55 * math.sin(phase * speed + k * 1.7));
      final y = h * (0.95 - 0.18 * (0.5 + 0.5 * math.sin(phase * (speed + 0.4) + k)));
      final r = w * (0.28 + 0.06 * math.sin(phase * 0.8 + k * 2.1)) + h * 0.35;
      final color = _colorAt(phase * 0.05 + k / 5);
      final paint = Paint()
        ..shader = ui.Gradient.radial(
          Offset(x, y),
          r,
          [color.withValues(alpha: base * (k.isEven ? 0.9 : 0.7)), color.withValues(alpha: 0)],
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
    // Se desvanece hacia arriba
    final fade = Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.linear(Offset(0, 0), Offset(0, h), [Colors.transparent, Colors.white], [0.0, 0.75]);
    canvas.drawRect(Offset.zero & size, fade);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter old) => old.phase != phase || old.energy != energy;
}
