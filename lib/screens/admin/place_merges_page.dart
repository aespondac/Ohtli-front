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
/// de ese; no se borra nada) y, si el motor manda los valores, qué dato se queda de cada lugar;
/// «No son el mismo» (el grupo no se vuelve a proponer); o descartar lugares que no son un lugar.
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

  /// Descartados que se devolvieron al catálogo en esta sesión («grupo/poi_id» → sigue fuera del
  /// catálogo por otra razón, según el motor).
  final Map<String, bool> _restored = {};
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

  String _nameIn(MergeGroup g, String poiId) {
    final p = g.place(poiId);
    return p == null || p.name.isEmpty ? poiId : p.name;
  }

  /// ««Uno» sale del catálogo completo» o «2 lugares salen del catálogo completos».
  String _discardText(MergeGroup g, List<String> ids) => ids.length == 1
      ? '«${_nameIn(g, ids.first)}» sale del catálogo completo.'
      : '${ids.length} lugares salen del catálogo completos.';

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: OhtliColors.cardBg,
        title: Text(title, style: OhtliUi.title(size: 20)),
        content: Text(body, style: OhtliUi.body(size: 14)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          OhtliPrimaryButton(compact: true, label: action, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _decide(MergeGroup g, MergeDecision d) async {
    if (d.action == kMergeActionMerge) {
      final copied = [for (final e in d.fields.entries) '${mergeFieldLabel(e.key)} de «${_nameIn(g, e.value)}»'];
      final ok = await _confirm(
        '¿Fusionar en «${_nameIn(g, d.keep!)}»?',
        (d.merge.length == 1
                ? 'El otro lugar sale del catálogo como duplicado de este. No se borra nada.'
                : 'Los otros ${d.merge.length} lugares salen del catálogo como duplicados de este. No se borra nada.') +
            (g.severalUses ? ' Se conservan los usos de los dos.' : '') +
            (copied.isEmpty ? '' : ' Se copian: ${copied.join(', ')}.') +
            (d.discard.isEmpty ? '' : ' ${_discardText(g, d.discard)}'),
        'Fusionar',
      );
      if (!ok) return;
    } else if (d.action == kMergeActionDistinct && d.discard.isNotEmpty) {
      final ok = await _confirm(
        d.discard.length == 1 ? '¿Descartar «${_nameIn(g, d.discard.first)}»?' : '¿Descartar ${d.discard.length} lugares?',
        '${_discardText(g, d.discard)} Es para lo que no es un lugar o ya no existe. Los demás quedan como '
            'lugares distintos. No se borra nada.',
        'Descartar',
      );
      if (!ok) return;
    } else if (d.action == kMergeActionDiscard) {
      final n = g.alive.length;
      final ok = await _confirm(
        n == 1 ? '¿Descartar el lugar?' : '¿Descartar los $n lugares?',
        'Ninguno sirve: ${n == 1 ? 'sale' : 'todos salen'} del catálogo completos, no como duplicados. '
            'Es para lo que no es un lugar o ya no existe. No se borra nada.',
        'Descartar todos',
      );
      if (!ok) return;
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
      // Lo que el motor dice que hizo; si no lo dice, no se da por hecho
      final copied = mergeListFrom(res['campos_copiados']);
      final copiedText = d.fields.isEmpty
          ? ''
          : copied == null
              ? ' El motor no confirmó los datos copiados.'
              : (copied.isEmpty ? ' No se copió ningún dato.' : ' Se copiaron: ${copied.map(mergeFieldLabel).join(', ')}.');
      final gone = mergeListFrom(res['descartados']);
      final goneText = d.discard.isEmpty && d.action != kMergeActionDiscard
          ? ''
          : gone == null
              ? ' El motor no confirmó cuáles salieron.'
              : gone.isEmpty
                  ? ''
                  : (gone.length == 1 ? ' Se descartó «${_nameIn(g, gone.first)}».' : ' Se descartaron ${gone.length} lugares.');
      _toast(switch (d.action) {
        kMergeActionMerge => 'Listo: se queda «${_nameIn(g, d.keep!)}».$copiedText$goneText$usesText$extra',
        kMergeActionDiscard => 'Listo: grupo descartado.$goneText',
        _ => 'Listo: no son el mismo; no se volverá a proponer.$goneText',
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy.remove(g.id));
      _toast(friendlyError(e, fallback: 'No se pudo guardar la decisión.'), error: true);
    }
  }

  Future<void> _restore(MergeGroup g, String poiId) async {
    final ok = await _confirm(
      '¿Devolver «${_nameIn(g, poiId)}» al catálogo?',
      'Vuelve como estaba antes de descartarlo. El grupo no se reabre.',
      'Restaurar',
    );
    if (!ok) return;
    setState(() => _busy.add(g.id));
    try {
      final res = await widget.api.restore(g.id, poiId);
      if (!mounted) return;
      setState(() {
        _busy.remove(g.id);
        _restored['${g.id}/$poiId'] = res['excluido'] == true;
      });
      _toast(res['excluido'] == true
          ? 'Se deshizo el descarte de «${_nameIn(g, poiId)}», pero ya estaba fuera del catálogo por otra razón.'
          : 'Listo: «${_nameIn(g, poiId)}» volvió al catálogo.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy.remove(g.id));
      _toast(friendlyError(e, fallback: 'No se pudo restaurar el lugar.'), error: true);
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
            kMergeDiscarded => 'Grupos que descartaste: sus lugares salieron del catálogo completos.',
            _ => 'Lugares que el Recolector cree que son el mismo. Revisa la evidencia, elige cuál se queda y qué '
                'datos conserva, márcalos como distintos o descarta los que no son un lugar. No se borra nada.',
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
                  onRestore: g.status == kMergePending ? null : (poiId) => _restore(g, poiId),
                  restoredHere: {
                    for (final r in _restored.entries)
                      if (r.key.startsWith('${g.id}/')) r.key.substring(g.id.length + 1): r.value,
                  },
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
                PopupMenuItem(value: kMergeDiscarded, child: Text('Descartados')),
              ],
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    switch (_status) {
                      kMergeMerged => 'Fusionados',
                      kMergeDistinct => 'Distintos',
                      kMergeDiscarded => 'Descartados',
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

/// Un grupo con su evidencia y las acciones. Tocar un lugar lo elige como el que se queda; cada uno de
/// los otros «Es el mismo» (se fusiona), «Es otro lugar» (queda aparte) o se descarta (sale del
/// catálogo completo). Con los valores del motor, se elige de qué lugar se queda cada dato.
class MergeGroupCard extends StatefulWidget {
  final MergeGroup group;
  final bool busy;
  final void Function(MergeDecision decision)? onDecide;
  final void Function(String url) openUrl;

  /// Devuelve al catálogo un lugar descartado (solo en grupos ya decididos).
  final void Function(String poiId)? onRestore;

  /// Los que se restauraron desde que se cargó la lista (→ si siguen fuera por otra razón).
  final Map<String, bool> restoredHere;

  const MergeGroupCard(
      {super.key,
      required this.group,
      required this.openUrl,
      this.busy = false,
      this.onDecide,
      this.onRestore,
      this.restoredHere = const {}});

  @override
  State<MergeGroupCard> createState() => _MergeGroupCardState();
}

/// Qué es cada lugar respecto al que se queda.
const String _kRoleSame = 'same';
const String _kRoleOther = 'other';
const String _kRoleDiscard = 'discard';

class _MergeGroupCardState extends State<MergeGroupCard> {
  String? _keep;

  /// Lo que la persona eligió para cada uno de los otros (sin elegir: «Es el mismo»).
  final Map<String, String> _role = {};

  /// De qué lugar se queda cada dato (campo → poi_id), solo lo que la persona cambió.
  final Map<String, String> _chosen = {};

  @override
  void initState() {
    super.initState();
    // La sugerencia del motor (verificado, más retroalimentación, más datos) viene preelegida.
    _keep = widget.group.kept ?? widget.group.suggestedKeep;
  }

  MergeGroup get g => widget.group;
  bool get _decided => widget.onDecide == null;

  /// El papel de [p]: lo elegido o «Es el mismo»; uno dentro del que se queda nunca se fusiona.
  String _roleOf(MergePlace p) {
    final r = _role[p.poiId];
    if (r == _kRoleDiscard) return r!;
    if (r == _kRoleOther || (_keep != null && g.nested(p.poiId, _keep!))) return _kRoleOther;
    return _kRoleSame;
  }

  List<String> get _merge => [
        for (final p in g.alive)
          if (p.poiId != _keep && _roleOf(p) == _kRoleSame) p.poiId,
      ];

  List<String> get _discarding => [
        for (final p in g.alive)
          if (p.poiId != _keep && _roleOf(p) == _kRoleDiscard) p.poiId,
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
    // Lo que se acaba de restaurar ya volvió, salvo que el motor diga que sigue fuera por otra razón
    final out = p.isOut && widget.restoredHere[p.poiId] != false;
    final role = isKeep || out ? null : _roleOf(p);
    final excluded = out || (_keep != null && role != null && role != _kRoleSame);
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
    return OhtliSurface(
      key: ValueKey('merge_place_${p.poiId}'),
      padding: const EdgeInsets.all(16),
      radius: 20,
      selected: isKeep,
      onTap: canPick ? () => setState(() {
            _keep = p.poiId;
            _role.remove(p.poiId);
          }) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Lo que no se fusiona se ve atenuado; sus opciones no, para que se lea cuál está elegida
        Opacity(
          opacity: excluded ? 0.55 : 1,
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
              if (_decided && g.discarded.contains(p.poiId))
                _isRestored(p.poiId)
                    ? EvidencePill(icon: Icons.restore_rounded, label: 'Restaurado')
                    : EvidencePill(icon: Icons.delete_outline_rounded, label: 'Descartado'),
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
          ]),
        ),
        if (_decided && widget.onRestore != null && g.discarded.contains(p.poiId) && !_isRestored(p.poiId)) ...[
          const SizedBox(height: 8),
          OhtliSecondaryButton(
            key: ValueKey('merge_restore_${p.poiId}'),
            compact: true,
            icon: Icons.restore_rounded,
            label: 'Restaurar',
            onPressed: widget.busy ? null : () => widget.onRestore!(p.poiId),
          ),
        ],
        if (role != null && _keep != null && !_decided) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (!nestedWithKeep)
              _roleChip(p, _kRoleSame, 'Es el mismo', Icons.merge_type_rounded, role),
            _roleChip(p, _kRoleOther, 'Es otro lugar', Icons.call_split_rounded, role),
            _roleChip(p, _kRoleDiscard, 'Descartar', Icons.delete_outline_rounded, role),
          ]),
          if (role == _kRoleDiscard) ...[
            const SizedBox(height: 6),
            Text('Sale del catálogo completo: no es un lugar o ya no existe.',
                key: ValueKey('merge_discard_note_${p.poiId}'),
                style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.warning, fontWeight: FontWeight.w600, height: 1.4)),
          ],
        ],
      ]),
    );
  }

  Widget _roleChip(MergePlace p, String value, String label, IconData icon, String current) {
    final selected = current == value;
    final color = value == _kRoleDiscard ? OhtliColors.warning : OhtliColors.stormyTeal;
    return InkWell(
      key: ValueKey('merge_role_${p.poiId}_$value'),
      borderRadius: BorderRadius.circular(30),
      onTap: widget.busy ? null : () => setState(() => _role[p.poiId] = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.14) : OhtliColors.innerCardBg,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: selected ? color : OhtliColors.cardBorder, width: selected ? 1.4 : 0.8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: selected ? color : OhtliColors.subtleText),
          const SizedBox(width: 5),
          Text(label,
              style: GoogleFonts.inter(
                  fontSize: 12, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? color : OhtliColors.onyx)),
        ]),
      ),
    );
  }

  /// Una opción de un dato: el valor y de qué lugar viene.
  Widget _fieldOption(String field, String src, bool selected) {
    final p = g.place(src);
    final value = p?.valueOf(field);
    final text = value == null ? 'Sin dato' : mergeValueText(field, value);
    final url = value is String && (Uri.tryParse(value)?.scheme.startsWith('http') ?? false) ? value : null;
    return InkWell(
      key: ValueKey('merge_field_${field}_$src'),
      borderRadius: BorderRadius.circular(14),
      onTap: widget.busy ? null : () => setState(() => _chosen[field] = src),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: selected ? OhtliColors.stormyTeal.withValues(alpha: 0.10) : OhtliColors.innerCardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? OhtliColors.stormyTeal : OhtliColors.cardBorder, width: selected ? 1.4 : 0.8),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                size: 17, color: selected ? OhtliColors.stormyTeal : OhtliColors.subtleText),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: value == null ? FontWeight.w500 : FontWeight.w600,
                      fontStyle: value == null ? FontStyle.italic : FontStyle.normal,
                      color: value == null ? OhtliColors.subtleText : OhtliColors.onyx)),
              const SizedBox(height: 2),
              Text(
                  [
                    src == _keep ? 'El que se queda' : 'De «${_nameOf(src)}»',
                    if (value != null && (p?.valueSources[field] ?? '').isNotEmpty)
                      'fuente: ${mergeValueSourceLabel(p!.valueSources[field]!)}',
                  ].join(' · '),
                  style: GoogleFonts.inter(fontSize: 11.5, color: OhtliColors.subtleText)),
            ]),
          ),
          if (url != null)
            IconButton(
              tooltip: 'Abrir',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: () => widget.openUrl(url),
              icon: const Icon(Icons.open_in_new_rounded, color: OhtliColors.stormyTeal),
            ),
        ]),
      ),
    );
  }

  /// «DATOS QUE SE QUEDAN»: un renglón por dato que cambia entre el que se queda y los que se
  /// fusionan; se elige de qué lugar se queda. Por omisión, el del que se queda o, si no lo tiene, el
  /// primero que lo tenga.
  Widget _fieldsSection(List<String> merge) {
    final keep = _keep!;
    final fields = mergeChoiceFields(g, keep, merge);
    final sources = [
      for (final p in g.places)
        if (p.poiId == keep || merge.contains(p.poiId)) p.poiId,
    ];
    return Column(key: const ValueKey('merge_fields'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('DATOS QUE SE QUEDAN', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
      const SizedBox(height: 4),
      Text(
        fields.isEmpty
            ? 'Los que se fusionan no traen ningún dato distinto del que se queda.'
            : 'Elige de qué lugar se queda cada dato. Solo aparecen los que cambian.',
        style: OhtliUi.body(size: 12.5),
      ),
      for (final f in fields) ...[
        const SizedBox(height: 12),
        Text(_capitalize(mergeFieldLabel(f)),
            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (context, c) {
          final current = mergeFieldSource(g, f, keep, merge, _chosen);
          final own = g.place(keep)?.valueOf(f);
          // Un valor igual al del que se queda no es otra opción
          final options = [
            for (final src in sources)
              if (src == keep ||
                  (g.place(src)?.valueOf(f) != null && !mergeSameValue(f, g.place(src)!.valueOf(f), own)))
                _fieldOption(f, src, current == src),
          ];
          if (c.maxWidth < 620) {
            return Column(children: [
              for (final o in options) Padding(padding: const EdgeInsets.only(bottom: 6), child: o),
            ]);
          }
          return IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: options[i]),
              ],
            ]),
          );
        }),
      ],
    ]);
  }

  bool _isRestored(String poiId) => g.restored.contains(poiId) || widget.restoredHere.containsKey(poiId);

  static String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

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
      kMergeDiscarded => 'Descartados: salieron del catálogo.',
      _ => '',
    };
    final date = _date(g.decidedAt);
    final uses = g.keptUses == null || g.keptUses!.isEmpty ? '' : 'Usos: ${g.keptUses!.map(mergeCategoryLabel).toSet().join(', ')}';
    final copied = g.copiedFields.isEmpty
        ? ''
        : 'Datos de otros: ${[for (final e in g.copiedFields.entries) '${mergeFieldLabel(e.key)} de «${_nameOf(e.value)}»'].join(', ')}';
    final gone = g.discarded.isEmpty || g.status == kMergeDiscarded
        ? ''
        : 'Descartado: ${g.discarded.map((id) => '«${_nameOf(id)}»').join(', ')}';
    final back = [for (final id in g.discarded) if (_isRestored(id)) '«${_nameOf(id)}»'];
    return [
      base,
      date,
      uses,
      copied,
      gone,
      if (back.isNotEmpty) 'Volvió al catálogo: ${back.join(', ')}',
      if (g.note.isNotEmpty) 'Nota: ${g.note}',
    ].where((x) => x.isNotEmpty).join(' · ');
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
    final discarding = _discarding;
    final discardAll = OhtliSecondaryButton(
      key: const ValueKey('merge_discard_all'),
      compact: true,
      icon: Icons.delete_sweep_outlined,
      label: 'Descartar todos',
      onPressed: widget.busy ? null : () => widget.onDecide!(const MergeDecision.discardAll()),
    );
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
        if (!_decided && _keep != null && merge.isNotEmpty && g.hasValues) ...[
          const SizedBox(height: 18),
          _fieldsSection(merge),
        ],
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
            discardAll,
          ])
        else
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OhtliPrimaryButton(
              key: const ValueKey('merge_confirm'),
              compact: true,
              icon: merge.isEmpty && discarding.isNotEmpty ? Icons.delete_outline_rounded : Icons.merge_type_rounded,
              loading: widget.busy,
              label: g.alive.length < 2
                  ? 'Solo uno sigue en el catálogo'
                  : keepName == null
                      ? 'Elige cuál se queda'
                      : merge.isNotEmpty
                          ? 'Se queda «$keepName»'
                          : discarding.isNotEmpty
                              ? (discarding.length == 1
                                  ? 'Descartar «${_nameOf(discarding.first)}»'
                                  : 'Descartar ${discarding.length} lugares')
                              : 'Marca al menos otro como el mismo',
              onPressed: keepName == null || (merge.isEmpty && discarding.isEmpty) || widget.busy
                  ? null
                  : () => widget.onDecide!(merge.isEmpty
                      ? MergeDecision.distinct(discard: discarding)
                      : MergeDecision.merge(
                          keep: _keep!,
                          merge: merge,
                          fields: g.hasValues ? mergeFieldsToSend(g, _keep!, merge, _chosen) : const {},
                          discard: discarding,
                        )),
            ),
            OhtliSecondaryButton(
              key: const ValueKey('merge_distinct'),
              compact: true,
              icon: Icons.call_split_rounded,
              label: 'No son el mismo',
              onPressed: widget.busy ? null : () => widget.onDecide!(MergeDecision.distinct(discard: discarding)),
            ),
            discardAll,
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
