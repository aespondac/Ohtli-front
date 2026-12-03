import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/colors.dart';
import 'prompt_chips.dart';

/// Etiqueta de la caja de «Cuéntanos tu viaje» que viaja de Explorar al planificador (Hero).
const String kPromptHeroTag = 'ohtli-prompt-box';

/// Decoración de la caja: la misma en Explorar y en el planificador, para que el paso de una a
/// otra sea un solo objeto que se mueve y crece.
BoxDecoration promptBoxDecoration() => BoxDecoration(
      color: OhtliColors.cardBg,
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: OhtliColors.stormyTeal.withValues(alpha: 0.22)),
      boxShadow: [
        BoxShadow(color: OhtliColors.stormyTeal.withValues(alpha: 0.10), blurRadius: 28, offset: const Offset(0, 10)),
        BoxShadow(color: OhtliColors.xoconostle.withValues(alpha: 0.06), blurRadius: 40, offset: const Offset(0, 16)),
      ],
    );

/// Lo que se ve de la caja mientras vuela entre Explorar y el planificador: el marco solo, sin
/// texto (el texto de cada lado aparece y desaparece con su página), así no hay saltos de letra.
Widget promptHeroShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext fromContext,
  BuildContext toContext,
) {
  return Material(
    type: MaterialType.transparency,
    child: DecoratedBox(
      decoration: promptBoxDecoration(),
      child: Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: OhtliColors.stormyTeal),
            child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 24),
          ),
        ),
      ),
    ),
  );
}

/// Un tramo de un ejemplo: texto suelto o una etiqueta (se escribe y, al terminar, se convierte).
class _Seg {
  final String text;
  final PromptChip Function()? chip;
  const _Seg(this.text, [this.chip]);
}

PromptChip _c(String kind, String text, String label, IconData icon) =>
    PromptChip(kind: kind, text: text, label: label, icon: icon);

/// Ejemplos de viajes que se escriben solos en Explorar; las etiquetas son las mismas que
/// detecta el planificador.
final List<List<_Seg>> _examples = [
  [
    const _Seg('Salgo de '),
    _Seg('la Roma', () => _c('origin', 'la Roma', 'Inicio · Roma', Icons.trip_origin_rounded)),
    const _Seg(' '),
    _Seg('el sábado', () => _c('date', 'el sábado', 'Sábado', Icons.event_rounded)),
    const _Seg(' y quiero ir al '),
    _Seg('Museo Soumaya', () => _c('place', 'Museo Soumaya', 'Museo Soumaya', Icons.place_rounded)),
    const _Seg(' '),
    _Seg('en metro', () => _c('transport', 'en metro', 'Metro / Metrobús', Icons.subway_rounded)),
    const _Seg(', '),
    _Seg('con 400 pesos', () => _c('budget', 'con 400 pesos', r'$400', Icons.payments_outlined)),
  ],
  [
    const _Seg('Un domingo '),
    _Seg('en bici', () => _c('transport', 'en bici', 'Bici / Ecobici', Icons.pedal_bike_rounded)),
    const _Seg(' por '),
    _Seg('Coyoacán', () => _c('zone', 'Coyoacán', 'Zona · Coyoacán', Icons.explore_rounded)),
    const _Seg(': la '),
    _Seg('Casa Azul', () => _c('place', 'Casa Azul', 'Museo Frida Kahlo', Icons.place_rounded)),
    const _Seg(', un mercado y un helado, '),
    _Seg('gastando poco', () => _c('saving', 'gastando poco', 'Modo ahorro', Icons.savings_outlined)),
  ],
  [
    _Seg('Mañana', () => _c('date', 'Mañana', 'Mañana', Icons.event_rounded)),
    const _Seg(' con mis amigos, '),
    _Seg('4 lugares', () => _c('places_count', '4 lugares', '4 lugares', Icons.place_outlined)),
    const _Seg(' por el '),
    _Seg('Centro', () => _c('zone', 'Centro', 'Zona · Centro Histórico', Icons.explore_rounded)),
    const _Seg(', '),
    _Seg('de 11 a 7', () => _c('schedule', 'de 11 a 7', '11:00 a 19:00', Icons.schedule_rounded)),
    const _Seg(', '),
    _Seg('caminando', () => _c('transport', 'caminando', 'A pie', Icons.directions_walk_rounded)),
  ],
  [
    const _Seg('El viernes en la noche quiero escuchar jazz en '),
    _Seg('la colonia Doctores', () => _c('zone', 'la colonia Doctores', 'Zona · Doctores', Icons.explore_rounded)),
    const _Seg(', '),
    _Seg('sin antros', () => _c('avoid', 'sin antros', 'Sin antros', Icons.block_rounded)),
    const _Seg(' y '),
    _Seg('con calma', () => _c('pace', 'con calma', 'Ritmo relajado', Icons.speed_rounded)),
  ],
  [
    const _Seg('Paseo '),
    _Seg('con niños', () => _c('kids', 'con niños', 'Van niños', Icons.child_care_rounded)),
    const _Seg(' al '),
    _Seg('Papalote', () => _c('place', 'Papalote', 'Papalote Museo del Niño', Icons.place_rounded)),
    const _Seg(' y a comer cerca, '),
    _Seg('ida y vuelta', () => _c('round_trip', 'ida y vuelta', 'Ida y vuelta', Icons.sync_rounded)),
    const _Seg(' '),
    _Seg('en auto', () => _c('transport', 'en auto', 'Auto propio', Icons.directions_car_rounded)),
  ],
  [
    const _Seg('Quiero recorrer '),
    _Seg('el CP 06700', () => _c('zone', 'el CP 06700', 'Zona · CP 06700', Icons.explore_rounded)),
    const _Seg(' '),
    _Seg('el 14 de febrero', () => _c('date', 'el 14 de febrero', 'Dom 14 feb', Icons.event_rounded)),
    const _Seg(': cena, un bar con terraza y '),
    _Seg('3 lugares', () => _c('places_count', '3 lugares', '3 lugares', Icons.place_outlined)),
  ],
];

