import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/admin.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';
import '../../widgets/ohtli_ui.dart';
import 'trip_audit_delivery.dart';
import 'trip_audit_timeline.dart';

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

const _weekdays = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// Fecha y hora exactas (hora local) en que se pidió un trabajo: «mar 8 dic 2026, 00:41:12».
String auditDateTime(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}, ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// De quién fue el viaje (motor: `quien` en /v1/admin/audit): la persona con su nombre público o de
/// dónde salió el trabajo. Sin `quien` (motor anterior) se muestra el user_id.
String auditWhoLabel(Map<String, dynamic>? quien, {dynamic userId}) {
  final q = quien ?? const <String, dynamic>{};
  final uid = '${q['user_id'] ?? userId ?? ''}'.trim();
  final name = '${q['nombre'] ?? ''}'.trim();
  final tag = '${q['usuario'] ?? ''}'.trim().replaceFirst('@', '');
  final person = [if (name.isNotEmpty) name, if (tag.isNotEmpty) '@$tag'].join(' ');
  switch (q['origen']) {
    case 'bateria':
      return 'Batería de escenarios ($uid)';
    case 'labs':
      return person.isEmpty ? 'Labs ($uid)' : 'Labs · $person';
    case 'prueba':
      return 'Usuario de prueba ($uid)';
    case 'superusuario':
      return person.isEmpty ? 'Superusuario' : '$person (superusuario)';
    case 'persona':
      return person.isEmpty ? 'Persona sin perfil público ($uid)' : person;
  }
  return uid.isEmpty ? 'Sin usuario' : uid;
}

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color? c}) => GoogleFonts.inter(fontSize: size, fontWeight: w, color: c ?? OhtliColors.onyx);

/// Orígenes que se pueden filtrar en la lista (motor: api/admin_audit.quien_de).
const kAuditOrigins = <(String?, String)>[
  (null, 'Todos'),
  ('persona', 'Personas'),
  ('labs', 'Labs'),
  ('bateria', 'Batería de escenarios'),
  ('prueba,superusuario', 'Pruebas y superusuario'),
];

/// Estados que se pueden filtrar (motor: api/admin_audit.ESTADOS).
const kAuditStates = <(String?, String)>[(null, 'Todos'), ('entregado', 'Entregados'), ('fallo', 'Fallaron'), ('en_curso', 'En curso')];

const _statesOf = {
  'entregado': {'completed'},
  'fallo': {'error'},
  'en_curso': {'pending', 'processing'},
};

