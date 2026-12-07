import 'package:flutter/material.dart';

import '../services/feedback_service.dart';
import '../theme/colors.dart';
import 'ohtli_ui.dart';

/// Cuándo se pregunta: cambia el título, no los motivos (el motor acepta los mismos en todos).
enum DiscardMoment {
  /// «Ninguna me convence» en el planificador.
  noneConvinces,

  /// Vuelve a generar con opciones en pantalla.
  regenerate,

  /// Sale del planificador sin elegir ninguna.
  leaving,

  /// Descarta las rutas desde Mis viajes > Planes.
  dashboard,
}

const Map<DiscardMoment, String> discardTitles = {
  DiscardMoment.noneConvinces: '¿Por qué no te convenció ninguna?',
  DiscardMoment.regenerate: '¿Por qué quieres otras rutas?',
  DiscardMoment.leaving: '¿Te vas sin elegir? ¿Qué faltó?',
  DiscardMoment.dashboard: '¿Por qué descartas estas rutas?',
};

/// «Volveré a decidir» al salir sin elegir: no es un motivo ni un descarte (no se manda al motor);
/// quien llama deja las rutas en Mis viajes > Planes.
const String discardDecideLater = 'volvere_a_decidir';

/// Ícono de cada motivo (FeedbackService.discardReasons).
const Map<String, IconData> _icons = {
  'no_es_lo_que_pedi': Icons.rate_review_outlined,
  'lejos': Icons.near_me_disabled_outlined,
  'caro': Icons.payments_outlined,
  'aburrido': Icons.sentiment_neutral_rounded,
  'poco_tiempo': Icons.schedule_rounded,
  'ya_lo_conozco': Icons.history_rounded,
  'horario': Icons.event_busy_outlined,
  'solo_viendo': Icons.visibility_outlined,
  'otro': Icons.more_horiz_rounded,
};

/// Pregunta de un toque al descartar las opciones: por qué no convenció ninguna. Devuelve el
/// código del motivo (FeedbackService.discardReasons) o null si la persona la omitió o la cerró.
/// Al salir ([DiscardMoment.leaving]) también puede devolver [discardDecideLater].
/// Sin respuesta no se manda motivo: «sin dato» no es «no».
///
/// Es la señal que los agentes no pueden inferir de los demás eventos. «No es lo que pedí» es la que
/// más les sirve al Curador y al Intérprete, por eso va primero.
Future<String?> askDiscardReason(BuildContext context, {DiscardMoment moment = DiscardMoment.noneConvinces}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: OhtliColors.cardBg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(OhtliUi.radiusLarge))),
    builder: (ctx) => SafeArea(
      // Con scroll: en un teléfono chico o en horizontal los nueve motivos no caben
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('UN TOQUE · OPCIONAL', style: OhtliUi.eyebrow(OhtliColors.accentText)),
              const SizedBox(height: 6),
              Text(discardTitles[moment]!, key: const ValueKey('discard_title'), style: OhtliUi.title(size: 21)),
              const SizedBox(height: 4),
              Text('Nos ayuda a proponerte mejores rutas.', style: OhtliUi.body(size: 13.5)),
              const SizedBox(height: 16),
              if (moment == DiscardMoment.leaving) ...[
                OhtliPrimaryButton(
                  key: const ValueKey('discard_decide_later'),
                  expand: true,
                  icon: Icons.bookmark_added_outlined,
                  label: 'Volveré a decidir',
                  onPressed: () => Navigator.pop(ctx, discardDecideLater),
                ),
                const SizedBox(height: 6),
                Text('Tus rutas se quedan guardadas en Mis viajes > Planes.', style: OhtliUi.body(size: 12.5)),
                const SizedBox(height: 16),
                Text('O CUÉNTANOS QUÉ FALTÓ', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in FeedbackService.discardReasons.entries)
                    OhtliChoiceChip(
                      key: ValueKey('discard_${e.key}'),
                      label: e.value,
                      icon: _icons[e.key],
                      selected: false,
                      onTap: () => Navigator.pop(ctx, e.key),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('discard_skip'),
                  onPressed: () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(foregroundColor: OhtliColors.subtleText),
                  child: const Text('Omitir'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
