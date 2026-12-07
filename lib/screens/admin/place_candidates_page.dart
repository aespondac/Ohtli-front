import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;
import '../../config/admin.dart';
import '../../models/poi_model.dart';
import '../../services/place_candidates_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import 'place_candidate_review.dart';

/// Lugares por verificar (solo superusuario): la revisión humana del SMA.
///
/// Llegan dos tipos de lugares:
///  - candidatos del alta de DENUE que Google no confirmó solo, con su evidencia (DENUE, Google,
///    Overture). Aprobar los da de alta; rechazar los deja fuera para siempre.
///  - lugares del catálogo que un agente (Evaluador, Crítico, Curador…) pidió que viera una persona,
///    con su motivo, evidencia y sugerencias. Aprobar guarda las correcciones y los marca
///    verificados; rechazar los saca del catálogo.
/// Cada tarjeta abre la revisión (place_candidate_review.dart): la ficha completa, lo que hay que
/// verificar y todos los datos editables.
class PlaceCandidatesPage extends StatefulWidget {
  const PlaceCandidatesPage({super.key});

  @override
  State<PlaceCandidatesPage> createState() => _PlaceCandidatesPageState();
}

class _PlaceCandidatesPageState extends State<PlaceCandidatesPage> {
  String _status = kCandidatePending;
  String? _reason; // null = todos
  String? _agent; // null = todos
  Map<String, String> _agentNames = kAgentNames;
  String _query = '';
  List<PlaceCandidate>? _places;
  Map<String, String> _reasonTexts = const {};
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _places = null;
      _error = null;
    });
    try {
      final res = await PlaceCandidatesService.list(status: _status);
      if (!mounted) return;
      setState(() {
        _places = res.places;
        _reasonTexts = res.reasonTexts;
        _agentNames = res.agentNames;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Map<String, int> get _counts {
    final out = <String, int>{};
    for (final p in _places ?? const <PlaceCandidate>[]) {
      out[p.reason] = (out[p.reason] ?? 0) + 1;
    }
    return out;
  }

  Map<String, int> get _agentCounts {
    final out = <String, int>{};
    for (final p in _places ?? const <PlaceCandidate>[]) {
      for (final a in p.agents) {
        out[a] = (out[a] ?? 0) + 1;
      }
    }
    return out;
  }

  String _reasonLabel(String key) => kCandidateReasons[key] ?? humanizeKey(key);

  List<PlaceCandidate> get _visible {
    final q = _norm(_query);
    return (_places ?? const <PlaceCandidate>[])
        .where((p) => _agent == null || p.agents.contains(_agent))
        .where((p) => _reason == null || p.reason == _reason)
        .where((p) => q.isEmpty || _norm('${p.name} ${p.colonia} ${p.alcaldia} ${p.address}').contains(q))
        .toList();
  }

  static String _norm(String s) {
    const from = 'áéíóúüñ';
    const to = 'aeiouun';
    final lower = s.toLowerCase();
    final b = StringBuffer();
    for (final ch in lower.split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().trim();
  }

  /// Abre la revisión del lugar; si se decidió, sale de la lista.
  Future<void> _review(PlaceCandidate p) async {
    final msg = await PlaceCandidateReview.open(context, p);
    if (msg == null || !mounted) return;
    setState(() => _places?.removeWhere((x) => x.id == p.id));
    _toast(msg);
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.inter()),
        backgroundColor: error ? OhtliColors.warning : OhtliColors.stormyTeal,
      ),
    );
  }

  Widget _filters() {
    final counts = _counts;
    final total = _places?.length ?? 0;
    final muted = OhtliColors.onyx.withValues(alpha: 0.65);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _status == kCandidatePending
              ? 'Lugares que un agente no pudo resolver solo: candidatos de DENUE que Google no confirmó y lugares del '
                    'catálogo que un agente pidió revisar. Ábrelos para ver la ficha completa, corregir cualquier dato y decidir.'
              : _status == kCandidateApproved
              ? 'Lugares que diste de alta o verificaste desde esta cola.'
              : 'Lugares que rechazaste: el alta ya no los propone y los del catálogo salieron de él.',
          style: GoogleFonts.inter(fontSize: 13, height: 1.4, color: muted),
        ),
        const SizedBox(height: 12),
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            hintText: 'Buscar por nombre, colonia o alcaldía',
            hintStyle: GoogleFonts.inter(fontSize: 13),
            filled: true,
            fillColor: OhtliColors.inputBg,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: Text('Todos · $total', style: GoogleFonts.inter(fontSize: 12.5)),
              selected: _reason == null,
              onSelected: (_) => setState(() => _reason = null),
            ),
            for (final key in [
              ...kCandidateReasons.keys.where(counts.containsKey),
              ...counts.keys.where((k) => !kCandidateReasons.containsKey(k)),
            ])
              Tooltip(
                message: _reasonTexts[key] ?? '',
                child: ChoiceChip(
                  label: Text('${_reasonLabel(key)} · ${counts[key]}', style: GoogleFonts.inter(fontSize: 12.5)),
                  selected: _reason == key,
                  onSelected: (_) => setState(() => _reason = _reason == key ? null : key),
                ),
              ),
          ],
        ),
        if (_agentCounts.length > 1 || _agentCounts.keys.any((a) => a != 'recolector')) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Lo mandó:', style: GoogleFonts.inter(fontSize: 12.5, color: muted)),
              for (final e in _agentCounts.entries)
                ChoiceChip(
                  avatar: const Icon(Icons.smart_toy_outlined, size: 15),
                  label: Text(
                    '${_agentNames[e.key] ?? humanizeKey(e.key)} · ${e.value}',
                    style: GoogleFonts.inter(fontSize: 12.5),
                  ),
                  selected: _agent == e.key,
                  onSelected: (_) => setState(() => _agent = _agent == e.key ? null : e.key),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = OhtliSettings.instance.isDarkMode;
    final bg = isDark ? const Color(0xFF121214) : OhtliColors.cloudDancer;
    if (!isSuperUser()) {
      return Scaffold(
        backgroundColor: bg,
        appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
        body: Center(
          child: Text(
            'Esta sección es solo para el administrador de Ohtli.',
            style: GoogleFonts.inter(color: OhtliColors.onyx),
          ),
        ),
      );
    }
    final Widget body;
    if (_error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                friendlyError(_error!, fallback: 'No se pudieron cargar los lugares.'),
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(color: OhtliColors.onyx),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: const Text('Reintentar')),
            ],
          ),
        ),
      );
    } else if (_places == null) {
      body = const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal));
    } else {
      final items = _visible;
      body = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: items.length + 1,
              separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 16 : 12),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [_filters(), if (items.isEmpty) _empty()],
                  );
                }
                final p = items[i - 1];
                return _CandidateCard(
                  place: p,
                  isDark: isDark,
                  onReview: p.status == kCandidatePending ? () => _review(p) : null,
                );
              },
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text(
          'Lugares por verificar',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: PopupMenuButton<String>(
              tooltip: 'Qué lugares ver',
              initialValue: _status,
              onSelected: (v) {
                if (v == _status) return;
                setState(() {
                  _status = v;
                  _reason = null;
                  _agent = null;
                });
                _load();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: kCandidatePending, child: Text('Por revisar')),
                PopupMenuItem(value: kCandidateApproved, child: Text('Aprobados')),
                PopupMenuItem(value: kCandidateRejected, child: Text('Rechazados')),
              ],
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(switch (_status) {
                    kCandidateApproved => 'Aprobados',
                    kCandidateRejected => 'Rechazados',
                    _ => 'Por revisar',
                  }, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                  const Icon(Icons.arrow_drop_down_rounded),
                ],
              ),
            ),
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _empty() => Padding(
    padding: const EdgeInsets.only(top: 48),
    child: Column(
      children: [
        const Icon(Icons.task_alt_rounded, size: 48, color: OhtliColors.stormyTeal),
        const SizedBox(height: 12),
        Text(
          (_places ?? const []).isEmpty
              ? (_status == kCandidatePending ? 'No hay lugares por verificar' : 'Todavía no hay ninguno')
              : 'Ningún lugar coincide con el filtro',
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
      ],
    ),
  );
}

