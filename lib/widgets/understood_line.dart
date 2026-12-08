import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/colors.dart';
import 'ohtli_ui.dart';

/// Una parte de «Esto entendí»: su texto y, si se puede cambiar, qué pasa al tocarla.
/// Las zonas de la descripción para «Esto entendí» (8-dic: «Coyoacán y después San Ángel» mostraba solo la
/// primera): sin repetir, en el orden del texto y sin la del inicio o el final («regreso a Tlalpan»: ahí ya se
/// está). chips: (tipo, nombre) de cada etiqueta de la descripción.
List<String> zonasEntendidas(Iterable<(String, String?)> chips) {
  String n(String? s) => (s ?? '').trim();
  final ends = {
    for (final (k, v) in chips)
      if (k == 'origin' || k == 'destination') n(v).toLowerCase(),
  };
  return <String>{
    for (final (k, v) in chips)
      if (k == 'zone' && n(v).isNotEmpty && !ends.contains(n(v).toLowerCase())) n(v),
  }.toList();
}

/// «zona Roma», «zonas Coyoacán y San Ángel», «zonas Polanco, Chapultepec y Roma».
String textoZonas(List<String> zonas) => zonas.length < 2
    ? 'zona ${zonas.join()}'
    : 'zonas ${zonas.sublist(0, zonas.length - 1).join(', ')} y ${zonas.last}';

class UnderstoodPart {
  final String id;
  final String text;
  final String? hint;
  final VoidCallback? onTap;
  const UnderstoodPart(this.id, this.text, {this.hint, this.onTap});
}

/// «Esto entendí»: una línea con lo que se leyó de la descripción y lo que el motor llenará por su
/// cuenta («En transporte público · de 10:00 a 17:30 · zona Tlalpan»). Tocar una parte abre su
/// control. Sin partes no dibuja nada.
class UnderstoodLine extends StatelessWidget {
  final List<UnderstoodPart> parts;
  final bool showLabel;
  const UnderstoodLine({super.key, required this.parts, this.showLabel = true});

  @override
  Widget build(BuildContext context) {
    if (parts.isEmpty) return const SizedBox.shrink();
    final plain = GoogleFonts.inter(fontSize: 14.5, height: 1.5, color: OhtliColors.onyx);
    final link = plain.copyWith(
      fontWeight: FontWeight.w600,
      color: OhtliColors.accentText,
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dotted,
    );
    final canEdit = parts.any((p) => p.onTap != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showLabel) ...[
          Text('ESTO ENTENDÍ', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
          const SizedBox(height: 6),
        ],
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 2,
          children: [
            for (final (i, p) in parts.indexed) ...[
              if (i > 0) Text('  ·  ', style: plain.copyWith(color: OhtliColors.subtleText)),
              if (p.onTap == null)
                Text(p.text, key: ValueKey('understood_${p.id}'), style: plain)
              else
                Tooltip(
                  message: p.hint ?? 'Toca para cambiarlo',
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      key: ValueKey('understood_${p.id}'),
                      onTap: p.onTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                        child: Text(p.text, style: link),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
        if (canEdit) ...[
          const SizedBox(height: 4),
          Text('Lo subrayado no lo dijiste tal cual. Toca una parte para cambiarla.', style: OhtliUi.body(size: 12.5)),
        ],
      ],
    );
  }
}
