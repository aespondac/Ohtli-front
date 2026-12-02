import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/colors.dart';

/// Un dato que se detectó en la descripción del viaje (o que la persona agregó con un botón) y se
/// muestra como etiqueta en el texto («[📷 Museo Soumaya]», «[📅 sáb 5 dic]», «[💲 $300]»).
/// Reemplaza a las palabras originales ([text]), que se conservan para mandarlas al motor.
class PromptChip {
  /// place, place_not_found, origin, destination, budget, places_count, saving, date, schedule,
  /// transport, round_trip, companions, friend, surprise
  final String kind;
  final String text;
  final String label;
  final IconData icon;
  final String? photoUrl;
  final dynamic value;
  final String? poiId;
  final String? friendUid;

  /// Hay un conflicto con esta etiqueta (lugar no encontrado, presupuesto negativo, sorpresa no posible…)
  final bool warning;

  /// La agregó la persona con un botón: se conserva aunque la detección no la reconozca, y sus
  /// datos ([data]: coordenadas, fecha, horario…) mandan sobre lo que se lea del texto.
  final bool pinned;
  final Map<String, dynamic>? data;

  /// Cuándo apareció: la animación de entrada solo corre la primera vez.
  final DateTime createdAt;

  PromptChip({
    required this.kind,
    required this.text,
    required this.label,
    required this.icon,
    this.photoUrl,
    this.value,
    this.poiId,
    this.friendUid,
    this.warning = false,
    this.pinned = false,
    this.data,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool sameAs(PromptChip o) => kind == o.kind && label == o.label && warning == o.warning && photoUrl == o.photoUrl;
}

/// Un tramo del texto plano que debe volverse etiqueta.
class DetectedSpan {
  final int start;
  final int end;
  final PromptChip Function(String text) build;
  const DetectedSpan(this.start, this.end, this.build);
}

/// Controlador del campo «Cuéntanos tu viaje»: cada etiqueta ocupa un solo carácter
/// ([marker]) en el texto del campo y se dibuja como un chip. Borrar ese carácter quita la
/// etiqueta (y sus palabras). [plainText] es el texto con las palabras originales.
class PromptChipController extends TextEditingController {
  static const String marker = '￼';
  final List<PromptChip> chips = [];

  PromptChipController({super.text});

  /// Texto con las palabras originales en lugar de las etiquetas.
  String get plainText {
    final b = StringBuffer();
    var i = 0;
    for (var k = 0; k < text.length; k++) {
      final ch = text[k];
      if (ch == marker) {
        if (i < chips.length) b.write(chips[i++].text);
      } else {
        b.write(ch);
      }
    }
    return b.toString();
  }

  /// Reemplaza todo el contenido por texto plano (sin etiquetas).
  void setPlain(String value) {
    chips.clear();
    super.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
  }

  /// Rangos del texto plano que hoy son etiquetas, en orden.
  List<(int, int)> get chipRanges {
    final out = <(int, int)>[];
    var plainPos = 0;
    var i = 0;
    for (var k = 0; k < text.length; k++) {
      if (text[k] == marker && i < chips.length) {
        out.add((plainPos, plainPos + chips[i].text.length));
        plainPos += chips[i++].text.length;
      } else {
        plainPos += 1;
      }
    }
    return out;
  }

  int _plainOffset(int offset) {
    var plain = 0;
    var i = 0;
    for (var k = 0; k < offset && k < text.length; k++) {
      if (text[k] == marker && i < chips.length) {
        plain += chips[i++].text.length;
      } else {
        plain += 1;
      }
    }
    return plain;
  }

  /// Inserta una etiqueta (de un botón) donde está el cursor, con espacios alrededor.
  void insertChip(PromptChip chip) {
    final t = text;
    final at = selection.isValid ? selection.baseOffset.clamp(0, t.length) : t.length;
    final before = t.substring(0, at);
    final after = t.substring(at);
    final chipsBefore = marker.allMatches(before).length;
    final pre = before.isEmpty || before.endsWith(' ') ? '' : ' ';
    final post = after.startsWith(' ') ? '' : ' ';
    chips.insert(chipsBefore, chip);
    final newText = '$before$pre$marker$post$after';
    super.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: before.length + pre.length + 1 + post.length),
    );
  }

