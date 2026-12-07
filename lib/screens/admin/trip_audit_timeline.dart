import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/colors.dart';

/// Cronología de un viaje: qué pasó, en qué orden, quién lo decidió y qué se dijeron los agentes.
/// Dibuja lo que arma el motor en `timeline` (core/cronologia.py): etapas con su duración y pasos
/// con agente, tipo (decisión, mensaje, entrega…), tono y evidencia.

bool get _dark => OhtliSettings.instance.isDarkMode;

Color _mode(Color c) => _dark ? Color.lerp(c, Colors.white, 0.42)! : c;

/// Un color por agente. Sin verde, naranja ni rojo: esos quedan para el tono (bien, aviso, mal).
Color auditAgentColor(String? agent) => _mode(switch (agent) {
  'interprete' => const Color(0xFF7A5AA6),
  'comparador' => const Color(0xFF2C7F8C),
  'generador' => const Color(0xFF3B6FB5),
  'evaluador' => const Color(0xFFB0487A),
  'juez' => const Color(0xFFB0487A),
  'recomendador' => const Color(0xFF8A6A4F),
  'recolector' => const Color(0xFF4F7F86),
  'critico' => const Color(0xFF5B5F97),
  'persona' => const Color(0xFF3A3340),
  _ => const Color(0xFF64748B), // orquestador y lo demás
});

/// La etapa se pinta con el color del agente que la lleva.
Color auditStageColor(String? stage) => switch (stage) {
  'pedido' || 'persona' => auditAgentColor('persona'),
  'filtro' => auditAgentColor('orquestador'),
  _ => auditAgentColor(stage),
};

Color auditToneColor(String? tone) => switch (tone) {
  'ok' => _dark ? const Color(0xFF6FCF97) : const Color(0xFF2E7D4F),
  'aviso' => OhtliColors.warningText,
  'mal' => _dark ? const Color(0xFFF2867E) : const Color(0xFFB3261E),
  _ => OhtliColors.subtleText,
};

const _agentNames = {
  'persona': 'Persona',
  'orquestador': 'Orquestador',
  'interprete': 'Intérprete',
  'comparador': 'Comparador',
  'generador': 'Generador',
  'evaluador': 'Evaluador',
  'recomendador': 'Recomendador',
  'recolector': 'Recolector',
  'critico': 'Crítico',
  'juez': 'Juez semántico',
  'persona_admin': 'Administrador',
};

String auditAgentName(String? a) => _agentNames[a] ?? (a ?? '?');

const _typeLabels = {
  'hecho': 'hecho',
  'decision': 'decisión',
  'mensaje': 'mensaje',
  'entrega': 'entrega',
  'resultado': 'resultado',
  'problema': 'problema',
  'persona': 'acción',
};

IconData _typeIcon(String? t) => switch (t) {
  'decision' => Icons.alt_route_rounded,
  'mensaje' => Icons.forum_outlined,
  'entrega' => Icons.arrow_forward_rounded,
  'resultado' => Icons.flag_outlined,
  'problema' => Icons.error_outline_rounded,
  'persona' => Icons.person_outline_rounded,
  _ => Icons.circle,
};

/// «23.9 s», «850 ms», «2 min 05 s».
String auditDuration(num? ms) {
  if (ms == null) return '—';
  if (ms < 1000) return '${ms.round()} ms';
  final s = ms / 1000;
  if (s < 60) return '${s.toStringAsFixed(1)} s';
  final m = s ~/ 60;
  if (m < 60) return '$m min ${(s - m * 60).round().toString().padLeft(2, '0')} s';
  return '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')} min';
}

String _offset(num? ms) => ms == null ? '' : (ms == 0 ? 'inicio' : '+${auditDuration(ms)}');

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color? c, double? h}) =>
    GoogleFonts.inter(fontSize: size, fontWeight: w, color: c ?? OhtliColors.onyx, height: h);

Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const [];

/// Barra de etapas: cada tramo mide lo que tardó. Tocar una etapa filtra la cronología.
class AuditStageBar extends StatelessWidget {
  final List<Map<String, dynamic>> stages;
  final String? selected;
  final ValueChanged<String?>? onSelect;
  final bool exact;
  final bool compact;