String _plain(Object? s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñ';
  const to = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final ch in '${s ?? ''}'.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

/// ¿Un trabajo de la lista entra en la búsqueda? Lo mismo que hace el motor
/// (api/admin_audit.coincide), para la lista ya cargada: todas las palabras de [q] en el prompt, el
/// job_id o la persona (sin acentos ni mayúsculas), del [origin] (varios separados por coma) y del
/// [state] pedidos y, con [onlyIssues], con hallazgos altos o medios.
bool auditJobMatches(Map<String, dynamic> job, {String q = '', String? origin, String? state, bool onlyIssues = false}) {
  final who = job['quien'] is Map ? Map<String, dynamic>.from(job['quien'] as Map) : const <String, dynamic>{};
  if (origin != null && who['origen'] != null && !origin.split(',').contains(who['origen'])) return false;
  if (state != null && _statesOf[state] != null && !_statesOf[state]!.contains('${job['status'] ?? ''}')) return false;
  if (onlyIssues) {
    final sev = job['severity'] is Map ? job['severity'] as Map : const {};
    if (((sev['alta'] ?? 0) as num) <= 0 && ((sev['media'] ?? 0) as num) <= 0) return false;
  }
  final words = _plain(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  if (words.isEmpty) return true;
  final text = _plain([job['mood_text'], job['job_id'], job['user_id'], who['user_id'], who['nombre'], who['usuario']].where((x) => x != null).join(' '));
  return words.every(text.contains);
}

class _TripAuditPageState extends State<TripAuditPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _origin;
  String? _state;
  bool _onlyIssues = false;

  Future<Map<String, dynamic>> _load() {
    final params = {'limit': '50', if (_query.isNotEmpty) 'q': _query, 'origen': ?_origin, 'estado': ?_state};
    return PoiSuggestionService.getAdmin('/v1/admin/audit/jobs?${Uri(queryParameters: params).query}');
  }

  void _reload() => setState(() => _future = _load());

  void _search(String text, {bool now = false}) {
    _debounce?.cancel();
    void run() {
      if (!mounted || text.trim() == _query) return;
      _query = text.trim();
      _reload();
    }

    if (now) {
      run();
    } else {
      _debounce = Timer(const Duration(milliseconds: 600), run);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _open(String jobId) {
    if (jobId.trim().isEmpty) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => TripAuditDetailPage(jobId: jobId.trim())));
  }

  bool get _looksLikeId {
    final t = _searchCtrl.text.trim();
    return t.length > 8 && !t.contains(' ') && (t.startsWith('job_') || t.startsWith('lab_') || t.contains('-'));
  }

  Widget _chips(String label, List<(String?, String)> options, String? value, ValueChanged<String?> onChanged) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 64,
        child: Text(
          label,
          style: _t(12.5, w: FontWeight.w600, c: OhtliColors.subtleText),
        ),
      ),
      for (final (v, l) in options)
        ChoiceChip(
          label: Text(
            l,
            style: _t(12.5, w: FontWeight.w600, c: v == value ? Colors.white : OhtliColors.onyx),
          ),
          selected: v == value,
          selectedColor: OhtliColors.stormyTeal,
          backgroundColor: OhtliColors.cardBg,
          side: BorderSide(color: v == value ? OhtliColors.stormyTeal : OhtliColors.cardBorder),
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          onSelected: (_) => onChanged(v),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (!isSuperUser()) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: _t(14))),
      );
    }
    final side = ((MediaQuery.sizeOf(context).width - 980) / 2).clamp(16.0, 4000.0);
    final filters = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: 'Busca por prompt, persona o job_id',
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Borrar',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _searchCtrl.clear();
                            _search('', now: true);
                            setState(() {});
                          },
                        ),
                ),
                onChanged: (t) {
                  setState(() {});
                  _search(t);
                },
                onSubmitted: (t) => _search(t, now: true),
              ),
            ),
            if (_looksLikeId) ...[const SizedBox(width: 8), FilledButton(onPressed: () => _open(_searchCtrl.text), child: const Text('Abrir'))],
          ],
        ),
        const SizedBox(height: 10),
        _chips('Origen', kAuditOrigins, _origin, (v) {
          _origin = v;
          _reload();
        }),
        const SizedBox(height: 6),
        _chips('Estado', kAuditStates, _state, (v) {
          _state = v;
          _reload();
        }),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _onlyIssues,
          onChanged: (v) => setState(() => _onlyIssues = v),
          title: Text('Solo los que tienen hallazgos altos o medios', style: _t(13.5)),
        ),
      ],
    );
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
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh_rounded), onPressed: _reload)],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          final loading = snap.connectionState != ConnectionState.done;
          final all = List<Map<String, dynamic>>.from((snap.data?['jobs'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)));
          // El motor ya filtra; aquí se repite por si es una versión que no conoce la búsqueda.
          final jobs = all.where((j) => auditJobMatches(j, q: _query, origin: _origin, state: _state, onlyIssues: _onlyIssues)).toList();
          final search = snap.data?['busqueda'] is Map ? Map<String, dynamic>.from(snap.data!['busqueda'] as Map) : null;
          return ListView(
            padding: EdgeInsets.fromLTRB(side, 8, side, 32),
            children: [
              filters,
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (snap.hasError)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('${snap.error}', style: _t(14)),
                )
              else ...[
                Text(
                  search == null
                      ? '${jobs.length} ${jobs.length == 1 ? 'trabajo' : 'trabajos'}'
                      : '${jobs.length} de ${search['coincidencias']} ${search['coincidencias'] == 1 ? 'coincidencia' : 'coincidencias'} '
                            'entre los ${search['revisados']} trabajos más recientes',
                  style: _t(12.5, w: FontWeight.w600, c: OhtliColors.subtleText),
                ),
                if (jobs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Sin trabajos.', style: _t(14)),
                  ),
                for (final j in jobs) TripAuditJobTile(job: j, onTap: () => _open('${j['job_id']}')),
              ],
            ],
          );
        },
      ),
    );
  }
}