  /// Cambia la etiqueta [index] por otra con las mismas palabras (p. ej. ya con coordenadas).
  void replaceChip(int index, PromptChip chip) {
    if (index < 0 || index >= chips.length) return;
    chips[index] = chip;
    notifyListeners();
  }

  /// Quita la etiqueta [index] (y sus palabras).
  void removeChipAt(int index) {
    var seen = -1;
    for (var k = 0; k < text.length; k++) {
      if (text[k] == marker && ++seen == index) {
        chips.removeAt(index);
        final newText = text.substring(0, k) + text.substring(k + 1);
        super.value = TextEditingValue(text: newText, selection: TextSelection.collapsed(offset: k));
        return;
      }
    }
  }

  /// Vuelve etiquetas los tramos detectados en el texto plano.
  /// - Las etiquetas fijas (de botones) se conservan y ganan cualquier traslape.
  /// - No toca la palabra que se está escribiendo (un tramo que llega hasta el cursor y que aún no
  ///   era etiqueta).
  /// - Una etiqueta que ya existía con el mismo dato conserva su objeto (y no repite la animación).
  void applySpans(List<DetectedSpan> spans) {
    final plain = plainText;
    final cursorPlain = selection.isValid ? _plainOffset(selection.baseOffset) : plain.length;
    final ranges = chipRanges;
    final existing = <(int, int), PromptChip>{for (var i = 0; i < ranges.length; i++) ranges[i]: chips[i]};
    final pinned = [
      for (var i = 0; i < ranges.length; i++)
        if (chips[i].pinned) DetectedSpan(ranges[i].$1, ranges[i].$2, (_) => chips[i]),
    ];
    final all = [
      ...pinned,
      for (final sp in spans)
        if (pinned.every((p) => sp.end <= p.start || sp.start >= p.end)) sp,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final b = StringBuffer();
    final newChips = <PromptChip>[];
    var pos = 0;
    int? newCursor;
    for (final sp in all) {
      if (sp.start < pos || sp.end > plain.length || sp.end <= sp.start) continue;
      final old = existing[(sp.start, sp.end)];
      final touchesCursor = cursorPlain >= sp.start && cursorPlain <= sp.end;
      if (old == null && touchesCursor) continue;
      if (newCursor == null && cursorPlain <= sp.start) newCursor = b.length + (cursorPlain - pos);
      b.write(plain.substring(pos, sp.start));
      if (newCursor == null && cursorPlain < sp.end) newCursor = b.length + 1;
      b.write(marker);
      final built = sp.build(plain.substring(sp.start, sp.end));
      newChips.add(old != null && (old.pinned || old.sameAs(built)) ? old : built);
      pos = sp.end;
    }
    newCursor ??= b.length + (cursorPlain - pos).clamp(0, plain.length - pos);
    b.write(plain.substring(pos));
    final newText = b.toString();
    final same = newText == text &&
        newChips.length == chips.length &&
        List.generate(chips.length, (i) => identical(chips[i], newChips[i])).every((x) => x);
    if (same) return;
    chips
      ..clear()
      ..addAll(newChips);
    super.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newCursor.clamp(0, newText.length)),
    );
  }

  /// Al editar: las etiquetas cuyo carácter se borró se van; las demás se conservan en orden.
  @override
  set value(TextEditingValue newValue) {
    final old = text;
    var t = newValue.text;
    if (t != old) {
      var p = 0;
      while (p < old.length && p < t.length && old[p] == t[p]) {
        p++;
      }
      var q = 0;
      while (q < old.length - p && q < t.length - p && old[old.length - 1 - q] == t[t.length - 1 - q]) {
        q++;
      }
      final before = marker.allMatches(old.substring(0, p)).length;
      final removed = marker.allMatches(old.substring(p, old.length - q)).length;
      // Un marcador pegado desde otro lado no es una etiqueta
      final inserted = t.substring(p, t.length - q);
      if (inserted.contains(marker)) {
        final clean = inserted.replaceAll(marker, '');
        t = t.substring(0, p) + clean + t.substring(t.length - q);
        final off = (newValue.selection.baseOffset - (inserted.length - clean.length)).clamp(0, t.length);
        newValue = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: off));
      }
      if (removed > 0 && before + removed <= chips.length) {
        chips.removeRange(before, before + removed);
      }
    }
    super.value = newValue;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (chips.isEmpty || !text.contains(marker)) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final children = <InlineSpan>[];
    final buf = StringBuffer();
    var i = 0;
    for (var k = 0; k < text.length; k++) {
      final ch = text[k];
      if (ch == marker && i < chips.length) {
        if (buf.isNotEmpty) {
          children.add(TextSpan(text: buf.toString()));
          buf.clear();
        }
        final chip = chips[i++];
        children.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: PromptChipView(key: ObjectKey(chip), chip: chip),
        ));
      } else {
        buf.write(ch);
      }
    }
    if (buf.isNotEmpty) children.add(TextSpan(text: buf.toString()));
    return TextSpan(style: style, children: children);
  }
}