  const AuditStageBar({super.key, required this.stages, this.selected, this.onSelect, this.exact = true, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final timed = stages.where((s) => (s['ms'] as num? ?? 0) > 0).toList();
    if (timed.isEmpty) return const SizedBox.shrink();
    final total = timed.fold<num>(0, (a, s) => a + (s['ms'] as num));
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 4 : 8),
      child: Row(
        children: [
          for (var i = 0; i < timed.length; i++)
            Expanded(
              flex: ((timed[i]['ms'] as num) / total * 1000).round().clamp(compact ? 1 : 40, 1000),
              child: _segment(timed[i], last: i == timed.length - 1),
            ),
        ],
      ),
    );
    if (compact) return bar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bar,
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [for (final s in timed) _legend(s, total)]),
        if (!exact)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Tiempos estimados: este viaje se generó antes de que el motor marcara cada etapa. '
              'El del Comparador incluye al Intérprete y el del Evaluador sale de sus vueltas.',
              style: _t(11.5, c: OhtliColors.subtleText, h: 1.4),
            ),
          ),
      ],
    );
  }

  String _name(Map<String, dynamic> s) => s['incluye'] == 'interprete' ? 'Intérprete + ${s['nombre']}' : '${s['nombre']}';

  Widget _segment(Map<String, dynamic> s, {required bool last}) {
    final id = '${s['id']}';
    final dim = selected != null && selected != id;
    final color = auditStageColor(id).withValues(alpha: dim ? 0.28 : 1);
    final child = Container(
      height: compact ? 6 : 26,
      margin: EdgeInsets.only(right: last ? 0 : (compact ? 1 : 2)),
      color: color,
      alignment: Alignment.center,
      child: compact
          ? null
          : LayoutBuilder(
              // En un tramo angosto el número no cabe: queda en la leyenda.
              builder: (context, box) => box.maxWidth < 44
                  ? const SizedBox.shrink()
                  : Text(
                      auditDuration(s['ms'] as num?),
                      maxLines: 1,
                      softWrap: false,
                      style: _t(11.5, w: FontWeight.w700, c: _dark ? const Color(0xFF121214) : Colors.white),
                    ),
            ),
    );
    if (compact || onSelect == null) return child;
    return Tooltip(
      message: '${_name(s)} · ${auditDuration(s['ms'] as num?)}',
      child: InkWell(onTap: () => onSelect!(selected == id ? null : id), child: child),
    );
  }

  Widget _legend(Map<String, dynamic> s, num total) {
    final id = '${s['id']}';
    final pct = ((s['ms'] as num) / total * 100).round();
    final on = selected == id;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onSelect == null ? null : () => onSelect!(on ? null : id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: auditStageColor(id), borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(width: 6),
            Text(_name(s), style: _t(12.5, w: on ? FontWeight.w800 : FontWeight.w600)),
            const SizedBox(width: 5),
            Text('${auditDuration(s['ms'] as num?)} · $pct %', style: _t(12, c: OhtliColors.subtleText)),
          ],
        ),
      ),
    );
  }
}

enum AuditStepFilter { all, decisions, messages, problems }

/// La cronología: etapas en orden y, dentro de cada una, los pasos como una línea de tiempo.
class AuditTimeline extends StatefulWidget {
  final Map<String, dynamic> timeline;
  final String? stage;
  final AuditStepFilter filter;
  final ValueChanged<String?>? onStage;

  const AuditTimeline({super.key, required this.timeline, this.stage, this.filter = AuditStepFilter.all, this.onStage});

  @override
  State<AuditTimeline> createState() => _AuditTimelineState();
}

class _AuditTimelineState extends State<AuditTimeline> {
  final _open = <int>{};

  bool _passes(Map<String, dynamic> s) => switch (widget.filter) {
    AuditStepFilter.all => true,
    AuditStepFilter.decisions => s['tipo'] == 'decision',
    AuditStepFilter.messages => s['tipo'] == 'mensaje' || s['tipo'] == 'entrega',
    AuditStepFilter.problems => s['tono'] == 'mal' || s['tono'] == 'aviso',
  };

