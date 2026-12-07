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

/// «Volveré más tarde» al salir sin elegir: no es un motivo ni un descarte (no se manda al motor);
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
                  icon: Icons.arrow_back_rounded,
                  label: 'Volveré más tarde',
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

/// Lo que la persona dijo al tocar «Ninguna me convence»: un motivo de la lista (opcional) y, con
/// sus palabras, qué no le gustó (opcional).
class DiscardAnswer {
  final String? reason;
  final String? comment;
  const DiscardAnswer({this.reason, this.comment});
}

/// Tope del comentario abierto (el motor recorta al mismo largo: core/feedback.py → MAX_DISCARD_COMMENT).
const int discardCommentMax = 300;

/// «Ninguna me convence»: marca qué no gustó y, si quiere, lo cuenta con sus palabras. Devuelve
/// null si la omitió o la cerró. El comentario queda en la auditoría del viaje.
Future<DiscardAnswer?> askWhatWentWrong(BuildContext context) {
  return showModalBottomSheet<DiscardAnswer>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: OhtliColors.cardBg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(OhtliUi.radiusLarge))),
    builder: (ctx) => const _WhatWentWrongSheet(),
  );
}

class _WhatWentWrongSheet extends StatefulWidget {
  const _WhatWentWrongSheet();

  @override
  State<_WhatWentWrongSheet> createState() => _WhatWentWrongSheetState();
}

class _WhatWentWrongSheetState extends State<_WhatWentWrongSheet> {
  final _comment = TextEditingController();
  String? _reason;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _send() {
    final text = _comment.text.trim();
    Navigator.pop(context, DiscardAnswer(reason: _reason, comment: text.isEmpty ? null : text));
  }

  @override
  Widget build(BuildContext context) {
    final hasAnswer = _reason != null || _comment.text.trim().isNotEmpty;
    return SafeArea(
      child: SingleChildScrollView(
        // El teclado no tapa el campo ni los botones
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('OPCIONAL', style: OhtliUi.eyebrow(OhtliColors.accentText)),
            const SizedBox(height: 6),
            Text(discardTitles[DiscardMoment.noneConvinces]!, key: const ValueKey('discard_title'), style: OhtliUi.title(size: 21)),
            const SizedBox(height: 4),
            Text('Marca lo que no te gustó; después puedes cambiar tu descripción.', style: OhtliUi.body(size: 13.5)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in FeedbackService.discardReasons.entries)
                  OhtliChoiceChip(
                    key: ValueKey('discard_${e.key}'),
                    label: e.value,
                    icon: _icons[e.key],
                    selected: _reason == e.key,
                    onTap: () => setState(() => _reason = _reason == e.key ? null : e.key),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('discard_comment'),
              controller: _comment,
              minLines: 2,
              maxLines: 4,
              maxLength: discardCommentMax,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '¿Qué no te gustó en específico?',
                hintText: 'Muchos museos y yo quería algo al aire libre',
                alignLabelWithHint: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const ValueKey('discard_skip'),
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(foregroundColor: OhtliColors.subtleText),
                  child: const Text('Omitir'),
                ),
                const SizedBox(width: 8),
                OhtliPrimaryButton(
                  key: const ValueKey('discard_send'),
                  label: 'Enviar',
                  icon: Icons.arrow_forward_rounded,
                  onPressed: hasAnswer ? _send : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