class _CandidateCard extends StatelessWidget {
  final PlaceCandidate place;
  final bool isDark;
  final VoidCallback? onReview;

  const _CandidateCard({required this.place, required this.isDark, this.onReview});

  static String _meters(Object? v) => v is num ? '${v.round()} m' : '';

  static String _date(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    return d == null ? '' : '${d.day}/${d.month}/${d.year}';
  }

  /// Lo que dice DENUE (INEGI), tal cual.
  static String denueText(Map<String, dynamic> d) {
    final parts = <String>[
      if ((d['actividad'] ?? '').toString().isNotEmpty) d['actividad'].toString(),
      if ((d['tamano'] ?? '').toString().isNotEmpty) d['tamano'].toString(),
      if ((d['fecha_alta'] ?? '').toString().isNotEmpty) 'registrado en ${d['fecha_alta']}',
    ];
    final legal = (d['razon_social'] ?? '').toString();
    if (legal.isNotEmpty) parts.add('razón social: $legal');
    return parts.join(' · ');
  }

  /// Lo que dijo Google (Text Search) al buscar el nombre cerca del punto.
  static String googleText(Map<String, dynamic>? g) {
    if (g == null) return 'Sin consulta';
    final status = (g['status'] ?? '').toString();
    if (status == 'no_encontrado') {
      final n = g['nearest'] is Map ? Map<String, dynamic>.from(g['nearest'] as Map) : null;
      if (n == null || (n['name'] ?? '').toString().isEmpty) return 'No lo encontró';
      return 'No lo encontró con ese nombre; lo más parecido fue «${n['name']}» a ${_meters(n['distance_m'])}';
    }
    final label = switch (status) {
      'OPERATIONAL' => 'Abierto',
      'CLOSED_TEMPORARILY' => 'Cerrado temporalmente',
      'CLOSED_PERMANENTLY' => 'Cerrado',
      _ => status.isEmpty ? 'Lo encontró' : status,
    };
    final type = (g['primary_type'] ?? '').toString().replaceAll('_', ' ');
    return [
      label,
      if ((g['name'] ?? '').toString().isNotEmpty) '«${g['name']}»',
      if (g['distance_m'] is num) 'a ${_meters(g['distance_m'])}',
      if (type.isNotEmpty) 'tipo: $type',
    ].join(' · ');
  }