  @override
  Widget build(BuildContext context) {
    final stages = _l(widget.timeline['etapas']).map(_m).toList();
    final steps = _l(widget.timeline['pasos']).map(_m).toList();
    final blocks = <Widget>[];
    for (final st in stages) {
      final id = '${st['id']}';
      if (widget.stage != null && widget.stage != id) continue;
      final mine = steps.where((s) => s['etapa'] == id && _passes(s)).toList();
      if (mine.isEmpty) continue;
      blocks.add(_stage(st, mine));
    }
    if (blocks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text('Nada con este filtro.', style: _t(13.5, c: OhtliColors.subtleText)),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks);
  }

  Widget _stage(Map<String, dynamic> st, List<Map<String, dynamic>> steps) {
    final id = '${st['id']}';
    final color = auditStageColor(id);
    final findings = _l(st['hallazgos']);
    final name = st['incluye'] == 'interprete' ? '${st['nombre']} (con el Intérprete)' : '${st['nombre']}';
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OhtliColors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            color: color.withValues(alpha: _dark ? 0.16 : 0.08),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 9),
                    Text(
                      name,
                      style: GoogleFonts.outfit(fontSize: 16.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
                    ),
                  ],
                ),
                if (st['desde_ms'] != null) Text('empieza a los ${auditDuration(st['desde_ms'] as num?)}', style: _t(12, c: OhtliColors.subtleText)),
                if (st['ms'] != null) _pill('dura ${auditDuration(st['ms'] as num?)}', color),
                for (final f in findings) _pill('$f', auditToneColor('mal')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (var i = 0; i < steps.length; i++) _step(steps[i], first: i == 0, last: i == steps.length - 1)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
    child: Text(
      text,
      style: _t(11.5, w: FontWeight.w700, c: color),
    ),
  );

  Widget _step(Map<String, dynamic> s, {required bool first, required bool last}) {
    final n = (s['n'] as num?)?.toInt() ?? 0;
    final agent = '${s['agente']}';
    final to = s['para'] == null ? null : '${s['para']}';
    final color = auditAgentColor(agent);
    final tone = '${s['tono']}';
    final type = '${s['tipo']}';
    final hasData = _m(s['datos']).isNotEmpty;
    final open = _open.contains(n);
    final isMessage = type == 'mensaje' || type == 'entrega';
    final rail = OhtliColors.cardBorder;

    final who = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(
          auditAgentName(agent),
          style: _t(12, w: FontWeight.w800, c: color),
        ),
        if (to != null) ...[
          Icon(Icons.arrow_right_alt_rounded, size: 16, color: OhtliColors.subtleText),
          Text(
            auditAgentName(to),
            style: _t(12, w: FontWeight.w800, c: auditAgentColor(to)),
          ),
        ],
        Text('· ${_typeLabels[type] ?? type}', style: _t(11.5, c: OhtliColors.subtleText)),
        if (s['vuelta'] != null && type != 'decision' && type != 'resultado') Text('· vuelta ${s['vuelta']}', style: _t(11.5, c: OhtliColors.subtleText)),
        if (s['opcion'] != null) Text('· alternativa ${(s['opcion'] as num).toInt() + 1}', style: _t(11.5, c: OhtliColors.subtleText)),
      ],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: who),
            if (s['ms'] != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('tardó ${auditDuration(s['ms'] as num?)}', style: _t(11.5, c: OhtliColors.subtleText)),
              ),
            if (s['t_ms'] != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  _offset(s['t_ms'] as num?),
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: OhtliColors.subtleText),
                ),
              ),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tone != 'neutro')
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 6),
                child: Icon(
                  tone == 'ok' ? Icons.check_circle_rounded : (tone == 'mal' ? Icons.cancel_rounded : Icons.warning_amber_rounded),
                  size: 15,
                  color: auditToneColor(tone),
                ),
              ),
            Expanded(
              child: Text('${s['titulo']}', style: _t(14, w: FontWeight.w700, h: 1.3)),
            ),
          ],
        ),
        if (s['detalle'] != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('${s['detalle']}', style: _t(13, c: OhtliColors.subtleText, h: 1.45)),
          ),
        if (_l(s['opciones']).isNotEmpty) _options(_l(s['opciones']).map(_m).toList(), color),
        if (_m(s['respuesta']).isNotEmpty) _reply(_m(s['respuesta']), to),
        if (hasData)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => open ? _open.remove(n) : _open.add(n)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 16, color: OhtliColors.accentText),
                    const SizedBox(width: 2),
                    Text(
                      open ? 'Ocultar datos' : 'Ver datos',
                      style: _t(12, w: FontWeight.w600, c: OhtliColors.accentText),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (hasData && open)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: OhtliColors.innerCardBg, borderRadius: BorderRadius.circular(8)),
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(s['datos']),
              style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: OhtliColors.onyx, height: 1.4),
            ),
          ),
      ],
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                Container(width: 2, height: 8, color: first ? Colors.transparent : rail),
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: type == 'hecho' ? OhtliColors.cardBg : color.withValues(alpha: _dark ? 0.22 : 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 1.5),
                  ),
                  child: Icon(_typeIcon(type), size: type == 'hecho' ? 8 : 14, color: color),
                ),
                Expanded(child: Container(width: 2, color: last ? Colors.transparent : rail)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(top: 4, bottom: 14),
              padding: isMessage ? const EdgeInsets.fromLTRB(12, 9, 12, 9) : const EdgeInsets.only(top: 3),
              decoration: isMessage
                  ? BoxDecoration(
                      color: color.withValues(alpha: _dark ? 0.12 : 0.06),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: color.withValues(alpha: 0.22)),
                    )
                  : null,
              child: body,
            ),
          ),
        ],
      ),
    );
  }

  /// Lo que el agente consideró antes de decidir, con su utilidad.
  Widget _options(List<Map<String, dynamic>> options, Color color) {
    final max = options.fold<double>(0, (a, o) => ((o['valor'] as num?)?.toDouble() ?? 0) > a ? (o['valor'] as num).toDouble() : a);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: OhtliColors.innerCardBg, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Lo que consideró (utilidad)',
            style: _t(11.5, w: FontWeight.w700, c: OhtliColors.subtleText),
          ),
          const SizedBox(height: 6),
          for (final o in options)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 190,
                    child: Row(
                      children: [
                        Icon(
                          o['elegida'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          size: 14,
                          color: o['elegida'] == true ? color : OhtliColors.subtleText.withValues(alpha: 0.5),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${o['nombre']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _t(12.5, w: o['elegida'] == true ? FontWeight.w800 : FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: max <= 0 ? 0 : (((o['valor'] as num?)?.toDouble() ?? 0) / max).clamp(0, 1).toDouble(),
                        minHeight: 8,
                        backgroundColor: OhtliColors.cardBorder,
                        valueColor: AlwaysStoppedAnimation(o['elegida'] == true ? color : OhtliColors.subtleText.withValues(alpha: 0.35)),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 48,
                    child: Text(
                      o['valor'] == null ? '—' : (o['valor'] as num).toStringAsFixed(1),
                      textAlign: TextAlign.right,
                      style: _t(12, w: FontWeight.w600, c: OhtliColors.subtleText),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// La respuesta del otro agente, dentro del mismo mensaje.
  Widget _reply(Map<String, dynamic> r, String? from) {
    final color = auditAgentColor(from);
    final tone = '${r['tono']}';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.subdirectory_arrow_right_rounded, size: 15, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: auditAgentName(from),
                    style: _t(12.5, w: FontWeight.w800, c: color),
                  ),
                  TextSpan(
                    text: ' ${'${r['titulo']}'.toLowerCase()}: ',
                    style: _t(12.5, w: FontWeight.w700, c: tone == 'ok' ? OhtliColors.onyx : auditToneColor(tone)),
                  ),
                  TextSpan(text: '${r['detalle'] ?? ''}', style: _t(12.5, h: 1.4)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
