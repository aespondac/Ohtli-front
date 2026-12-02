import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/admin.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';

/// Auditoría de viajes (solo superusuario): por qué una recomendación no hizo lo que pidió la
/// persona. Lista los últimos trabajos con sus causas probables y, al abrir uno, muestra el pedido,
/// los hallazgos, las alternativas, lo que descartó cada agente y lo que hizo la persona.
/// Datos: /v1/admin/audit del motor (core/audit.py).
class TripAuditPage extends StatefulWidget {
  const TripAuditPage({super.key});

  @override
  State<TripAuditPage> createState() => _TripAuditPageState();
}

Color _sevColor(String? s) => switch (s) {
  'alta' => const Color(0xFFB3261E),
  'media' => OhtliColors.warning,
  'baja' => OhtliColors.stormyTeal,
  _ => OhtliColors.subtleText,
};

String _date(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
}

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
    GoogleFonts.inter(fontSize: size, fontWeight: w, color: c ?? OhtliColors.onyx);

class _TripAuditPageState extends State<TripAuditPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final _idCtrl = TextEditingController();
  bool _onlyIssues = false;

  Future<Map<String, dynamic>> _load() => PoiSuggestionService.getAdmin('/v1/admin/audit/jobs?limit=50');

  @override
  void dispose() {
    _idCtrl.dispose();
    super.dispose();
  }

  void _open(String jobId) {
    if (jobId.trim().isEmpty) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => TripAuditDetailPage(jobId: jobId.trim())));
  }

  @override
  Widget build(BuildContext context) {
    if (!isSuperUser()) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: _t(14))),
      );
    }
    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text(
          'Auditoría de viajes',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        actions: [
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh_rounded), onPressed: () => setState(() => _future = _load())),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('${snap.error}', style: _t(14)),
              ),
            );
          }
          var jobs = List<Map<String, dynamic>>.from((snap.data?['jobs'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)));
          if (_onlyIssues) {
            jobs = jobs.where((j) => ((j['severity'] as Map?)?['alta'] ?? 0) > 0 || ((j['severity'] as Map?)?['media'] ?? 0) > 0).toList();
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _idCtrl,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                        hintText: 'Pega un job_id para abrirlo',
                      ),
                      onSubmitted: _open,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () => _open(_idCtrl.text), child: const Text('Abrir')),
                ],
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _onlyIssues,
                onChanged: (v) => setState(() => _onlyIssues = v),
                title: Text('Solo los que tienen hallazgos altos o medios', style: _t(13.5)),
              ),
              if (jobs.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Sin trabajos.', style: _t(14)),
                ),
              for (final j in jobs) _JobTile(job: j, onTap: () => _open('${j['job_id']}')),
            ],
          );
        },
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  final Map<String, dynamic> job;
  final VoidCallback onTap;
  const _JobTile({required this.job, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sev = Map<String, dynamic>.from(job['severity'] as Map? ?? {});
    final heads = List<String>.from((job['headlines'] as List? ?? []).map((e) => '$e'));
    final mood = '${job['mood_text'] ?? ''}'.trim();
    return Card(
      margin: const EdgeInsets.only(top: 10),
      color: OhtliColors.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: OhtliColors.cardBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(_date(job['created_at']), style: _t(12, c: OhtliColors.subtleText)),
                  const SizedBox(width: 8),
                  Text('${job['transport_mode'] ?? ''} · \$${job['budget'] ?? '?'}', style: _t(12, c: OhtliColors.subtleText)),
                  const Spacer(),
                  if (job['status'] == 'error') _Chip('error', const Color(0xFFB3261E)),
                  for (final s in const ['alta', 'media', 'baja'])
                    if ((sev[s] ?? 0) > 0) _Chip('${sev[s]} $s', _sevColor(s)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                mood.isEmpty ? '(sin intención escrita)' : '«$mood»',
                style: _t(14, w: FontWeight.w600),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              if (heads.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  heads.join(' · '),
                  style: _t(12.5, c: OhtliColors.subtleText),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (job['has_audit'] != true)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Sin registro detallado (trabajo anterior al 1-dic)', style: _t(11.5, c: OhtliColors.subtleText)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String text;
  final Color color;
  const _Chip(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
    child: Text(
      text,
      style: _t(11.5, w: FontWeight.w700, c: color),
    ),
  );
}

const _reasonLabels = {
  'excluido_u_hospedaje': 'excluido u hospedaje',
  'descartado_por_la_persona': '«no me interesa» de la persona',
  'precio_mayor_al_presupuesto': 'precio mayor al presupuesto',
  'seguridad_baja': 'seguridad baja',
  'fuera_de_la_zona': 'fuera de la zona de búsqueda',
  'lejos_del_trayecto': 'lejos del inicio o del trayecto',
  'cerrado_en_la_jornada': 'cerrado en la jornada',
  'no_cupo': 'no cupo (tiempo, traslados o presupuesto)',
  'evitado_en_la_intencion': 'la persona pidió evitarlo',
};

const _zoneSource = {'zonas': 'la lista de zonas conocidas', 'catalogo': 'un lugar del catálogo', 'gemini': 'coordenadas de Gemini verificadas'};

const _originLabel = {'ag': 'elegida por el AG', 'relleno': 'relleno', 'reintento': 'reintento'};

/// Detalle de un trabajo.
class TripAuditDetailPage extends StatefulWidget {
  final String jobId;
  const TripAuditDetailPage({super.key, required this.jobId});

  @override
  State<TripAuditDetailPage> createState() => _TripAuditDetailPageState();
}

class _TripAuditDetailPageState extends State<TripAuditDetailPage> {
  late final Future<Map<String, dynamic>> _future = PoiSuggestionService.getAdmin(
    '/v1/admin/audit/jobs/${Uri.encodeComponent(widget.jobId)}',
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text(
          'Auditoría del viaje',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        actions: [
          FutureBuilder<Map<String, dynamic>>(
            future: _future,
            builder: (context, snap) => IconButton(
              tooltip: 'Copiar todo como JSON',
              icon: const Icon(Icons.copy_all_rounded),
              onPressed: snap.data == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(snap.data)));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('JSON copiado')));
                    },
            ),
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('${snap.error}', style: _t(14)),
              ),
            );
          }
          return TripAuditDetail(data: snap.data!);
        },
      ),
    );
  }
}

