import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;

import '../../config/admin.dart';
import '../../services/place_candidates_service.dart' show kAgentNames, humanizeKey;
import '../../services/place_merges_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';

/// Posibles duplicados (solo superusuario): el Recolector propone grupos de lugares que podrían ser el
/// mismo y aquí la persona decide con la evidencia a la vista: nombres, distancia, fuentes y qué datos
/// tiene cada uno. Las acciones son elegir cuál se queda (los demás salen del catálogo como duplicados
/// de ese; no se borra nada) o «No son el mismo» (el grupo no se vuelve a proponer).
class PlaceMergesPage extends StatefulWidget {
  final PlaceMergesApi api;
  final bool Function() isAdmin;

  /// Abre un enlace (mapa, fuente, Wikidata); por omisión en otra pestaña.
  final void Function(String url)? openUrl;

  const PlaceMergesPage({super.key, this.api = const PlaceMergesService(), this.isAdmin = isSuperUser, this.openUrl});

  @override
  State<PlaceMergesPage> createState() => _PlaceMergesPageState();
}

class _PlaceMergesPageState extends State<PlaceMergesPage> {
  String _status = kMergePending;
  String? _confidence; // null = todos
  List<MergeGroup>? _groups;
  int _closedOnList = 0;
  Object? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _groups = null;
      _error = null;
    });
    try {
      final res = await widget.api.list(status: _status);
      if (!mounted) return;
      setState(() {
        _groups = res.groups;
        _closedOnList = res.closed.length;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _open(String url) {
    if (widget.openUrl != null) return widget.openUrl!(url);
    if (kIsWeb) web.window.open(url, '_blank', 'noopener');
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg, style: GoogleFonts.inter()), backgroundColor: error ? OhtliColors.warning : OhtliColors.stormyTeal),
    );
  }

  Future<void> _decide(MergeGroup g, MergeDecision d) async {
    if (d.action == kMergeActionMerge) {
      final keep = g.place(d.keep!);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: OhtliColors.cardBg,
          title: Text('¿Fusionar en «${keep?.name ?? d.keep}»?', style: OhtliUi.title(size: 20)),
          content: Text(
            (d.merge.length == 1
                    ? 'El otro lugar sale del catálogo como duplicado de este. No se borra nada.'
                    : 'Los otros ${d.merge.length} lugares salen del catálogo como duplicados de este. No se borra nada.') +
                (g.severalUses ? ' Se conservan los usos de los dos.' : ''),
            style: OhtliUi.body(size: 14),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            OhtliPrimaryButton(compact: true, label: 'Fusionar', onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy.add(g.id));
    try {
      final res = await widget.api.decide(g.id, d);
      if (!mounted) return;
      // Al fusionar, el motor cierra otros grupos que se quedaron con menos de dos lugares
      final closed = {g.id, ...PlaceMergesService.closedGroups(res)};
      setState(() {
        _busy.remove(g.id);
        _groups?.removeWhere((x) => closed.contains(x.id));
      });
      final others = closed.length - 1;
      final extra = others == 0 ? '' : (others == 1 ? ' Se cerró otro grupo que lo incluía.' : ' Se cerraron $others grupos que lo incluían.');
      final uses = usesFrom(res['usos_queda']);
      final usesText = uses == null || uses.isEmpty ? '' : ' Usos: ${uses.map(mergeCategoryLabel).toSet().join(' · ')}.';
      _toast(d.action == kMergeActionMerge
          ? 'Listo: se queda «${g.place(d.keep!)?.name ?? d.keep}».$usesText$extra'
          : 'Listo: no son el mismo; no se volverá a proponer.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy.remove(g.id));
      _toast(friendlyError(e, fallback: 'No se pudo guardar la decisión.'), error: true);
    }
  }

  List<MergeGroup> get _visible =>
      (_groups ?? const <MergeGroup>[]).where((g) => _confidence == null || g.confidence == _confidence).toList();

  Widget _header() {
    final groups = _groups ?? const <MergeGroup>[];
    final sure = groups.where((g) => g.isSure).length;
    final maybe = groups.where((g) => g.confidence == 'quiza').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (_status) {
            kMergeMerged => 'Grupos que fusionaste: los demás lugares salieron del catálogo como duplicados del que se quedó.',
            kMergeDistinct => 'Grupos que marcaste como lugares distintos: el Recolector ya no los propone.',
            _ => 'Lugares que el Recolector cree que son el mismo. Revisa la evidencia y elige cuál se queda, '
                'o márcalos como distintos. Fusionar no borra nada.',
          },
          style: OhtliUi.body(size: 13.5),
        ),
        if (_closedOnList > 0) ...[
          const SizedBox(height: 6),
          Text(
              _closedOnList == 1
                  ? 'Se cerró 1 grupo al que ya le faltaban lugares.'
                  : 'Se cerraron $_closedOnList grupos a los que ya les faltaban lugares.',
              key: const ValueKey('merge_closed_on_list'),
              style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText)),
        ],
        if (groups.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OhtliChoiceChip(label: 'Todos · ${groups.length}', selected: _confidence == null, onTap: () => setState(() => _confidence = null)),
            if (sure > 0)
              OhtliChoiceChip(
                  label: 'Seguros · $sure',
                  icon: Icons.verified_outlined,
                  selected: _confidence == 'seguro',
                  onTap: () => setState(() => _confidence = _confidence == 'seguro' ? null : 'seguro')),
            if (maybe > 0)
              OhtliChoiceChip(
                  label: 'Quizá · $maybe',
                  icon: Icons.help_outline_rounded,
                  selected: _confidence == 'quiza',
                  onTap: () => setState(() => _confidence = _confidence == 'quiza' ? null : 'quiza')),
          ]),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = OhtliSettings.instance.isDarkMode ? const Color(0xFF121214) : OhtliColors.cloudDancer;
    if (!widget.isAdmin()) {
      return Scaffold(
        backgroundColor: bg,
        appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: GoogleFonts.inter(color: OhtliColors.onyx))),
      );
    }
    final Widget body;
    if (_error != null) {
      body = Padding(
        padding: const EdgeInsets.all(20),
        child: OhtliEmptyState(
          icon: Icons.cloud_off_rounded,
          color: OhtliColors.warning,
          title: 'No se pudieron cargar los duplicados',
          message: friendlyError(_error!, fallback: 'El motor no respondió.'),
          action: OhtliSecondaryButton(compact: true, label: 'Reintentar', icon: Icons.refresh_rounded, onPressed: _load),
        ),
      );
    } else if (_groups == null) {
      body = const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal));
    } else {
      final items = _visible;
      body = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: items.length + 1,
              separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 18 : 14),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _header(),
                    if (items.isEmpty) ...[
                      const SizedBox(height: 24),
                      OhtliEmptyState(
                        icon: Icons.task_alt_rounded,
                        title: (_groups ?? const []).isEmpty
                            ? (_status == kMergePending ? 'No hay duplicados por revisar' : 'Todavía no hay ninguno')
                            : 'Ningún grupo coincide con el filtro',
                        message: _status == kMergePending
                            ? 'Cuando el Recolector proponga lugares que podrían ser el mismo, aparecen aquí.'
                            : 'Aquí quedan los grupos que ya decidiste.',
                      ),
                    ],
                  ]);
                }
                final g = items[i - 1];
                return MergeGroupCard(
                  key: ValueKey('merge_${g.id}'),
                  group: g,
                  busy: _busy.contains(g.id),
                  onDecide: g.status == kMergePending ? (d) => _decide(g, d) : null,
                  openUrl: _open,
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
        title: Text('Posibles duplicados', style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: PopupMenuButton<String>(
              tooltip: 'Qué grupos ver',
              initialValue: _status,
              onSelected: (v) {
                if (v == _status) return;
                setState(() {
                  _status = v;
                  _confidence = null;
                });
                _load();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: kMergePending, child: Text('Por revisar')),
                PopupMenuItem(value: kMergeMerged, child: Text('Fusionados')),
                PopupMenuItem(value: kMergeDistinct, child: Text('Distintos')),
              ],
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    switch (_status) {
                      kMergeMerged => 'Fusionados',
                      kMergeDistinct => 'Distintos',
                      _ => 'Por revisar',
                    },
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                const Icon(Icons.arrow_drop_down_rounded),
              ]),
            ),
          ),
        ],
      ),
      body: body,
    );
  }
}