/// Un tramo ya escrito: texto o etiqueta convertida.
class _Piece {
  String text;
  PromptChip? chip;
  _Piece(this.text);
}

/// Caja de Explorar: escribe sola, en bucle, ejemplos de viajes; las etiquetas aparecen al
/// completarse su frase (con la misma animación que en el planificador) y al final se borra
/// todo para escribir el siguiente. Al tocarla se abre el planificador ([onTap]).
class PromptTypewriter extends StatefulWidget {
  final VoidCallback onTap;
  final bool compact;
  const PromptTypewriter({super.key, required this.onTap, this.compact = false});

  @override
  State<PromptTypewriter> createState() => _PromptTypewriterState();
}

class _PromptTypewriterState extends State<PromptTypewriter> {
  final _rand = math.Random(7);
  Timer? _timer;
  int _example = 0;
  int _seg = 0;
  int _char = 0;
  bool _deleting = false;
  final List<_Piece> _pieces = [];
  bool _hover = false;
  bool _cursorOn = true;
  Timer? _cursorTimer;

  @override
  void initState() {
    super.initState();
    final reduce = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (reduce) {
      // Sin animaciones: el primer ejemplo completo, ya con sus etiquetas
      for (final s in _examples[0]) {
        _pieces.add(_Piece(s.text)..chip = s.chip?.call());
      }
      return;
    }
    _cursorTimer = Timer.periodic(const Duration(milliseconds: 530), (_) {
      if (mounted) setState(() => _cursorOn = !_cursorOn);
    });
    _schedule(const Duration(milliseconds: 600));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cursorTimer?.cancel();
    super.dispose();
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _step);
  }

  void _step() {
    if (!mounted) return;
    final ex = _examples[_example];
    if (!_deleting) {
      if (_seg >= ex.length) {
        // Terminó: se queda un momento para leerlo y se borra
        _deleting = true;
        _schedule(const Duration(milliseconds: 2600));
        return;
      }
      final s = ex[_seg];
      if (_char == 0) _pieces.add(_Piece(''));
      final piece = _pieces.last;
      piece.text = s.text.substring(0, _char + 1);
      _char++;
      _cursorOn = true;
      if (_char >= s.text.length) {
        _seg++;
        _char = 0;
        if (s.chip != null) {
          // La frase completa se vuelve etiqueta tras una pausa breve (como la detección real)
          setState(() {});
          _timer = Timer(const Duration(milliseconds: 260), () {
            if (!mounted) return;
            setState(() => piece.chip = s.chip!());
            _schedule(const Duration(milliseconds: 380));
          });
          return;
        }
      }
      setState(() {});
      final ch = s.text[math.max(0, _char - 1)];
      _schedule(Duration(milliseconds: (ch == ' ' || ch == ',') ? 70 + _rand.nextInt(60) : 34 + _rand.nextInt(42)));
      return;
    }
    // Borrando: letra por letra; una etiqueta se va completa
    if (_pieces.isEmpty) {
      _deleting = false;
      _seg = 0;
      _char = 0;
      _example = (_example + 1) % _examples.length;
      _schedule(const Duration(milliseconds: 500));
      return;
    }
    final last = _pieces.last;
    setState(() {
      if (last.chip != null || last.text.length <= 1) {
        _pieces.removeLast();
      } else {
        last.text = last.text.substring(0, last.text.length - 1);
      }
      _cursorOn = true;
    });
    _schedule(Duration(milliseconds: last.chip != null ? 140 : 14));
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = GoogleFonts.inter(fontSize: widget.compact ? 15 : 17, color: OhtliColors.onyx, height: 1.9);
    final spans = <InlineSpan>[
      for (final p in _pieces)
        if (p.chip != null)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: PromptChipView(key: ObjectKey(p.chip), chip: p.chip!, textStyle: textStyle),
          )
        else
          TextSpan(text: p.text),
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: _cursorOn ? 1 : 0,
          child: Container(width: 2, height: textStyle.fontSize! * 1.25, color: OhtliColors.stormyTeal),
        ),
      ),
    ];
    return Semantics(
      button: true,
      label: 'Cuéntanos tu viaje: abre el planificador',
      child: MouseRegion(
        cursor: SystemMouseCursors.text,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Hero(
            tag: kPromptHeroTag,
            flightShuttleBuilder: promptHeroShuttle,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              decoration: promptBoxDecoration().copyWith(
                border: Border.all(color: OhtliColors.stormyTeal.withValues(alpha: _hover ? 0.5 : 0.22), width: _hover ? 1.4 : 1),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(22, widget.compact ? 16 : 20, 22, 4),
                      child: SizedBox(
                        // Alto fijo para dos o tres renglones: la caja no crece ni brinca al escribir
                        height: textStyle.fontSize! * 1.9 * (widget.compact ? 3 : 2),
                        child: Text.rich(TextSpan(style: textStyle, children: spans), maxLines: widget.compact ? 3 : 2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 10, 10),
                      child: Row(
                        children: [
                          Icon(Icons.auto_awesome_rounded, size: 16, color: OhtliColors.accentText),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Cuéntanos tu viaje y armamos tres rutas con IA',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.subtleText),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            width: 48,
                            height: 48,
                            decoration: const BoxDecoration(shape: BoxShape.circle, color: OhtliColors.stormyTeal),
                            child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 24),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