class TripAuditDetail extends StatelessWidget {
  final Map<String, dynamic> data;
  const TripAuditDetail({super.key, required this.data});

  Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
  List<dynamic> _l(dynamic v) => v is List ? v : const [];

  Widget _section(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: OhtliColors.cardBg,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: OhtliColors.cardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  Widget _kv(String k, dynamic v) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$k: ',
            style: _t(13, w: FontWeight.w600),
          ),
          TextSpan(text: '${v ?? '—'}', style: _t(13)),
        ],
      ),
    ),
  );

  Widget _json(String label, dynamic v) => Material(
    type: MaterialType.transparency,
    child: Theme(
      data: ThemeData(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        dense: true,
        title: Text(
          label,
          style: _t(12.5, w: FontWeight.w600, c: OhtliColors.stormyTeal),
        ),
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            color: OhtliColors.innerCardBg,
            child: SelectableText(
              v is String ? v : const JsonEncoder.withIndent('  ').convert(v),
              style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: OhtliColors.onyx),
            ),
          ),
        ],
      ),
    ),
  );

  String _drops(dynamic drops) {
    final m = _m(drops);
    if (m.isEmpty) return '—';
    final e = m.entries.toList()..sort((a, b) => (b.value as num).compareTo(a.value as num));
    return e.map((x) => '${x.value} ${_reasonLabels[x.key] ?? x.key}').join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final job = _m(data['job']);
    final audit = _m(data['audit']);
    final req = _m(job['request']).isNotEmpty ? _m(job['request']) : _m(audit['request']);
    final findings = _l(data['findings']).map(_m).toList();
    final comp = _m(audit['comparador']);
    final gen = _m(audit['generador']);
    final intent = _m(comp['intent']);
    final auditOptions = _l(audit['options']).map(_m).toList();
    final resultOptions = _l(_m(job['result'])['options']).map(_m).toList();
    final events = _l(data['events']).map(_m).toList();

    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          Text(
            '${data['job_id']}',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: OhtliColors.subtleText),
          ),
          _section('Lo que se pidió', [
            Text('«${req['mood_text'] ?? ''}»', style: _t(14, w: FontWeight.w600)),
            const SizedBox(height: 6),
            _kv('Presupuesto', '\$${req['budget']} (${req['budget_strategy'] ?? 'presupuesto'})'),
            _kv('Medio', req['transport_mode']),
            _kv('Recorrido', req['topology']),
            _kv('Horario', '${req['start_time'] ?? '—'} – ${req['end_time'] ?? '—'}'),
            _kv('Fecha', req['travel_date']),
            _kv('Estado', job['status']),
            _kv('Creado', _date(job['created_at'])),
          ]),
          _section('Causas probables', [
            if (findings.isEmpty) Text('Sin hallazgos.', style: _t(13.5)),
            for (final f in findings)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: _sevColor('${f['severity']}'), width: 4)),
                  color: OhtliColors.innerCardBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${f['severity']}'.toUpperCase(),
                          style: _t(11, w: FontWeight.w800, c: _sevColor('${f['severity']}')),
                        ),
                        const SizedBox(width: 8),
                        Text('${f['agent']} · ${f['code']}', style: _t(11.5, c: OhtliColors.subtleText)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('${f['message']}', style: _t(13.5)),
                    if (_m(f['evidence']).isNotEmpty) _json('Evidencia', f['evidence']),
                  ],
                ),
              ),
          ]),
          _section('Alternativas entregadas', [
            for (var i = 0; i < resultOptions.length; i++) ...[
              Text('${i + 1}. ${resultOptions[i]['editorial_headline'] ?? ''}', style: _t(14, w: FontWeight.w700)),
              Text(
                'Textos: ${resultOptions[i]['narration_source'] ?? auditOptions.elementAtOrNull(i)?['narration_source'] ?? '?'}'
                ' · uso del presupuesto: ${auditOptions.elementAtOrNull(i)?['budget_used_pct'] ?? '?'}%'
                ' · traslados: ${auditOptions.elementAtOrNull(i)?['travel_matrix_provider'] ?? '?'}',
                style: _t(12, c: OhtliColors.subtleText),
              ),
              const SizedBox(height: 4),
              for (final s in _l(resultOptions[i]['route']).map(_m))
                Text(
                  '  ${s['arrival_time'] ?? ''}  ${s['name']} (${s['category']})'
                  '${s['travel_time_from_prev_mins'] != null ? ' · ${s['travel_time_from_prev_mins']} min' : ''}'
                  '${s['selection_origin'] != null ? ' · ${_originLabel['${s['selection_origin']}'] ?? s['selection_origin']}' : ''}',
                  style: _t(12.5),
                ),
              if ('${resultOptions[i]['route_rationale'] ?? ''}'.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Orden: ${resultOptions[i]['route_rationale']}', style: _t(12, c: OhtliColors.subtleText)),
                ),
              const SizedBox(height: 12),
            ],
          ]),
          if (audit.isEmpty)
            _section('Registro por agente', [
              Text('Este trabajo es anterior al registro detallado: solo hay pedido, resultado, libro y eventos.', style: _t(13)),
            ])
          else ...[
            if (_m(_m(audit['pipeline'])['intent']).isNotEmpty)
              _section('Cómo se entendió el pedido', [
                _kv('Fuente', _m(_m(audit['pipeline'])['intent'])['source'] == 'gemini' ? 'Gemini + reglas' : 'Solo reglas'),
                _kv('Categorías', _l(_m(_m(audit['pipeline'])['intent'])['categories']).join(', ')),
                if (_l(_m(_m(audit['pipeline'])['intent'])['added_by_llm']).isNotEmpty)
                  _kv('Agregadas por Gemini', _l(_m(_m(audit['pipeline'])['intent'])['added_by_llm']).join(', ')),
                if (_l(_m(_m(audit['pipeline'])['intent'])['avoid_categories']).isNotEmpty)
                  _kv('Pidió evitar', _l(_m(_m(audit['pipeline'])['intent'])['avoid_categories']).join(', ')),
                _kv('Zonas', _l(_m(_m(audit['pipeline'])['intent'])['zones']).isEmpty
                    ? '—'
                    : _l(_m(_m(audit['pipeline'])['intent'])['zones']).join(', ')),
                if (_m(_m(audit['pipeline'])['zone_search']).isNotEmpty)
                  _kv('Búsqueda en la zona',
                      '${_m(_m(audit['pipeline'])['zone_search'])['zona']} · radio ${_m(_m(audit['pipeline'])['zone_search'])['radius_km']} km · '
                      'a ${_m(_m(audit['pipeline'])['zone_search'])['km_desde_inicio']} km del inicio'),
                if (_m(_m(audit['pipeline'])['intent'])['zone_source'] != null)
                  _kv('Zona validada con', _zoneSource['${_m(_m(audit['pipeline'])['intent'])['zone_source']}'] ?? '${_m(_m(audit['pipeline'])['intent'])['zone_source']}'),
                _kv('Momento del día', _m(_m(audit['pipeline'])['intent'])['daypart']),
                if (_m(_m(audit['pipeline'])['intent'])['start'] != null)
                  _kv('Horario pedido', '${_m(_m(audit['pipeline'])['intent'])['start']} – ${_m(_m(audit['pipeline'])['intent'])['end'] ?? '…'}'),
                if (_m(_m(audit['pipeline'])['intent'])['pace'] != null) _kv('Ritmo', _m(_m(audit['pipeline'])['intent'])['pace']),
                if (_m(_m(audit['pipeline'])['intent'])['companions'] != null)
                  _kv('Compañía', _m(_m(audit['pipeline'])['intent'])['companions']),
                if (_m(_m(audit['pipeline'])['intent'])['budget'] != null) _kv('Presupuesto', _m(_m(audit['pipeline'])['intent'])['budget']),
                if (_m(_m(audit['pipeline'])['intent'])['accessibility'] == true) _kv('Accesibilidad', 'la pidió'),
              ]),
            _section('Comparador', [
              _kv('Catálogo', comp['catalog_total']),
              _kv('Candidatos', '${comp['candidates']} (enviados al Generador: ${comp['selected']})'),
              _kv('Descartes', _drops(comp['drops'])),
              if (_l(intent['categories']).isNotEmpty || _l(intent['layers']).isNotEmpty || _l(intent['dynamic']).isNotEmpty) ...[
                const SizedBox(height: 6),
                _kv('Lo pedido', [..._l(intent['categories']), ..._l(intent['layers']), ..._l(intent['dynamic'])].join(', ')),
                _kv('En el catálogo', intent['catalog']),
                _kv('Pasaron los filtros', intent['candidates']),
                _kv('Descartados', _drops(intent['drops'])),
                if (_l(intent['examples']).isNotEmpty) _json('Ejemplos descartados', intent['examples']),
              ],
              if (_l(intent['unmatched_terms']).isNotEmpty)
                _kv('Palabras que nadie reconoció', _l(intent['unmatched_terms']).join(', ')),
              if (comp['emergency_relax'] == true) _kv('Filtros relajados', 'sí'),
            ]),
            _section('Generador', [
              _kv('Traslados', '${gen['matrix_provider']}${gen['matrix_estimated'] == true ? ' (ESTIMADOS)' : ''}'),
              _kv('Medio / perfil', '${gen['mode']} / ${gen['profile']}'),
              _kv('Jornada', _l(gen['day_window']).isEmpty ? 'la del tema' : _l(gen['day_window']).join(' – ')),
              _kv(
                'Alcance',
                _m(gen['reach']).isEmpty
                    ? 'sin recorte'
                    : '≤ ${_m(gen['reach'])['max_min']} min: quedan ${_m(gen['reach'])['kept']}, '
                          'fuera ${_m(gen['reach'])['dropped']} (de lo pedido: ${_m(gen['reach'])['intent_dropped']})',
              ),
              for (final e in _m(gen['themes']).entries) ...[
                const SizedBox(height: 6),
                Text('Tema ${e.key}', style: _t(13, w: FontWeight.w700)),
                _kv('Elegidos por el AG', _l(_m(e.value)['knapsack_ids']).length),
                _kv('En la ruta', _l(_m(e.value)['route_ids']).length),
                _kv('Cerrados en la jornada', _m(e.value)['closed_in_window']),
                if (_l(_m(e.value)['omitted']).isNotEmpty) _json('Omitidos', _m(e.value)['omitted']),
              ],
            ]),
            _section('Recomendador (Gemini)', [
              for (var i = 0; i < auditOptions.length; i++) ...[
                Text('Alternativa ${i + 1}: ${auditOptions[i]['narration_source'] ?? '?'}', style: _t(13, w: FontWeight.w700)),
                for (final c in _l(auditOptions[i]['llm_calls']).map(_m))
                  Text(
                    '  intento ${c['attempt']} ${c['location'] ?? ''} ${c['retry_reason'] ?? ''}: '
                    '${c['ok'] == true ? 'ok (${c['ms']} ms)' : (c['error'] ?? 'sin respuesta')}',
                    style: _t(12),
                  ),
                if (_l(auditOptions[i]['llm_calls']).any((c) => _m(c)['raw'] != null))
                  _json(
                    'Respuesta cruda',
                    _l(auditOptions[i]['llm_calls']).map((c) => _m(c)['raw']).where((r) => r != null).join('\n\n---\n\n'),
                  ),
                if (auditOptions[i]['llm_prompt'] != null) _json('Prompt', auditOptions[i]['llm_prompt']),
                const SizedBox(height: 8),
              ],
            ]),
          ],
          _section('Lo que hizo la persona', [
            if (events.isEmpty) Text('Sin eventos.', style: _t(13)),
            for (final e in events)
              Text(
                '${_date(e['ts'] ?? e['created_at'])}  ${e['type']}'
                '${e['option_index'] != null ? ' · alternativa ${(e['option_index'] as num) + 1}' : ''}'
                '${e['poi_id'] != null ? ' · ${e['poi_id']}' : ''}',
                style: _t(12.5),
              ),
          ]),
        ],
      ),
    );
  }
}
