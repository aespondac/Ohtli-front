import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../screens/legal/legal_content.dart' show kRouteDisclaimerShort;
import '../theme/colors.dart';
import 'ohtli_ui.dart';

/// Antes de exportar el PDF: ¿con indicaciones paso a paso en cada traslado o sin ellas?
/// Devuelve null si la persona cancela.
Future<bool?> askPdfDirections(BuildContext context, {bool print = false}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: OhtliColors.cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(print ? 'Imprimir el itinerario' : 'Descargar el PDF',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'El PDF lleva la ruta por calles en el mapa. ¿Quieres además las indicaciones paso a paso de cada traslado a pie, en bici o en auto?',
              style: GoogleFonts.inter(fontSize: 13.5, height: 1.45, color: OhtliColors.onyx),
            ),
            const SizedBox(height: 12),
            Text(kRouteDisclaimerShort, style: GoogleFonts.inter(fontSize: 12, height: 1.4, color: OhtliColors.subtleText)),
          ],
        ),
      ),
      actions: [
        OhtliSecondaryButton(label: 'Sin indicaciones', onPressed: () => Navigator.pop(ctx, false)),
        OhtliPrimaryButton(label: 'Con indicaciones', icon: Icons.turn_right_rounded, onPressed: () => Navigator.pop(ctx, true)),
      ],
    ),
  );
}
