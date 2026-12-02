import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/feedback_service.dart';
import '../theme/colors.dart';

/// Pregunta de un toque al descartar las opciones: por qué no convenció ninguna. Devuelve el
/// código del motivo (FeedbackService.discardReasons) o null si la persona la cerró sin responder.
/// Es la señal que el Agente Crítico no podía inferir de los demás eventos.
Future<String?> askDiscardReason(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    backgroundColor: OhtliColors.cardBg,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('¿Por qué no te convenció ninguna?',
                style: GoogleFonts.outfit(fontSize: 19, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
            const SizedBox(height: 4),
            Text('Un toque nos ayuda a proponerte mejores rutas. Es opcional.',
                style: GoogleFonts.inter(fontSize: 13, color: OhtliColors.subtleText)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in FeedbackService.discardReasons.entries)
                  ActionChip(
                    key: ValueKey('discard_${e.key}'),
                    label: Text(e.value, style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                    backgroundColor: OhtliColors.innerCardBg,
                    side: BorderSide(color: OhtliColors.cardBorder),
                    onPressed: () => Navigator.pop(ctx, e.key),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Omitir')),
            ),
          ],
        ),
      ),
    ),
  );
}
