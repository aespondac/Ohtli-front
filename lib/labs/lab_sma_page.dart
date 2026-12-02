/// Panel "Sistema multiagente" de Ohtli Labs (miembros): cómo aprende el SMA.
///
/// - Éxito de las recomendaciones (Agente Crítico): IER y sus componentes, por tema, estilo de
///   apertura, medio de traslado, estrategia de presupuesto e intención.
/// - Políticas que aprenden (bandidos): uso e IER de cada brazo por contexto.
/// - Categorías emergentes (Agente Curador): evidencia y estado, con activar / retirar.
/// - Mensajes entre agentes: pedidos de Comparador y Generador al Recolector y su resultado.
library;

import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;

import '../theme/colors.dart';
import 'lab_runner.dart';
import 'lab_widgets.dart';

/// Partes del sistema multiagente. En la consola por proyectos cada una es una funcionalidad del
/// proyecto de la plataforma (lib/labs/lab_functionalities.dart) con su propio tablero.
enum SmaModule { critico, politicas, curador, mensajes }

extension SmaModuleX on SmaModule {
  String get path => switch (this) {
        SmaModule.critico => '/v1/critic/summary',
        SmaModule.politicas => '/v1/agents/policies',
        SmaModule.curador => '/v1/categories',
        SmaModule.mensajes => '/v1/agents/messages?limit=30',
      };
}

class LabSmaPanel extends StatefulWidget {
  /// Solo esta parte (su tablero). Sin ella, el sistema completo.
  final SmaModule? only;
  const LabSmaPanel({super.key, this.only});

  @override
  State<LabSmaPanel> createState() => _LabSmaPanelState();
}

class _LabSmaPanelState extends State<LabSmaPanel> {
  Map<String, dynamic>? _critic, _policies, _categories, _messages;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Map<String, String>> _headers() async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    return {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final r = await http.get(Uri.parse('${LabRunner.apiBase}$path'), headers: await _headers());
    if (r.statusCode != 200) throw 'HTTP ${r.statusCode} en $path';
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Cada tablero pide solo lo suyo.
      final wanted = _modules;
      final res = await Future.wait([for (final m in wanted) _get(m.path)]);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < wanted.length; i++) {
          switch (wanted[i]) {
            case SmaModule.critico:
              _critic = res[i];
            case SmaModule.politicas:
              _policies = res[i];
            case SmaModule.curador:
              _categories = res[i];
            case SmaModule.mensajes:
              _messages = res[i];
          }
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setStatus(String id, String status) async {
    try {
      final r = await http.post(Uri.parse('${LabRunner.apiBase}/v1/categories/$id/status'),
          headers: await _headers(), body: jsonEncode({'status': status}));
      if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo cambiar el estado: $e')));
      }
    }
  }

  List<SmaModule> get _modules => widget.only == null ? SmaModule.values : [widget.only!];

  String _pct(dynamic v) => v is num ? '${(v * 100).toStringAsFixed(0)} %' : '—';