/// Un grupo con su evidencia y las acciones. Tocar un lugar lo elige como el que se queda; en grupos
/// de tres o más, cada uno de los otros se puede dejar fuera («No es el mismo»).
class MergeGroupCard extends StatefulWidget {
  final MergeGroup group;
  final bool busy;
  final void Function(MergeDecision decision)? onDecide;
  final void Function(String url) openUrl;

  const MergeGroupCard({super.key, required this.group, required this.openUrl, this.busy = false, this.onDecide});

  @override
  State<MergeGroupCard> createState() => _MergeGroupCardState();
}

class _MergeGroupCardState extends State<MergeGroupCard> {
  String? _keep;
  final Set<String> _notSame = {};

  @override
  void initState() {
    super.initState();
    // La sugerencia del motor (verificado, más retroalimentación, más datos) viene preelegida.
    _keep = widget.group.kept ?? widget.group.suggestedKeep;
  }

  MergeGroup get g => widget.group;
  bool get _decided => widget.onDecide == null;

  List<String> get _merge => [
        for (final p in g.alive)
          if (p.poiId != _keep && !_notSame.contains(p.poiId) && !(_keep != null && g.nested(p.poiId, _keep!))) p.poiId,
      ];

  String _nameOf(String poiId) {
    final p = g.place(poiId);
    return p == null || p.name.isEmpty ? poiId : p.name;
  }