class TripAuditJobTile extends StatelessWidget {
  final Map<String, dynamic> job;
  final VoidCallback onTap;
  const TripAuditJobTile({super.key, required this.job, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sev = Map<String, dynamic>.from(job['severity'] as Map? ?? {});
    final heads = List<String>.from((job['headlines'] as List? ?? []).map((e) => '$e'));
    final mood = '${job['mood_text'] ?? ''}'.trim();
    final sum = Map<String, dynamic>.from(job['summary'] as Map? ?? {});
    final stages = [for (final e in (sum['etapas'] as List? ?? [])) Map<String, dynamic>.from(e as Map)];
    final rounds = (sum['vueltas'] as num?)?.toInt() ?? 0;
    final kept = (sum['vueltas_conservadas'] as num?)?.toInt() ?? 0;
    final msgs = (sum['mensajes'] as num?)?.toInt() ?? 0;
    final open = (sum['sin_resolver'] as num?)?.toInt() ?? 0;
    final facts = [
      if (sum['total_ms'] != null) auditDuration(sum['total_ms'] as num?),
      if (rounds > 0) '$rounds ${rounds == 1 ? 'vuelta' : 'vueltas'} de corrección ($kept ${kept == 1 ? 'conservada' : 'conservadas'})',
      if (msgs > 0) '$msgs ${msgs == 1 ? 'mensaje' : 'mensajes'} entre agentes',
      if (open > 0) '$open sin resolver',
    ];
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
                  Icon(Icons.person_outline_rounded, size: 15, color: OhtliColors.subtleText),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${auditWhoLabel(job['quien'] is Map ? Map<String, dynamic>.from(job['quien'] as Map) : null, userId: job['user_id'])}'
                      ' · ${auditDateTime(job['created_at'])}',
                      style: _t(12, w: FontWeight.w600, c: OhtliColors.subtleText),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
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
              if (stages.isNotEmpty) ...[const SizedBox(height: 10), AuditStageBar(stages: stages, compact: true)],
              if (facts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    facts.join(' · '),
                    style: _t(12, w: FontWeight.w600, c: OhtliColors.subtleText),
                  ),
                ),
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

/// Detalle de un trabajo.
class TripAuditDetailPage extends StatefulWidget {
  final String jobId;
  const TripAuditDetailPage({super.key, required this.jobId});

  @override
  State<TripAuditDetailPage> createState() => _TripAuditDetailPageState();
}

class _TripAuditDetailPageState extends State<TripAuditDetailPage> {
  late final Future<Map<String, dynamic>> _future = PoiSuggestionService.getAdmin('/v1/admin/audit/jobs/${Uri.encodeComponent(widget.jobId)}');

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

enum _Tab { timeline, causes, options, record }

/// Detalle de un trabajo: encabezado con el pedido y el resumen, barra de etapas y cuatro vistas:
/// la cronología entre agentes, las causas probables, las alternativas y el registro por agente.
class TripAuditDetail extends StatefulWidget {
  final Map<String, dynamic> data;
  const TripAuditDetail({super.key, required this.data});

  @override
  State<TripAuditDetail> createState() => _TripAuditDetailState();
}

class _TripAuditDetailState extends State<TripAuditDetail> {
  late _Tab _tab = _hasTimeline ? _Tab.timeline : _Tab.causes;
  String? _stage;
  AuditStepFilter _filter = AuditStepFilter.all;

  Map<String, dynamic> get data => widget.data;
  bool get _hasTimeline => _l(_m(widget.data['timeline'])['pasos']).isNotEmpty;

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

  Widget _stat(String value, String label, {Color? color}) => Container(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
    decoration: BoxDecoration(color: OhtliColors.innerCardBg, borderRadius: BorderRadius.circular(14)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: GoogleFonts.outfit(fontSize: 21, fontWeight: FontWeight.w700, color: color ?? OhtliColors.onyx),
        ),
        Text(label, style: _t(12, c: OhtliColors.subtleText)),
      ],
    ),
  );

  /// Encabezado: el pedido, los datos del trabajo, el resumen de la conversación entre agentes y la
  /// barra de etapas (tocar una etapa filtra la cronología).
  String _tripDay(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}');
    if (d == null) return '$iso';
    return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
  }

