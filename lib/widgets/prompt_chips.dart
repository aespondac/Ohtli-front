import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/colors.dart';

/// Un dato que se detectó en la descripción del viaje y se muestra como etiqueta en el texto
/// («[📷 Museo Soumaya]», «[📅 sáb 5 dic]», «[💲 $300]»). Reemplaza a las palabras originales
/// ([text]), que se conservan para mandarlas al motor.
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

  const PromptChip({
    required this.kind,
    required this.text,
    required this.label,
    required this.icon,
    this.photoUrl,
    this.value,
    this.poiId,
    this.friendUid,
    this.warning = false,
  });

  PromptChip copyWith({bool? warning}) => PromptChip(
        kind: kind,
        text: text,
        label: label,
        icon: icon,
        photoUrl: photoUrl,
        value: value,
        poiId: poiId,
        friendUid: friendUid,
        warning: warning ?? this.warning,
      );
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
    for (final ch in text.characters) {
      if (ch == marker && i < chips.length) {
        b.write(chips[i++].text);
      } else if (ch != marker) {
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

  /// Rangos del texto plano que hoy son etiquetas.
  List<(int, int)> get chipRanges {
    final out = <(int, int)>[];
    var plainPos = 0;
    var i = 0;
    for (final unit in text.split('')) {
      if (unit == marker && i < chips.length) {
        out.add((plainPos, plainPos + chips[i].text.length));
        plainPos += chips[i++].text.length;
      } else {
        plainPos += unit.length;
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

  /// Vuelve etiquetas los tramos detectados en el texto plano. No toca la palabra que se está
  /// escribiendo (un tramo que llega hasta el cursor y que aún no era etiqueta).
  void applySpans(List<DetectedSpan> spans) {
    final plain = plainText;
    final cursorPlain = selection.isValid ? _plainOffset(selection.baseOffset) : plain.length;
    final existing = chipRanges.toSet();
    final sorted = [...spans]..sort((a, b) => a.start.compareTo(b.start));
    final b = StringBuffer();
    final newChips = <PromptChip>[];
    var pos = 0;
    int? newCursor;
    for (final sp in sorted) {
      if (sp.start < pos || sp.end > plain.length || sp.end <= sp.start) continue;
      final isChip = existing.contains((sp.start, sp.end));
      final touchesCursor = cursorPlain >= sp.start && cursorPlain <= sp.end;
      if (!isChip && touchesCursor) continue;
      if (newCursor == null && cursorPlain <= sp.start) newCursor = b.length + (cursorPlain - pos);
      b.write(plain.substring(pos, sp.start));
      if (newCursor == null && cursorPlain < sp.end) newCursor = b.length + 1;
      b.write(marker);
      newChips.add(sp.build(plain.substring(sp.start, sp.end)));
      pos = sp.end;
    }
    newCursor ??= b.length + (cursorPlain - pos).clamp(0, plain.length - pos);
    b.write(plain.substring(pos));
    final newText = b.toString();
    final same = newText == text &&
        newChips.length == chips.length &&
        List.generate(chips.length, (i) => chips[i].label == newChips[i].label && chips[i].warning == newChips[i].warning)
            .every((x) => x);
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
        children.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: PromptChipView(chip: chips[i++]),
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
class PromptChipView extends StatelessWidget {
  final PromptChip chip;
  const PromptChipView({super.key, required this.chip});

  @override
  Widget build(BuildContext context) {
    final color = chip.warning ? OhtliColors.warning : OhtliColors.accentText;
    final photo = chip.photoUrl;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Container(
        padding: EdgeInsets.fromLTRB(photo != null ? 3 : 8, 3, 10, 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: color.withValues(alpha: chip.warning ? 0.7 : 0.35)),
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
      ),
    );
  }
}
