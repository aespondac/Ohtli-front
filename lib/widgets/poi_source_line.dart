import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;

import '../models/poi_model.dart';
import '../theme/colors.dart';

/// Cita de la descripción de un lugar: fuente, licencia y enlace, cada uno solo cuando viene.
/// Los textos de Wikipedia (CC BY-SA 4.0) y OpenStreetMap (ODbL) piden atribución con enlace y
/// licencia. Sin cita que mostrar no ocupa espacio.
///
/// Se usa en la ficha del lugar y en la parada del planificador, para que digan lo mismo.
class PoiSourceLine extends StatelessWidget {
  final PoiSourcedText about;

  /// Tamaño de letra (la parada es más compacta que la ficha).
  final double fontSize;

  /// Mostrar «Resumen editorial» cuando el texto no tiene fuente registrada (la ficha lo dice; la
  /// parada, no).
  final bool showEditorial;

  /// Abre el enlace; por omisión, en otra pestaña del navegador.
  final void Function(String url)? onOpen;

  const PoiSourceLine({super.key, required this.about, this.fontSize = 12, this.showEditorial = true, this.onOpen});

  static void _openInBrowser(String url) {
    if (kIsWeb) web.window.open(url, '_blank', 'noopener');
  }

  @override
  Widget build(BuildContext context) {
    final text = about.attribution;
    final isEditorial = about.source.isEmpty;
    if (text.isEmpty || (isEditorial && !showEditorial)) return const SizedBox.shrink();
    final link = isEditorial ? '' : about.safeUrl;
    final style = GoogleFonts.inter(fontSize: fontSize, color: OhtliColors.subtleText, height: 1.4);
    return Wrap(
      key: const ValueKey('poi_source_line'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 2,
      children: [
        Icon(Icons.menu_book_rounded, size: fontSize + 2, color: OhtliColors.subtleText),
        Text(text, style: style),
        if (link.isNotEmpty)
          Semantics(
            link: true,
            child: InkWell(
              key: const ValueKey('poi_source_link'),
              onTap: () => (onOpen ?? _openInBrowser)(link),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Ver la fuente',
                        style: style.copyWith(
                            color: OhtliColors.stormyTeal, fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
                    const SizedBox(width: 2),
                    Icon(Icons.open_in_new_rounded, size: fontSize + 1, color: OhtliColors.stormyTeal),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