  /// Categoría y usos del recinto, sin repetir.
  static String _kinds(MergePlace p) {
    final labels = <String>[if (p.category.isNotEmpty) mergeCategoryLabel(p.category)];
    for (final u in p.usos) {
      final l = mergeCategoryLabel(u);
      if (l != 'Punto de Interés' && !labels.contains(l)) labels.add(l);
    }
    return labels.join(' · ');
  }

  /// Datos que tienen los que se fusionan y el que se queda no.
  List<String> _wouldGain(String keep) {
    final own = g.place(keep)?.fields.toSet() ?? {};
    final out = <String>[];
    for (final id in _merge) {
      for (final f in g.place(id)?.fields ?? const <String>[]) {
        if (!own.contains(f) && !out.contains(f)) out.add(f);
      }
    }
    return out;
  }

  String _distanceTo(MergePlace p) {
    if (_keep == null || p.poiId == _keep) return '';
    for (final d in g.distances) {
      if ((d.a == p.poiId && d.b == _keep) || (d.b == p.poiId && d.a == _keep)) return 'A ${d.meters.round()} m del que se queda';
    }
    return '';
  }

  static String _date(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    return d == null ? '' : '${d.day}/${d.month}/${d.year}';
  }

  Widget _confidencePill() {
    final sure = g.isSure;
    final color = sure ? OhtliColors.stormyTeal : OhtliColors.accent;
    final label = sure ? 'Seguro' : (g.confidence == 'quiza' ? 'Quizá' : humanizeKey(g.confidence));
    if (label.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(30)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(sure ? Icons.verified_outlined : Icons.help_outline_rounded, size: 14, color: color),
        const SizedBox(width: 5),
        Text(label, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w800, color: color)),
      ]),
    );
  }

  Widget _link(String label, IconData icon, String url) => InkWell(
        onTap: () => widget.openUrl(url),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: OhtliColors.stormyTeal),
            const SizedBox(width: 4),
            Text(label,
                style: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.stormyTeal, decoration: TextDecoration.underline)),
          ]),
        ),
      );

  /// Un lugar que ya no está en el catálogo: solo su id (el motor no manda más).
  Widget _missingTile(MergePlace p) => OhtliSurface(
        key: ValueKey('merge_place_${p.poiId}'),
        padding: const EdgeInsets.all(16),
        radius: 20,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.block_rounded, size: 18, color: OhtliColors.subtleText),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Ya no está en el catálogo',
                  style: GoogleFonts.outfit(fontSize: 15.5, fontWeight: FontWeight.w800, color: OhtliColors.subtleText)),
            ),
          ]),
          const SizedBox(height: 6),
          SelectableText(p.poiId, style: GoogleFonts.robotoMono(fontSize: 11, color: OhtliColors.subtleText)),
        ]),
      );

  Widget _placeTile(MergePlace p) {
    if (p.missing) return _missingTile(p);
    final isKeep = _keep == p.poiId;
    final out = p.isOut;
    final excluded = out || _notSame.contains(p.poiId);
    final canPick = !_decided && !widget.busy && !out;
    final gain = isKeep ? _wouldGain(p.poiId) : const <String>[];
    final dist = _distanceTo(p);
    final kinds = _kinds(p);
    final meta = [
      if (kinds.isNotEmpty) kinds,
      if (p.alcaldia.isNotEmpty) p.alcaldia,
    ].join(' · ');
    // Recinto y lo de adentro (el restaurante del MUAC): no se fusiona con el que se queda
    final nestedWithKeep = !isKeep && _keep != null && g.nested(p.poiId, _keep!);
    final source = mergeSourceLabel(p.sourceKey);
    return Opacity(
      opacity: excluded ? 0.55 : 1,
      child: OhtliSurface(
        key: ValueKey('merge_place_${p.poiId}'),
        padding: const EdgeInsets.all(16),
        radius: 20,
        selected: isKeep,
        onTap: canPick ? () => setState(() {
              _keep = p.poiId;
              _notSame.remove(p.poiId);
            }) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(isKeep ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                size: 20, color: isKeep ? OhtliColors.stormyTeal : OhtliColors.subtleText),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name.isEmpty ? p.poiId : p.name,
                    style: GoogleFonts.outfit(fontSize: 16.5, fontWeight: FontWeight.w800, color: OhtliColors.onyx, height: 1.2)),
                if (meta.isNotEmpty)
                  Text(meta, style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText, height: 1.4)),
              ]),
            ),
            if (isKeep)
              Text('Se queda', style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w800, color: OhtliColors.stormyTeal)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (source.isNotEmpty) EvidencePill(icon: Icons.source_outlined, label: source),
            if (out) EvidencePill(icon: Icons.block_rounded, label: 'Ya salió del catálogo'),
            if (p.verified == true) EvidencePill(icon: Icons.how_to_reg_outlined, label: 'Verificado por una persona'),
            if (p.feedback != null) EvidencePill(icon: Icons.touch_app_outlined, label: '${p.feedback} señales de uso'),
          ]),
          if (p.dentroDe.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Está dentro de «${_nameOf(p.dentroDe)}»',
                key: ValueKey('merge_inside_${p.poiId}'),
                style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.onyx, fontWeight: FontWeight.w600, height: 1.4)),
          ],
          if (nestedWithKeep) ...[
            const SizedBox(height: 4),
            Text('Uno está dentro del otro: no se fusiona',
                key: ValueKey('merge_nested_${p.poiId}'),
                style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.accentText, fontWeight: FontWeight.w600, height: 1.4)),
          ],
          if (dist.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(dist, style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.subtleText, height: 1.4)),
          ],
          if (p.address.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(p.address, style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.onyx.withValues(alpha: 0.8), height: 1.4)),
          ],
          if (p.fields.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: 'Tiene: ', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                TextSpan(text: p.fields.map(mergeFieldLabel).join(', ')),
              ]),
              style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.onyx.withValues(alpha: 0.85), height: 1.4),
            ),
          ],
          if (gain.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Los otros tienen y este no: ${gain.map(mergeFieldLabel).join(', ')}',
                key: const ValueKey('merge_gain'),
                style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.accentText, height: 1.4, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 2, children: [
            if (p.hasLocation)
              _link('Ver en el mapa', Icons.map_outlined,
                  'https://www.openstreetmap.org/?mlat=${p.lat}&mlon=${p.lng}#map=19/${p.lat}/${p.lng}'),
            if (Uri.tryParse(p.sourceUrl)?.scheme.startsWith('http') ?? false) _link('Ver la fuente', Icons.open_in_new_rounded, p.sourceUrl),
            if (RegExp(r'^Q\d+$').hasMatch(p.wikidata))
              _link('Wikidata ${p.wikidata}', Icons.link_rounded, 'https://www.wikidata.org/wiki/${p.wikidata}'),
          ]),
          const SizedBox(height: 4),
          SelectableText(p.poiId, style: GoogleFonts.robotoMono(fontSize: 11, color: OhtliColors.subtleText)),
          if (g.alive.length > 2 && !isKeep && !out && !nestedWithKeep && !_decided) ...[
            const SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 28,
                height: 28,
                child: Checkbox(
                  key: ValueKey('merge_same_${p.poiId}'),
                  value: !excluded,
                  activeColor: OhtliColors.stormyTeal,
                  onChanged: widget.busy ? null : (v) => setState(() => v == true ? _notSame.remove(p.poiId) : _notSame.add(p.poiId)),
                ),
              ),
              const SizedBox(width: 4),
              Text('Es el mismo lugar', style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.onyx)),
            ]),
          ],
        ]),
      ),
    );
  }

  static String _agent(String key) => kAgentNames[key] ?? humanizeKey(key);

  /// «Lo propuso: Recolector» o «Lo propusieron: Recolector, Evaluador (2 veces)».
  String _proposers() {
    if (g.proposals.isEmpty) {
      final one = _agent(g.proposedBy);
      return one.isEmpty ? '' : 'Lo propuso: $one';
    }
    final times = <String, int>{};
    for (final p in g.proposals) {
      times[p.agent] = (times[p.agent] ?? 0) + p.times;
    }
    final names = [for (final e in times.entries) e.value > 1 ? '${_agent(e.key)} (${e.value} veces)' : _agent(e.key)];
    return '${times.length == 1 ? 'Lo propuso' : 'Lo propusieron'}: ${names.join(', ')}';
  }

  /// Lo que dijo cada agente además del detalle del grupo (p. ej. el juez del Evaluador).
  List<String> get _otherDetails => [
        for (final p in g.proposals)
          if (p.detail.isNotEmpty && p.detail != g.detail) '${_agent(p.agent)}: ${p.detail}',
      ];

  String _decisionText(String? keepName) {
    final base = switch (g.status) {
      kMergeMerged => 'Fusionado: se quedó «${keepName ?? 'sin dato'}».',
      kMergeDistinct => 'No son el mismo lugar.',
      _ => '',
    };
    final date = _date(g.decidedAt);
    final uses = g.keptUses == null || g.keptUses!.isEmpty ? '' : 'Usos: ${g.keptUses!.map(mergeCategoryLabel).toSet().join(', ')}';
    return [base, date, uses, if (g.note.isNotEmpty) 'Nota: ${g.note}'].where((x) => x.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final proposer = _proposers();
    final date = _date(g.proposedAt);
    final evidence = <Widget>[
      if (g.maxDistance != null)
        EvidencePill(
            icon: Icons.straighten_rounded,
            label: g.places.length > 2 ? 'hasta ${g.maxDistance!.round()} m entre ellos' : 'a ${g.maxDistance!.round()} m'),
      if (g.nameSimilarity != null)
        EvidencePill(icon: Icons.spellcheck_rounded, label: 'nombre ${(g.nameSimilarity! * 100).round()} % parecido'),
      if (g.inAlternatives != null && g.inAlternatives! > 0)
        EvidencePill(
            icon: Icons.alt_route_rounded,
            label: g.inAlternatives == 1 ? 'juntos en 1 alternativa' : 'juntos en ${g.inAlternatives} alternativas'),
    ];
    final keepName = _keep == null ? null : (g.place(_keep!)?.name ?? _keep);
    final merge = _merge;
    return OhtliSurface(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _confidencePill(),
          if (g.reason.isNotEmpty)
            Text(mergeReasonLabel(g.reason), style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
          Text('· ${g.places.length} lugares', style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText)),
        ]),
        if (g.detail.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(g.detail, style: OhtliUi.body(size: 13.5)),
        ],
        if (proposer.isNotEmpty || date.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text([if (proposer.isNotEmpty) proposer, if (date.isNotEmpty) date].join(' · '),
              style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.subtleText)),
        ],
        if (g.severalUses)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(key: const ValueKey('merge_varios_usos'), children: [
              Icon(Icons.layers_outlined, size: 15, color: OhtliColors.accentText),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Mismo recinto, varios usos: al fusionar se conservan los dos.',
                    style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.accentText)),
              ),
            ]),
          ),
        for (final d in _otherDetails)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(d, style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.subtleText, fontStyle: FontStyle.italic)),
          ),
        if (evidence.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: evidence),
        ],
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, c) {
          final tiles = [for (final p in g.places) _placeTile(p)];
          if (c.maxWidth < 620) {
            return Column(children: [
              for (final t in tiles) Padding(padding: const EdgeInsets.only(bottom: 10), child: t),
            ]);
          }
          return IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: tiles[i]),
              ],
            ]),
          );
        }),
        const SizedBox(height: 14),
        if (_decided)
          Text(
            _decisionText(keepName),
            key: const ValueKey('merge_decision'),
            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
          )
        else if (g.onlyNested)
          // Un recinto y lo que está dentro (dentro_de) no se ofrecen como fusión: solo «No son el mismo»
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Uno está dentro del otro: son lugares distintos.',
                key: const ValueKey('merge_only_nested'),
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
            OhtliSecondaryButton(
              key: const ValueKey('merge_distinct'),
              compact: true,
              icon: Icons.call_split_rounded,
              label: 'No son el mismo',
              onPressed: widget.busy ? null : () => widget.onDecide!(const MergeDecision.distinct()),
            ),
          ])
        else
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OhtliPrimaryButton(
              key: const ValueKey('merge_confirm'),
              compact: true,
              icon: Icons.merge_type_rounded,
              loading: widget.busy,
              label: g.alive.length < 2
                  ? 'Solo uno sigue en el catálogo'
                  : keepName == null
                      ? 'Elige cuál se queda'
                      : merge.isEmpty
                          ? 'Marca al menos otro como el mismo'
                          : 'Se queda «$keepName»',
              onPressed: keepName == null || merge.isEmpty || widget.busy
                  ? null
                  : () => widget.onDecide!(MergeDecision.merge(keep: _keep!, merge: merge)),
            ),
            OhtliSecondaryButton(
              key: const ValueKey('merge_distinct'),
              compact: true,
              icon: Icons.call_split_rounded,
              label: 'No son el mismo',
              onPressed: widget.busy ? null : () => widget.onDecide!(const MergeDecision.distinct()),
            ),
          ]),
      ]),
    );
  }
}

/// Píldora de evidencia con el estilo de OhtliMetaPill, pero el texto se ajusta si no cabe (tarjetas
/// angostas de grupos de tres o en el teléfono). Va siempre dentro de un Wrap con ancho acotado.
class EvidencePill extends StatelessWidget {
  final IconData icon;
  final String label;
  const EvidencePill({super.key, required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: OhtliColors.innerCardBg,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: OhtliColors.cardBorder, width: 0.8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: OhtliColors.accentText),
        const SizedBox(width: 6),
        Flexible(child: Text(label, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: OhtliColors.onyx))),
      ]),
    );
  }
}
