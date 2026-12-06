import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/trip_intent_service.dart';
import '../theme/colors.dart';
import '../utils/mood_tags.dart';
import 'ohtli_ui.dart';

/// Controles que «Completa tu plan» sabe abrir desde una pregunta de la lectura: el medio, el horario
/// o la descripción (text: vuelve a escribirla y se lee de nuevo).
const Set<String> kQuestionEditors = {'transport_mode', 'schedule', 'text'};

/// Si la vista sabe aplicar [o]: ida y vuelta (`round_trip`, con `destination` en null para quitar
/// el final), quitar una etiqueta del catálogo, abrir un control de [kQuestionEditors] o nada
/// («Dejarlo así», «Así está bien»).
bool questionOptionApplies(IntentQuestionOption o, {Map<String, List<String>> tags = kMoodTagKeywords}) {
  final f = o.fields;
  if (f != null &&
      !(f['round_trip'] is bool &&
          f.keys.every((k) => k == 'round_trip' || k == 'destination') &&
          f['destination'] == null)) {
    return false;
  }
  if (o.removeInterest != null && !tags.containsKey(o.removeInterest)) return false;
  if (o.edit != null && !kQuestionEditors.contains(o.edit)) return false;
  return true;
}

/// Las preguntas que se pueden mostrar, con solo las opciones que se saben aplicar. La que se queda
/// sin opciones se omite: se tiene que poder contestar.
List<IntentQuestion> usableQuestions(Iterable<IntentQuestion> questions,
    {Map<String, List<String>> tags = kMoodTagKeywords}) {
  return [
    for (final q in questions)
      if (q.options.any((o) => questionOptionApplies(o, tags: tags)))
        q.withOptions([for (final o in q.options) if (questionOptionApplies(o, tags: tags)) o]),
  ];
}

/// Si [text] (el que se leyó) sigue diciendo la mención de [q] en su tramo, como con «¿Te refieres a
/// X?». Si ya no lo dice, la pregunta caducó. Sin mención o sin tramo, sigue en pie.
bool questionStillApplies(IntentQuestion q, String text) {
  final m = q.mention, a = q.start, b = q.end;
  if (m == null || a == null || b == null) return true;
  if (a < 0 || a >= b || b > text.length) return false;
  return foldEs(text.substring(a, b)).trim() == foldEs(m).trim();
}

/// Preguntas de la lectura en «Completa tu plan», con el mismo aspecto que «¿Te refieres a X?». Cada
/// una se contesta antes de calcular.
class ReadingQuestionsList extends StatelessWidget {
  final List<IntentQuestion> questions;

  /// Id de la pregunta → índice de la opción elegida.
  final Map<String, int> answers;
  final void Function(IntentQuestion question, int option) onAnswer;

  const ReadingQuestionsList({super.key, required this.questions, required this.answers, required this.onAnswer});

  static IconData iconFor(IntentQuestionOption o) {
    final roundTrip = o.fields?['round_trip'];
    if (roundTrip == true) return Icons.sync_alt_rounded;
    if (roundTrip == false) return Icons.flag_outlined;
    if (o.removeInterest != null) return Icons.remove_circle_outline_rounded;
    if (o.edit == 'transport_mode') return Icons.directions_transit_outlined;
    if (o.edit == 'schedule') return Icons.schedule_rounded;
    if (o.edit == 'text') return Icons.edit_outlined;
    return Icons.check_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, q) in questions.indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          OhtliSurface(
            key: ValueKey('reading_question_${q.id}'),
            radius: 18,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((q.mention ?? '').trim().isNotEmpty) ...[
                  Text('Escribiste «${q.mention!.trim()}».', style: OhtliUi.body(size: 13)),
                  const SizedBox(height: 2),
                ],
                Text(q.message,
                    style: GoogleFonts.outfit(
                        fontSize: 16.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx, height: 1.3)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (k, o) in q.options.indexed)
                      OhtliChoiceChip(
                        key: ValueKey('reading_question_${q.id}_$k'),
                        label: o.label,
                        icon: iconFor(o),
                        selected: answers[q.id] == k,
                        onTap: () => onAnswer(q, k),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