/// Etiqueta redonda: foto (lugar, amigo) o icono (fecha, presupuesto, horario…).
/// Al aparecer, crece desde las palabras y pasa un brillo con los colores de Ohtli.
class PromptChipView extends StatefulWidget {
  final PromptChip chip;
  const PromptChipView({super.key, required this.chip});

  static const Duration entrance = Duration(milliseconds: 900);

  @override
  State<PromptChipView> createState() => _PromptChipViewState();
}

class _PromptChipViewState extends State<PromptChipView> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: PromptChipView.entrance);

  @override
  void initState() {
    super.initState();
    final age = DateTime.now().difference(widget.chip.createdAt);
    if (age >= PromptChipView.entrance) {
      _c.value = 1;
    } else {
      _c.forward(from: age.inMilliseconds / PromptChipView.entrance.inMilliseconds);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chip = widget.chip;
    final color = chip.warning ? OhtliColors.warning : OhtliColors.accentText;
    final photo = chip.photoUrl;
    final body = Container(
      padding: EdgeInsets.fromLTRB(photo != null ? 3 : 8, 3, 10, 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: chip.warning ? 0.7 : (chip.pinned ? 0.6 : 0.35))),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (photo != null)
            CircleAvatar(radius: 10, backgroundImage: NetworkImage(photo), backgroundColor: color.withValues(alpha: 0.2))
          else
            Icon(chip.warning ? Icons.warning_amber_rounded : chip.icon, size: 15, color: color),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(
              chip.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: color, height: 1.2),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: AnimatedBuilder(
        animation: _c,
        child: body,
        builder: (context, child) {
          final t = _c.value;
          if (t >= 1) return child!;
          // Crece y aparece (0–45 %) y luego pasa un brillo de lado a lado (30–100 %)
          final grow = Curves.easeOutBack.transform((t / 0.45).clamp(0.0, 1.0));
          final fade = Curves.easeOut.transform((t / 0.35).clamp(0.0, 1.0));
          final sweep = ((t - 0.3) / 0.7).clamp(0.0, 1.0);
          return Opacity(
            opacity: fade,
            child: Transform.scale(
              scale: 0.7 + 0.3 * grow,
              child: ShaderMask(
                blendMode: BlendMode.srcATop,
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment(-1.6 + 3.2 * sweep, 0),
                  end: Alignment(-0.6 + 3.2 * sweep, 0),
                  colors: [
                    Colors.transparent,
                    OhtliColors.cempasuchil.withValues(alpha: 0.35 * (1 - sweep)),
                    OhtliColors.xoconostle.withValues(alpha: 0.35 * (1 - sweep)),
                    Colors.transparent,
                  ],
                  stops: const [0, 0.4, 0.6, 1],
                ).createShader(rect),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}
