import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/admin.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';

/// Lugares fuera del catálogo (solo superusuario): los que sacaron el administrador («Posibles
/// duplicados», un reporte de «No existe», «Lugares por verificar») o el Recolector (curación del
/// 13-nov, fuera de la CDMX, auditoría del 4-dic). Siguen en /pois con curation.excluded; aquí se
/// buscan, se ve por qué salieron y se devuelven al catálogo. Motor: agents/recolector/limbo.py
/// (GET /v1/admin/limbo, POST /v1/admin/limbo/{poi_id}/devolver).
class LimboPage extends StatefulWidget {
  /// Para probarla sin el motor.
  final Future<Map<String, dynamic>> Function()? loader;
  final Future<Map<String, dynamic>> Function(String poiId, String note)? giveBack;

  const LimboPage({super.key, this.loader, this.giveBack});

  @override
  State<LimboPage> createState() => _LimboPageState();
}

/// Quién lo sacó: el administrador o el Recolector (motor: limbo.motivo_de).
const kLimboWho = <(String?, String)>[(null, 'Todos'), ('admin', 'Administrador'), ('recolector', 'Recolector')];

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

/// ¿Entra en la búsqueda? Todas las palabras de [q] en el nombre, el poi_id, la alcaldía, la categoría,
/// el motivo o su detalle (sin acentos ni mayúsculas), de [who] y del [reason] pedidos.
bool limboMatches(Map<String, dynamic> p, {String q = '', String? who, String? reason}) {
  if (who != null && p['quien'] != who) return false;
  if (reason != null && p['motivo'] != reason) return false;
  final words = _plain(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  if (words.isEmpty) return true;
  final dup = p['duplicate_of'] is Map ? (p['duplicate_of'] as Map)['name'] : null;
  final text = _plain([p['name'], p['poi_id'], p['alcaldia'], p['category'], p['motivo_texto'], p['detalle'], dup].where((x) => x != null).join(' '));
  return words.every(text.contains);
}

/// La evidencia del motivo en una línea (texto, o las claves con valor de un mapa; sin el respaldo).
String limboEvidenceText(dynamic e) {
  if (e == null) return '';
  if (e is Map) {
    return [
      for (final entry in e.entries)
        if (entry.value != null && '${entry.value}'.trim().isNotEmpty && entry.key != 'respaldo') '${entry.key}: ${entry.value}',
    ].join(' · ');
  }
  return '$e'.trim();
}

/// Cuándo salió: «5 dic 2026» (sin fecha en la curación del 13-nov: «13 nov 2026 (curación)»).
String limboWhenText(Map<String, dynamic> p) {
  final d = DateTime.tryParse('${p['excluded_at'] ?? ''}')?.toLocal();
  const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  if (d != null) return '${d.day} ${months[d.month - 1]} ${d.year}';
  if (p['version'] == '2026-11-13') return '13 nov 2026 (curación)';
  return '';
}

class _LimboPageState extends State<LimboPage> {
  static const _page = 50;
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>>? _places;
  Map<String, String> _reasons = const {};
  Object? _error;
  String _query = '';
  String? _who;
  String? _reason;
  int _shown = _page;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final res = await (widget.loader ?? () => PoiSuggestionService.getAdmin('/v1/admin/limbo'))();
      if (!mounted) return;
      setState(() {
        _places = [for (final e in (res['places'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
        _reasons = {for (final e in (res['motivos'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'};
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? OhtliColors.warning : OhtliColors.stormyTeal));
  }

  Future<void> _giveBack(Map<String, dynamic> p) async {
    // Sin controlador que haya que desechar: el campo guarda su texto y lo avisa (desecharlo al cerrar
    // rompía el campo mientras el diálogo se anima al salir).
    var note = '';
    final dup = p['duplicate_of'] is Map ? Map<String, dynamic>.from(p['duplicate_of'] as Map) : null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Devolver ${p['name'] ?? p['poi_id']} al catálogo?', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Vuelve a aparecer en la app, en la búsqueda y en las recomendaciones. Por qué había salido queda registrado.',
                style: GoogleFonts.inter(fontSize: 13),
              ),
              if (dup != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Estaba como duplicado de «${dup['name'] ?? dup['poi_id']}»: quedarán como lugares distintos y se verán los dos.',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
              if (p['motivo'] == 'fuera_de_cdmx') ...[
                const SizedBox(height: 8),
                Text('Salió por estar fuera de la CDMX.', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => note = v,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Por qué (queda en el registro)', border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton.icon(
            key: const ValueKey('confirm_give_back'),
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white),
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Devolver al catálogo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final id = '${p['poi_id']}';
    setState(() => _busy.add(id));
    try {
      await (widget.giveBack ??
          (String poiId, String n) => PoiSuggestionService.postAdmin('/v1/admin/limbo/${Uri.encodeComponent(poiId)}/devolver', {'nota': n.trim()}))(id, note);
      if (!mounted) return;
      setState(() => _places?.removeWhere((x) => x['poi_id'] == id));
      _toast('${p['name'] ?? id} volvió al catálogo.');
    } catch (e) {
      _toast(friendlyError(e, fallback: 'No se pudo devolver. Intenta de nuevo.'), error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Widget _chips(String label, List<(String?, String)> options, String? value, ValueChanged<String?> onChanged) => Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(width: 72, child: Text(label, style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.subtleText))),
          for (final (v, l) in options) OhtliChoiceChip(label: l, selected: v == value, onTap: () => onChanged(v)),
        ],
      );

  Widget _card(Map<String, dynamic> p) {
    final id = '${p['poi_id']}';
    final dup = p['duplicate_of'] is Map ? Map<String, dynamic>.from(p['duplicate_of'] as Map) : null;
    final evidence = limboEvidenceText(p['evidencia']);
    final when = limboWhenText(p);
    final meta = [p['category'], p['alcaldia'], id].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
    return OhtliSurface(
      radius: 16,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${p['name'] ?? id}', style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                    const SizedBox(height: 2),
                    Text(meta, style: OhtliUi.body(size: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _busy.contains(id)
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: OhtliColors.stormyTeal))
                  : OhtliSecondaryButton(label: 'Devolver al catálogo', icon: Icons.restore_rounded, compact: true, onPressed: () => _giveBack(p)),
            ],
          ),
          const SizedBox(height: 8),
          Text.rich(TextSpan(children: [
            TextSpan(
              text: '${p['motivo_texto'] ?? p['motivo']}',
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: OhtliColors.warningText),
            ),
            if (p['detalle'] != null) TextSpan(text: ': ${p['detalle']}', style: GoogleFonts.inter(fontSize: 13, color: OhtliColors.onyx)),
            if (dup != null)
              TextSpan(text: ' de «${dup['name'] ?? dup['poi_id']}»', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
          ])),
          const SizedBox(height: 4),
          Text(
            'Lo sacó: ${p['quien'] == 'admin' ? 'el administrador' : 'el Recolector'}${when.isEmpty ? '' : ' · $when'}',
            style: OhtliUi.body(size: 12),
          ),
          if (evidence.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(evidence, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12, fontStyle: FontStyle.italic, color: OhtliColors.subtleText)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loader == null && !isSuperUser()) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: GoogleFonts.inter())),
      );
    }
    final all = _places;
    final Widget body;
    if (all == null && _error == null) {
      body = const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal));
    } else if (all == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(friendlyError(_error!, fallback: 'No se pudo cargar la lista.'), style: GoogleFonts.inter()),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _load, child: const Text('Reintentar')),
        ]),
      );
    } else {
      final byWho = all.where((p) => limboMatches(p, q: _query, reason: _reason)).toList();
      final list = byWho.where((p) => _who == null || p['quien'] == _who).toList();
      final reasonCounts = <String, int>{};
      for (final p in all.where((p) => limboMatches(p, q: _query, who: _who))) {
        reasonCounts.update('${p['motivo']}', (n) => n + 1, ifAbsent: () => 1);
      }
      final reasons = reasonCounts.keys.toList()..sort((a, b) => reasonCounts[b]!.compareTo(reasonCounts[a]!));
      final shown = list.take(_shown).toList();
      final side = ((MediaQuery.sizeOf(context).width - 900) / 2).clamp(16.0, 4000.0);
      body = ListView(
        padding: EdgeInsets.fromLTRB(side, 8, side, 32),
        children: [
          Text(
            'Siguen guardados, pero no aparecen en la app ni en las recomendaciones. Devolver uno lo regresa al catálogo '
            'y deja registrado por qué había salido.',
            style: OhtliUi.body(size: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'Busca por nombre, alcaldía, motivo o poi_id',
              suffixIcon: _searchCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Borrar',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(() {
                        _searchCtrl.clear();
                        _query = '';
                        _shown = _page;
                      }),
                    ),
            ),
            onChanged: (t) => setState(() {
              _query = t.trim();
              _shown = _page;
            }),
          ),
          const SizedBox(height: 10),
          _chips('Lo sacó', [
            for (final (v, l) in kLimboWho) (v, v == null ? '$l (${byWho.length})' : '$l (${byWho.where((p) => p['quien'] == v).length})'),
          ], _who, (v) => setState(() {
            _who = v;
            _shown = _page;
          })),
          const SizedBox(height: 6),
          _chips('Motivo', [
            (null, 'Todos'),
            for (final r in reasons) (r, '${_reasons[r] ?? r} (${reasonCounts[r]})'),
            if (_reason != null && !reasons.contains(_reason)) (_reason, '${_reasons[_reason] ?? _reason} (0)'),
          ], _reason, (v) => setState(() {
            _reason = v;
            _shown = _page;
          })),
          const SizedBox(height: 12),
          Text('${list.length} de ${all.length} lugares fuera del catálogo',
              style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.subtleText)),
          const SizedBox(height: 8),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: OhtliEmptyState(icon: Icons.inventory_2_outlined, title: 'Nada por aquí', message: 'Ningún lugar fuera del catálogo coincide.'),
            ),
          for (final p in shown) Padding(padding: const EdgeInsets.only(bottom: 10), child: _card(p)),
          if (list.length > shown.length)
            Center(
              child: OutlinedButton(
                onPressed: () => setState(() => _shown += _page),
                child: Text('Ver ${(list.length - shown.length).clamp(0, _page)} más de ${list.length - shown.length}'),
              ),
            ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text('Lugares fuera del catálogo', style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh_rounded), onPressed: _load)],
      ),
      body: body,
    );
  }
}