  Widget _group(String title, Map? groups, {String Function(String)? label}) {
    final entries = (groups ?? {}).entries.where((e) => e.key != 'null' && (e.value as Map)['n'] != null).toList()
      ..sort((a, b) => ((b.value as Map)['n'] as num).compareTo((a.value as Map)['n'] as num));
    if (entries.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
        const SizedBox(height: 6),
        LabBars(
          maxValue: 1,
          data: [
            for (final e in entries.take(8))
              MapEntry('${label?.call(e.key) ?? e.key} (${(e.value as Map)['n']})', ((e.value as Map)['ier'] as num? ?? 0).toDouble()),
          ],
        ),
      ]),
    );
  }

  static const _discardLabels = {
    'no_es_lo_que_pedi': 'No es lo que pedí',
    'lejos': 'Me queda lejos',
    'caro': 'Muy caro',
    'aburrido': 'No me emocionó',
    'poco_tiempo': 'No tengo tanto tiempo',
    'solo_viendo': 'Solo estaba viendo',
    'otro': 'Otra razón',
    'regenerar': 'Volvió a generar sin decir por qué',
    'descartar': 'Borró la propuesta',
  };
  static const _originLabels = {'ag': 'Elegidas por el AG', 'relleno': 'Relleno del TOPTW', 'reintento': 'Agregadas en el reintento'};

  static const _toolLabels = {
    'corregir_candidatos': 'Corregir candidatos',
    'quitar_no_accesibles': 'Quitar no accesibles',
    'agregar_abiertos_en_horario': 'Agregar abiertos en el horario',
    'ruta_compacta': 'Ruta compacta',
    'acortar_estancias': 'Acortar estancias',
    'menos_paradas': 'Una parada menos',
    'ampliar_busqueda': 'Ampliar la búsqueda',
    'ruta_sin_regreso': 'Ruta sin regreso',
    'ampliar_jornada': 'Ampliar la jornada',
  };

  /// Herramientas del Agente Evaluador: qué tan seguido mejoraron la revisión (señal al momento) y
  /// el IER de las solicitudes que salieron de ellas frente al de todas (señal del Crítico). Es lo
  /// que el agente aprende para elegir herramienta (core.policies.tool_confidence).
  List<Widget> _evaluatorTools(Map c) {
    final ev = (c['evaluador_tools'] as Map?) ?? {};
    final tools = ((ev['tools'] as Map?) ?? {}).entries.toList()
      ..sort((a, b) => ((b.value as Map)['tried'] as num).compareTo((a.value as Map)['tried'] as num));
    if (tools.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Herramientas del Agente Evaluador: cuántas veces mejoraron el plan',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
          const SizedBox(height: 6),
          LabBars(maxValue: 1, data: [
            for (final t in tools)
              MapEntry('${_toolLabels[t.key] ?? t.key} (${(t.value as Map)['tried']})',
                  ((t.value as Map)['kept_rate'] as num? ?? 0).toDouble()),
          ]),
          const SizedBox(height: 10),
          Text('IER por problema y acción (corregido por sesgo con IPS; se usa desde ${ev['min_mature'] ?? 20} solicitudes maduras)',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
          const SizedBox(height: 4),
          for (final k in ((ev['effect_by_kind'] as Map?) ?? {}).entries) ...[
            Text(k.key, style: labCell(bold: true)),
            for (final a in (k.value as Map).entries)
              Text(
                '  ${a.key == '_ninguna' ? 'Sin corregir (exploración)' : a.key == '_sin_accion' ? 'Nada aplicaba' : (_toolLabels[a.key] ?? a.key)}: '
                'IER ${fmtNum((a.value as Map)['ier'], digits: 2)} · ${(a.value as Map)['n']} solicitudes'
                '${(a.value as Map)['usable'] == true ? '' : ' (aún pocas)'}',
                style: labCell(),
              ),
          ],
        ]),
      ),
    ];
  }

  /// Señales nuevas del Crítico: tasa de cambios por origen de parada, motivos de descarte y
  /// señales implícitas (alternativas abiertas, segundos viéndolas, tiempo para decidir).
  List<Widget> _criticExtras(Map c) {
    final origins = (c['by_stop_origin'] as Map?) ?? {};
    final reasons = (c['discard_reasons'] as Map?) ?? {};
    final eng = (c['engagement'] as Map?) ?? {};
    final out = <Widget>[];
    if (origins.isNotEmpty) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Paradas que la persona quitó o cambió, por su origen',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
          const SizedBox(height: 6),
          LabBars(maxValue: 1, data: [
            for (final e in origins.entries)
              MapEntry('${_originLabels[e.key] ?? e.key} (${(e.value as Map)['stops']})',
                  ((e.value as Map)['modified_rate'] as num? ?? 0).toDouble()),
          ]),
        ]),
      ));
    }
    if (reasons.isNotEmpty) {
      final total = reasons.values.fold<num>(0, (a, b) => a + (b as num));
      final sorted = reasons.entries.toList()..sort((a, b) => (b.value as num).compareTo(a.value as num));
      out.add(Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Por qué no eligieron ninguna ($total)',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
          const SizedBox(height: 6),
          LabBars(maxValue: 1, data: [
            for (final e in sorted.take(9)) MapEntry('${_discardLabels[e.key] ?? e.key} (${e.value})', (e.value as num) / total),
          ]),
        ]),
      ));
    }
    if ((eng['shown'] ?? 0) > 0) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Wrap(spacing: 10, runSpacing: 10, children: [
          MetricTile(label: 'Alternativas abiertas', value: _pct(eng['opened_rate']), hint: 'de las mostradas'),
          MetricTile(label: 'Tiempo viéndolas', value: eng['dwell_s_mean'] == null ? '—' : '${fmtNum(eng['dwell_s_mean'], digits: 0)} s',
              hint: 'promedio por alternativa abierta'),
          MetricTile(label: 'Tiempo para decidir', value: eng['decision_s_median'] == null ? '—' : '${fmtNum(eng['decision_s_median'], digits: 0)} s',
              hint: 'mediana'),
        ]),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()));
    if (_error != null) {
      return LabCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('No se pudo cargar el estado del SMA', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(_error!, style: labCell()),
          TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Reintentar')),
        ]),
      );
    }
    final c = _critic ?? {};
    final g = (c['global'] as Map?) ?? {};
    final cats = ((_categories?['categories'] as List?) ?? []).cast<Map>();
    final msgs = ((_messages?['messages'] as List?) ?? []).cast<Map>();
    final pols = ((_policies?['policies'] as Map?) ?? {});
    final show = _modules.toSet();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.only == null)
        const LabSectionTitle('Sistema multiagente',
            caption: 'Éxito = la persona elige la recomendación, no la modifica, la hace y la comparte (IER).'),
      if (show.contains(SmaModule.critico))
      LabCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Éxito de las recomendaciones (Agente Crítico)',
              style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
          const SizedBox(height: 10),
          if (c['status'] == 'empty')
            Text('Todavía no hay evaluaciones: el Crítico corre cada 3 horas.', style: labCell())
          else ...[
            Wrap(spacing: 10, runSpacing: 10, children: [
              MetricTile(label: 'Recomendaciones', value: '${c['recommendations'] ?? 0}', hint: '${c['scored'] ?? 0} evaluadas'),
              MetricTile(label: 'IER medio', value: fmtNum(g['ier'], digits: 2), hint: 'de 0 a 1'),
              MetricTile(label: 'Elegidas', value: _pct(g['choice_rate'])),
              MetricTile(label: 'Sin cambios', value: _pct(g['unmodified']), hint: 'de las elegidas'),
              MetricTile(label: 'Realizadas', value: _pct(g['completed']), hint: 'de las elegidas'),
              MetricTile(label: 'Compartidas', value: _pct(g['share_rate']), hint: 'de las elegidas'),
            ]),
            _group('IER por tema (Generador)', c['by_theme'] as Map?),
            _group('IER por política (Generador)', c['by_policy_arm'] as Map?),
            _group('IER por estilo de apertura (Recomendador)', c['by_opening_style'] as Map?),
            _group('IER por medio de traslado', c['by_transport_mode'] as Map?),
            _group('IER por intención (Comparador)', c['by_intent_category'] as Map?),
            _group('IER por causa probable (auditoría)', c['by_audit_code'] as Map?),
            ..._criticExtras(c),
            ..._evaluatorTools(c),
          ],
        ]),
      ),
      if (show.contains(SmaModule.critico) && show.length > 1) const SizedBox(height: 14),
      if (show.contains(SmaModule.politicas))
      LabCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Políticas que aprenden', style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
          const SizedBox(height: 4),
          Text('Bandido de Thompson por contexto: cada brazo se usa más mientras más éxito tiene (10 % de exploración).',
              style: labCell()),
          if (pols.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Sin recomendaciones maduras todavía (14 días).', style: labCell())),
          for (final e in pols.entries)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.key.replaceAll('__', ' · '), style: labCell(bold: true)),
                for (final a in (e.value as Map).entries)
                  Text('  ${a.key}: ${(a.value as Map)['n']} usos · IER ${fmtNum((a.value as Map)['ier'], digits: 2)}', style: labCell()),
              ]),
            ),
        ]),
      ),
      if (show.contains(SmaModule.politicas) && show.length > 1) const SizedBox(height: 14),
      if (show.contains(SmaModule.curador))
      LabCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Categorías emergentes (Agente Curador)',
              style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
          const SizedBox(height: 4),
          Text('Nacen de intenciones mal cubiertas; se activan con lugares suficientes y se retiran si fracasan.', style: labCell()),
          if (_categories?['last_run'] is Map)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Último ciclo: ${(_categories!['last_run'] as Map)['gaps'] ?? 0} lagunas de catálogo · '
                '${(_categories!['last_run'] as Map)['filter_gaps'] ?? 0} por filtro o zona ignorada '
                '(no son categorías nuevas: le tocan al Comparador)',
                style: labCell(),
              ),
            ),
          if (cats.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Aún no hay categorías emergentes.', style: labCell())),
          for (final cat in cats)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${cat['label']} · ${cat['status']}', style: labCell(bold: true)),
                    Text('${cat['n_pois']} lugares · ${(cat['evidence'] as Map?)?['n_moods'] ?? 0} intenciones'
                        '${((cat['evidence'] as Map?)?['n_added_by_people'] ?? 0) > 0 ? ' · ${(cat['evidence'] as Map)['n_added_by_people']} agregados a mano por la gente' : ''}',
                        style: labCell()),
                    if ((cat['keywords'] as List?)?.isNotEmpty ?? false)
                      Text('Palabras: ${(cat['keywords'] as List).join(', ')}', style: labCell()),
                  ]),
                ),
                if (cat['status'] != 'activa')
                  TextButton(onPressed: () => _setStatus('${cat['id']}', 'activa'), child: const Text('Activar')),
                if (cat['status'] != 'retirada')
                  TextButton(onPressed: () => _setStatus('${cat['id']}', 'retirada'), child: const Text('Retirar')),
              ]),
            ),
        ]),
      ),
      if (show.contains(SmaModule.curador) && show.length > 1) const SizedBox(height: 14),
      if (show.contains(SmaModule.mensajes))
      LabCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Mensajes entre agentes', style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
          if (msgs.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Sin pedidos todavía.', style: labCell())),
          for (final m in msgs)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${m['from']} → ${m['to']} · ${m['kind'] == 'cobertura_baja' ? 'cobertura baja' : 'tema sin candidatos'} · '
                '${m['status']} · ${m['requests'] ?? 1} solicitudes'
                '${(m['result'] as Map?)?['acquired'] != null ? ' · ${(m['result'] as Map)['acquired']} lugares cosechados' : ''}',
                style: labCell(),
              ),
            ),
        ]),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Actualizar')),
      ),
    ]);
  }
}