  /// Lo que dice Overture Maps.
  static String overtureText(Map<String, dynamic>? o) {
    if (o == null) return 'No lo tiene';
    final sources = o['fuentes'] is List ? (o['fuentes'] as List).join(', ') : '';
    final conf = o['confidence'] is num ? '${((o['confidence'] as num) * 100).round()} % de confianza' : '';
    return [
      if ((o['name'] ?? '').toString().isNotEmpty) '«${o['name']}»',
      if (o['distance_m'] is num) 'a ${_meters(o['distance_m'])}',
      if (conf.isNotEmpty) conf,
      if ((o['categoria'] ?? '').toString().isNotEmpty) 'categoría: ${o['categoria']}',
      if (sources.isNotEmpty) 'fuentes: $sources',
    ].join(' · ');
  }

  String get _mapsUrl {
    final pid = (place.google?['place_id'] ?? '').toString();
    if (pid.isNotEmpty) {
      return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(place.name)}&query_place_id=${Uri.encodeComponent(pid)}';
    }
    return 'https://www.google.com/maps/search/?api=1&query=${place.lat},${place.lng}';
  }

  List<String> get _sites {
    final o = place.overture;
    final out = <String>[];
    if (o != null && o['sitios'] is List) {
      out.addAll((o['sitios'] as List).map((e) => e.toString()).where((s) => s.startsWith('http')));
    }
    final web0 = (place.denue['sitio_internet'] ?? '').toString().trim();
    if (web0.isNotEmpty) out.add(web0.startsWith('http') ? web0 : 'https://$web0');
    return out.toSet().take(3).toList();
  }

  static String _host(String url) {
    final u = Uri.tryParse(url);
    return (u?.host ?? url).replaceFirst('www.', '');
  }

  @override
  Widget build(BuildContext context) {
    final p = place;
    final pending = p.status == kCandidatePending;
    final (Color tone, String pill) = switch (p.status) {
      kCandidateApproved => (OhtliColors.stormyTeal, 'Aprobado'),
      kCandidateRejected => (OhtliColors.warning, 'Rechazado'),
      _ => (
        p.isExisting || p.reason == 'cerrado_temporal' || p.reason == 'posible_duplicado'
            ? OhtliColors.warning
            : OhtliColors.accent,
        kCandidateReasons[p.reason] ?? humanizeKey(p.reason),
      ),
    };
    final muted = OhtliColors.onyx.withValues(alpha: 0.65);
    final where = [p.colonia, p.alcaldia].where((s) => s.isNotEmpty).join(', ');
    final category =
        kCandidateCategories[p.categoryFinal ?? p.category] ?? Poi.categoryLabel(p.categoryFinal ?? p.category);

    Widget evidence(String source, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              source,
              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: OhtliColors.accentText),
            ),
          ),
          Expanded(
            child: Text(text, style: GoogleFonts.inter(fontSize: 12, height: 1.35, color: OhtliColors.onyx)),
          ),
        ],
      ),
    );

    return Material(
      color: isDark ? const Color(0xFF1E1E22) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tone.withValues(alpha: pending ? 0.4 : 0.15)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onReview,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      p.name,
                      style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      pill,
                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: tone),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [if (p.isExisting) 'En el catálogo', category, if (where.isNotEmpty) where].join(' · '),
                style: GoogleFonts.inter(fontSize: 12.5, color: muted),
              ),
              if (p.address.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  p.address,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                ),
              ],
              if (p.reasonText.isNotEmpty && pending) ...[
                const SizedBox(height: 8),
                Text(
                  p.reasonText,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontStyle: FontStyle.italic,
                    color: OhtliColors.onyx.withValues(alpha: 0.8),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                decoration: BoxDecoration(
                  color: OhtliColors.stormyTeal.withValues(alpha: isDark ? 0.12 : 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (p.isExisting)
                      for (final r in p.requests)
                        evidence(
                          kAgentNames[r.agent] ?? humanizeKey(r.agent),
                          [
                            '${kCandidateReasons[r.reason] ?? humanizeKey(r.reason)}: ${r.detail}',
                            if (r.times > 1) '(${r.times} veces)',
                            if (r.suggestions.isNotEmpty)
                              'Sugiere cambiar ${r.suggestions.keys.map((k) => kFieldShortLabels[k] ?? k).join(', ')}.',
                          ].join(' '),
                        ),
                    if (!p.isExisting) ...[
                      evidence('DENUE', denueText(p.denue).isEmpty ? 'Sin datos' : denueText(p.denue)),
                      evidence('Google', googleText(p.google)),
                      evidence('Overture', overtureText(p.overture)),
                      // Puede ser solo para adultos (contenido sexual): aviso para el administrador, no etiqueta pública
                      if (adultHintText(p.adultHint).isNotEmpty)
                        Padding(
                          key: ValueKey('candidate_adult_${p.id}'),
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 72,
                                child: Icon(Icons.eighteen_up_rating_outlined, size: 16, color: OhtliColors.warningText),
                              ),
                              Expanded(
                                child: Text(
                                  'Puede ser solo para adultos: ${adultHintText(p.adultHint)}.',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                    color: OhtliColors.warningText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (p.similar != null)
                        evidence(
                          'Catálogo',
                          'Ya tiene «${p.similar!['name']}» a ${_meters(p.similar!['distance_m'])}: revisa que no sea el mismo lugar.',
                        ),
                      if (_date(p.checkedAt).isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Consultado el ${_date(p.checkedAt)}',
                            style: GoogleFonts.inter(fontSize: 11, color: muted),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (!pending && p.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Nota: ${p.note}',
                  style: GoogleFonts.inter(fontSize: 12, fontStyle: FontStyle.italic, color: muted),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (p.hasLocation)
                    TextButton.icon(
                      onPressed: () => web.window.open(_mapsUrl, '_blank'),
                      icon: const Icon(Icons.map_outlined, size: 16),
                      label: const Text('Ver en Google Maps'),
                    ),
                  for (final s in _sites)
                    TextButton.icon(
                      onPressed: () => web.window.open(s, '_blank'),
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: Text(_host(s)),
                    ),
                  if (onReview != null)
                    ElevatedButton.icon(
                      onPressed: onReview,
                      icon: const Icon(Icons.fact_check_rounded, size: 18),
                      label: const Text('Revisar'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: OhtliColors.stormyTeal,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