  Widget _header(
    Map<String, dynamic> job,
    Map<String, dynamic> audit,
    Map<String, dynamic> req,
    Map<String, dynamic> tl,
    List<Map<String, dynamic>> findings,
    int options,
  ) {
    final sum = _m(tl['resumen']);
    final stages = _l(tl['etapas']).map(_m).toList();
    final mood = '${req['mood_text'] ?? ''}'.trim();
    final status = '${job['status'] ?? '?'}';
    int sev(String s) => findings.where((f) => f['severity'] == s).length;
    final rounds = (sum['vueltas'] as num?)?.toInt() ?? 0;
    final kept = (sum['vueltas_conservadas'] as num?)?.toInt() ?? 0;
    final msgs = (sum['mensajes'] as num?)?.toInt() ?? 0;
    final refused = (sum['negados'] as num?)?.toInt() ?? 0;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: OhtliColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${data['job_id']}',
            style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: OhtliColors.subtleText),
          ),
          const SizedBox(height: 6),
          Text(
            mood.isEmpty ? '(sin intención escrita)' : '«$mood»',
            style: GoogleFonts.outfit(fontSize: 19, fontWeight: FontWeight.w600, color: OhtliColors.onyx, height: 1.3),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OhtliMetaPill(
                icon: status == 'completed' ? Icons.check_circle_outline_rounded : (status == 'error' ? Icons.error_outline_rounded : Icons.hourglass_empty_rounded),
                label: status == 'completed' ? 'Entregado' : (status == 'error' ? 'Falló' : status),
              ),
              OhtliMetaPill(
                icon: Icons.person_outline_rounded,
                label: auditWhoLabel(_m(data['quien']).isEmpty ? null : _m(data['quien']), userId: job['user_id'] ?? audit['user_id']),
              ),
              if (auditDateTime(job['created_at'] ?? audit['created_at']).isNotEmpty)
                OhtliMetaPill(icon: Icons.schedule_rounded, label: 'Pedido el ${auditDateTime(job['created_at'] ?? audit['created_at'])}'),
              if (req['travel_date'] != null) OhtliMetaPill(icon: Icons.event_rounded, label: 'Viaje para el ${_tripDay(req['travel_date'])}'),
              if (req['budget'] != null) OhtliMetaPill(icon: Icons.payments_outlined, label: '\$${req['budget']}'),
              if (req['transport_mode'] != null) OhtliMetaPill(icon: Icons.directions_walk_rounded, label: '${req['transport_mode']}'),
              if (req['start_time'] != null || req['end_time'] != null)
                OhtliMetaPill(icon: Icons.wb_twilight_rounded, label: '${req['start_time'] ?? '…'} – ${req['end_time'] ?? '…'}'),
              OhtliMetaPill(icon: Icons.alt_route_rounded, label: '$options ${options == 1 ? 'alternativa' : 'alternativas'}'),
            ],
          ),
          if (tl.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _stat(auditDuration(tl['total_ms'] as num?), 'de principio a fin'),
                _stat('$rounds', rounds == 0 ? 'vueltas de corrección' : 'vueltas de corrección · $kept ${kept == 1 ? 'conservada' : 'conservadas'}'),
                _stat('$msgs', refused == 0 ? 'mensajes entre agentes' : 'mensajes entre agentes · $refused ${refused == 1 ? 'negado' : 'negados'}'),
                _stat('${sum['decisiones'] ?? 0}', 'decisiones'),
                _stat('${sev('alta')} · ${sev('media')} · ${sev('baja')}', 'hallazgos altos · medios · bajos', color: sev('alta') > 0 ? _sevColor('alta') : null),
              ],
            ),
            const SizedBox(height: 16),
            AuditStageBar(
              stages: stages,
              exact: tl['tiempos_exactos'] == true,
              selected: _stage,
              onSelect: (id) => setState(() {
                _stage = id;
                _tab = _Tab.timeline;
              }),
            ),
            if (tl['tiempos_exactos'] == true && tl['con_reloj'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Cada paso lleva la hora en que ocurrió, contada desde que se creó el trabajo.', style: _t(11.5, c: OhtliColors.subtleText)),
              ),
          ],
        ],
      ),
    );
  }

  Widget _tabs(int findings, int options) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (tab, label, icon) in [
        (_Tab.timeline, 'Cronología', Icons.timeline_rounded),
        (_Tab.causes, 'Causas ($findings)', Icons.manage_search_rounded),
        (_Tab.options, 'Alternativas ($options)', Icons.alt_route_rounded),
        (_Tab.record, 'Registro', Icons.receipt_long_outlined),
      ])
        OhtliChoiceChip(label: label, icon: icon, selected: _tab == tab, onTap: () => setState(() => _tab = tab)),
    ],
  );

  /// Qué pasos se ven: todos, solo decisiones, solo lo que se dijeron los agentes o solo problemas.
  Widget _filters(Map<String, dynamic> tl) {
    final stage = _l(tl['etapas']).map(_m).where((e) => e['id'] == _stage).firstOrNull;
    Widget chip(String label, AuditStepFilter f) {
      final on = _filter == f;
      return InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() => _filter = f),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? OhtliColors.onyx : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: on ? OhtliColors.onyx : OhtliColors.cardBorder),
          ),
          child: Text(
            label,
            style: _t(12.5, w: FontWeight.w600, c: on ? OhtliColors.cloudDancer : OhtliColors.onyx),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          chip('Todo', AuditStepFilter.all),
          chip('Decisiones', AuditStepFilter.decisions),
          chip('Mensajes y entregas', AuditStepFilter.messages),
          chip('Problemas y avisos', AuditStepFilter.problems),
          if (stage != null)
            InputChip(
              label: Text('Solo ${stage['nombre']}', style: _t(12.5, w: FontWeight.w600)),
              onDeleted: () => setState(() => _stage = null),
              backgroundColor: auditStageColor(_stage).withValues(alpha: 0.14),
              side: BorderSide.none,
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );
  }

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
    final req = _m(job['request']).isNotEmpty ? _m(job['request']) : (_m(job['request_local']).isNotEmpty ? _m(job['request_local']) : _m(audit['request']));
    final findings = _l(data['findings']).map(_m).toList();
    final comp = _m(audit['comparador']);
    final gen = _m(audit['generador']);
    final intent = _m(comp['intent']);
    final auditOptions = _l(audit['options']).map(_m).toList();
    final resultOptions = _l(_m(job['result'])['options']).map(_m).toList();
    final events = _l(data['events']).map(_m).toList();

    final tl = _m(data['timeline']);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1180;
    final side = ((width - 1240) / 2).clamp(16.0, 4000.0);

    final causes = _section('Causas probables', [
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
                  Flexible(
                    child: Text(
                      '${f['agent']} · ${f['code']}',
                      style: _t(11.5, c: OhtliColors.subtleText),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('${f['message']}', style: _t(13.5)),
              if (_m(f['evidence']).isNotEmpty) _json('Evidencia', f['evidence']),
            ],
          ),
        ),
    ]);
    final delivery = auditDeliveryOf(data);
    final optionCount = _l(delivery?['options']).length;
    final Widget delivered = delivery == null
        ? _section('Alternativas entregadas', [Text('Este trabajo no entregó alternativas.', style: _t(13.5))])
        : AuditDeliveredOptions(delivery: delivery, auditOptions: auditOptions, resultOptions: resultOptions);
    final record = <Widget>[
      _section('Lo que se pidió', [
        Text('«${req['mood_text'] ?? ''}»', style: _t(14, w: FontWeight.w600)),
        const SizedBox(height: 6),
        _kv('Presupuesto', '\$${req['budget']} (${req['budget_strategy'] ?? 'presupuesto'})'),
        _kv('Medio', req['transport_mode']),
        _kv('Recorrido', req['topology']),
        _kv('Horario', '${req['start_time'] ?? '—'} – ${req['end_time'] ?? '—'}'),
        _kv('Fecha', req['travel_date']),
        _kv('Estado', job['status']),
        _kv('Quién', auditWhoLabel(_m(data['quien']).isEmpty ? null : _m(data['quien']), userId: job['user_id'] ?? audit['user_id'])),
        _kv('Pedido', auditDateTime(job['created_at'] ?? audit['created_at'])),
      ]),
      if (audit.isEmpty)
        _section('Registro por agente', [Text('Este trabajo es anterior al registro detallado: solo hay pedido, resultado, libro y eventos.', style: _t(13))])
      else ...[
        if (_m(_m(audit['pipeline'])['intent']).isNotEmpty)
          _section('Cómo se entendió el pedido', [
            _kv('Fuente', _m(_m(audit['pipeline'])['intent'])['source'] == 'gemini' ? 'Gemini + reglas' : 'Solo reglas'),
            _kv('Categorías', _l(_m(_m(audit['pipeline'])['intent'])['categories']).join(', ')),
            if (_l(_m(_m(audit['pipeline'])['intent'])['added_by_llm']).isNotEmpty)
              _kv('Agregadas por Gemini', _l(_m(_m(audit['pipeline'])['intent'])['added_by_llm']).join(', ')),
            if (_l(_m(_m(audit['pipeline'])['intent'])['avoid_categories']).isNotEmpty)
              _kv('Pidió evitar', _l(_m(_m(audit['pipeline'])['intent'])['avoid_categories']).join(', ')),
            _kv('Zonas', _l(_m(_m(audit['pipeline'])['intent'])['zones']).isEmpty ? '—' : _l(_m(_m(audit['pipeline'])['intent'])['zones']).join(', ')),
            if (_m(_m(audit['pipeline'])['zone_search']).isNotEmpty)
              _kv(
                'Búsqueda en la zona',
                '${_m(_m(audit['pipeline'])['zone_search'])['zona']} · radio ${_m(_m(audit['pipeline'])['zone_search'])['radius_km']} km · '
                    'a ${_m(_m(audit['pipeline'])['zone_search'])['km_desde_inicio']} km del inicio',
              ),
            if (_m(_m(audit['pipeline'])['intent'])['zone_source'] != null)
              _kv('Zona validada con', _zoneSource['${_m(_m(audit['pipeline'])['intent'])['zone_source']}'] ?? '${_m(_m(audit['pipeline'])['intent'])['zone_source']}'),
            _kv('Momento del día', _m(_m(audit['pipeline'])['intent'])['daypart']),
            if (_m(_m(audit['pipeline'])['intent'])['start'] != null)
              _kv('Horario pedido', '${_m(_m(audit['pipeline'])['intent'])['start']} – ${_m(_m(audit['pipeline'])['intent'])['end'] ?? '…'}'),
            if (_m(_m(audit['pipeline'])['intent'])['pace'] != null) _kv('Ritmo', _m(_m(audit['pipeline'])['intent'])['pace']),
            if (_m(_m(audit['pipeline'])['intent'])['companions'] != null) _kv('Compañía', _m(_m(audit['pipeline'])['intent'])['companions']),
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
          if (_l(intent['unmatched_terms']).isNotEmpty) _kv('Palabras que nadie reconoció', _l(intent['unmatched_terms']).join(', ')),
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
              _json('Respuesta cruda', _l(auditOptions[i]['llm_calls']).map((c) => _m(c)['raw']).where((r) => r != null).join('\n\n---\n\n')),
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
    ];

    return SelectionArea(
      child: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 40),
        children: [
          _header(job, audit, req, tl, findings, optionCount),
          const SizedBox(height: 14),
          _tabs(findings.length, optionCount),
          if (_tab == _Tab.timeline) ...[
            if (!_hasTimeline)
              const Padding(
                padding: EdgeInsets.only(top: 14),
                child: OhtliEmptyState(
                  icon: Icons.timeline_rounded,
                  title: 'Sin cronología',
                  message: 'El motor no envió la cronología de este trabajo. El registro por agente sigue disponible.',
                ),
              )
            else ...[
              _filters(tl),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: AuditTimeline(timeline: tl, stage: _stage, filter: _filter),
                    ),
                    const SizedBox(width: 16),
                    SizedBox(width: 390, child: causes),
                  ],
                )
              else
                AuditTimeline(timeline: tl, stage: _stage, filter: _filter),
            ],
          ],
          if (_tab == _Tab.causes) causes,
          if (_tab == _Tab.options) delivered,
          if (_tab == _Tab.record) ...record,
        ],
      ),
    );
  }
}
