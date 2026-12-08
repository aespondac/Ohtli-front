import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/admin.dart';
import '../../services/contribution_titles.dart';
import '../../services/engine_poi_lookup.dart';
import '../../services/place_feedback_service.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';

/// Fotos donadas y reportes de lugares (solo superusuario). Aprobar una foto la vuelve la foto
/// del lugar. Los reportes solo se filtran aquí: se mandan a «Lugares por verificar» (donde se
/// comparan con la ficha y se decide), se rechazan o, si dicen que no existe, se eliminan del catálogo.
class PlaceFeedbackPage extends StatefulWidget {
  /// Solo fotos donadas ([kFeedbackPhoto]) o solo reportes ([kFeedbackReport]); null = las dos.
  final String? type;

  /// Dentro de la bandeja de administración (sin barra propia).
  final bool embedded;

  const PlaceFeedbackPage({super.key, this.type, this.embedded = false});

  @override
  State<PlaceFeedbackPage> createState() => _PlaceFeedbackPageState();
}

class _PlaceFeedbackPageState extends State<PlaceFeedbackPage> {
  final Map<String, String> _busy = {};
  bool _showReviewed = false;
  final Stream<List<PlaceFeedback>> _stream = PlaceFeedbackService.watchForReview();

  /// Reportes de «Está repetido» que esta bandeja ya intentó llevar a «Posibles duplicados».
  final Set<String> _routed = {};

  /// «Está repetido» va directo a «Posibles duplicados»: lo manda quien reporta. Los que quedaron
  /// pendientes sin intentarlo (reportes anteriores o un envío que falló) los lleva la bandeja al abrirse.
  void _routeDuplicates(List<PlaceFeedback> all) {
    if (!isSuperUser()) return;
    final todo = [
      for (final f in all)
        if (f.duplicateToRoute && _routed.add(f.id)) f
    ];
    if (todo.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var moved = 0;
      for (final f in todo) {
        try {
          final res = await PlaceFeedbackService.routeDuplicate(f.id);
          if (res['status'] == kFeedbackInDuplicates) moved++;
        } catch (_) {}
      }
      if (moved > 0 && mounted) {
        _toast(moved == 1
            ? 'Un reporte de «Está repetido» pasó a «Posibles duplicados».'
            : '$moved reportes de «Está repetido» pasaron a «Posibles duplicados».');
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // Catálogo de títulos al día y títulos pendientes para quien ya los había ganado (testers de
    // Labs, lugares sugeridos y aportes anteriores). Lo hace el motor, que puede escribir los de todos.
    if (isSuperUser()) _syncTitles();
  }

  Future<void> _syncTitles() async {
    await ContributionTitles.ensureCatalog();
    try {
      final res = await PoiSuggestionService.postAdmin('/v1/admin/titles/sync', const {});
      final granted = res['granted'] is Map ? (res['granted'] as Map).values.fold<int>(0, (a, b) => a + ((b as num?)?.toInt() ?? 0)) : 0;
      if (granted > 0) _toast('Se entregaron $granted títulos pendientes.');
    } catch (_) {}
  }

  Future<void> _run(PlaceFeedback f, String label, Future<void> Function() action, String done,
      {String Function()? extra}) async {
    setState(() => _busy[f.id] = label);
    try {
      await action();
      _toast(done + (extra?.call() ?? ''));
    } catch (e) {
      _toast(friendlyError(e, fallback: 'No se pudo completar. Intenta de nuevo.'), error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(f.id));
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? OhtliColors.warning : OhtliColors.stormyTeal),
    );
  }

  Future<void> _approvePhoto(PlaceFeedback f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Usar esta foto para ${f.poiName}?', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: Text('Reemplaza la foto del lugar para todos, con crédito a ${f.byName}.', style: GoogleFonts.inter(fontSize: 13.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white),
            child: const Text('Aprobar y reemplazar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(f, 'Aprobando…', () => PlaceFeedbackService.approvePhoto(f), 'Listo: ${f.poiName} ya tiene la foto nueva.');
  }

  /// La bandeja de reportes es solo un prefiltro: el reporte pasa a «Lugares por verificar», donde se ve la
  /// ficha completa con lo sugerido (antes y después) y se decide. Al decidir allá se le avisa a quien reportó.
  Future<void> _sendToReview(PlaceFeedback f) async {
    Map<String, dynamic> res = const {};
    await _run(f, 'Mandando a revisar…', () async {
      res = await PlaceFeedbackService.toReview(f);
    }, 'Listo: ${f.poiName} está en «Lugares por verificar».', extra: () {
      final suggested = res['sugerencias'] is List ? (res['sugerencias'] as List).length : 0;
      final what = suggested == 0
          ? ' No trae datos que proponer: revisa la ficha.'
          : ' Trae ${suggested == 1 ? 'un dato' : '$suggested datos'} para comparar con la ficha.';
      return what + duplicateOutcomeText(res['duplicado']);
    });
  }

  /// «No existe o no es un lugar»: saca el lugar del catálogo (con respaldo; se puede deshacer).
  Future<void> _removePlace(PlaceFeedback f) async {
    // Sin controlador que haya que desechar: desecharlo al cerrar rompía el campo durante la salida del diálogo.
    var note = f.note.isNotEmpty ? f.note : f.issues.map((i) => i.value).where((v) => v.trim().isNotEmpty).join(' · ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Eliminar ${f.poiName} del catálogo?', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Es para un lugar que no existe o que no es un lugar. Deja de aparecer en la app, en la búsqueda y en las '
                'recomendaciones. Se guarda un respaldo y se puede deshacer desde este reporte.',
                style: GoogleFonts.inter(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: note,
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
            key: const ValueKey('confirm_remove_place'),
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.accentFill, foregroundColor: Colors.white),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Eliminar del catálogo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(f, 'Eliminando del catálogo…', () => PlaceFeedbackService.removePlace(f, note: note),
        '${f.poiName} ya no está en el catálogo. El reporte quedó aprobado.');
  }

  Future<void> _restorePlace(PlaceFeedback f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Devolver ${f.poiName} al catálogo?', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: Text('Vuelve a aparecer en la app y en las recomendaciones como estaba antes de eliminarlo.', style: GoogleFonts.inter(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white),
            child: const Text('Devolver al catálogo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(f, 'Devolviendo al catálogo…', () => PlaceFeedbackService.restorePlace(f), '${f.poiName} volvió al catálogo.');
  }

  Future<void> _reject(PlaceFeedback f) async {
    // Sin controlador que haya que desechar: desecharlo al cerrar rompía el campo durante la salida del diálogo.
    var note = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(f.isPhoto ? '¿Rechazar la foto?' : '¿Rechazar el reporte?', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: TextField(
          onChanged: (v) => note = v,
          decoration: const InputDecoration(labelText: 'Motivo (se le muestra a quien la mandó)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.accentFill, foregroundColor: Colors.white),
            child: const Text('Rechazar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(f, 'Rechazando…', () => PlaceFeedbackService.reject(f, note: note), 'Rechazado.');
  }

  @override
  Widget build(BuildContext context) {
    if (!isSuperUser()) {
      return Scaffold(
        backgroundColor: OhtliColors.cloudDancer,
        appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: GoogleFonts.inter(color: OhtliColors.onyx))),
      );
    }
    final reviewedChip = FilterChip(
      label: Text('Ver revisados', style: GoogleFonts.inter(fontSize: 12.5)),
      selected: _showReviewed,
      onSelected: (v) => setState(() => _showReviewed = v),
    );
    final list = StreamBuilder<List<PlaceFeedback>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text(friendlyError(snap.error!, fallback: 'No se pudo cargar la bandeja.'), style: GoogleFonts.inter()));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal));
          _routeDuplicates(snap.data!);
          final items = snap.data!.where((f) => (widget.type == null || f.type == widget.type) && (_showReviewed || f.pending)).toList();
          if (items.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.task_alt_rounded, size: 48, color: OhtliColors.stormyTeal),
                  const SizedBox(height: 12),
                  Text('Nada por revisar', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                  const SizedBox(height: 4),
                  Text(switch (widget.type) {
                    kFeedbackPhoto => 'Aquí llegan las fotos que donan a los lugares.',
                    kFeedbackReport => 'Aquí llegan los reportes de datos de lugares.',
                    _ => 'Aquí llegan las fotos donadas y los reportes de lugares.',
                  }, style: OhtliUi.body(size: 13)),
                ],
              ),
            );
          }
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, i) {
                  final f = items[i];
                  return PlaceFeedbackCard(
                    feedback: f,
                    busyLabel: _busy[f.id],
                    onApprove: () => f.isPhoto ? _approvePhoto(f) : _sendToReview(f),
                    onReject: () => _reject(f),
                    onRemovePlace: () => _removePlace(f),
                    onRestorePlace: () => _restorePlace(f),
                  );
                },
              ),
            ),
          );
        },
      );
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 4), child: Align(alignment: Alignment.centerRight, child: reviewedChip)),
          Expanded(child: list),
        ],
      );
    }
    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text(switch (widget.type) {
          kFeedbackPhoto => 'Donaciones de fotos',
          kFeedbackReport => 'Reportes de lugares',
          _ => 'Fotos y reportes de lugares',
        }, style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        actions: [Padding(padding: const EdgeInsets.only(right: 12), child: reviewedChip)],
      ),
      body: list,
    );
  }
}

/// Un aporte en la bandeja. Público para probarlo.
class PlaceFeedbackCard extends StatelessWidget {
  const PlaceFeedbackCard({
    super.key,
    required this.feedback,
    required this.busyLabel,
    required this.onApprove,
    required this.onReject,
    this.onRemovePlace,
    this.onRestorePlace,
  });
  final PlaceFeedback feedback;
  final String? busyLabel;
  /// Fotos: «Aprobar y usar». Reportes: «Mandar a revisar» (a «Lugares por verificar», donde se decide).
  final VoidCallback onApprove;
  final VoidCallback onReject;

  /// «Eliminar del catálogo» (reportes pendientes) y «Devolver al catálogo» (si se eliminó desde aquí).
  final VoidCallback? onRemovePlace;
  final VoidCallback? onRestorePlace;

  static const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

  static bool _isPhotoUrl(PlaceIssue i) => i.field == 'photo' && i.value.startsWith('http');

  // «Solo para adultos (+18): es solo para adultos · «detalle»» (value "si" | "no")
  static Widget _adultIssue(PlaceIssue i) => Text.rich(TextSpan(children: [
        TextSpan(
          text: '${placeFieldOf(i.field).label}: ',
          style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        TextSpan(
          text: adultReportText(i.value),
          style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.warningText, fontWeight: FontWeight.w600),
        ),
        if ((i.extra['detail'] ?? '').toString().isNotEmpty)
          TextSpan(
              text: ' · «${i.extra['detail']}»',
              style: GoogleFonts.inter(fontSize: 13.5, fontStyle: FontStyle.italic, color: OhtliColors.subtleText)),
      ]));

  Widget _photo(String? url, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: url == null || url.isEmpty
                  ? Container(
                      color: OhtliColors.innerCardBg,
                      alignment: Alignment.center,
                      child: Text('Sin foto', style: OhtliUi.body(size: 12.5)),
                    )
                  : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(color: OhtliColors.innerCardBg)),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final f = feedback;
    final when = f.createdAt == null ? '' : ' · ${f.createdAt!.day} ${_months[f.createdAt!.month - 1]}';
    final (String statusLabel, Color tone) = switch (f.status) {
      kFeedbackApproved => ('Aprobado', OhtliColors.stormyTeal),
      kFeedbackRejected => ('Rechazado', OhtliColors.subtleText),
      kFeedbackInDuplicates => ('En duplicados', OhtliColors.stormyTeal),
      kFeedbackInReview => ('En revisión', OhtliColors.stormyTeal),
      _ => ('Pendiente', OhtliColors.accent),
    };
    return OhtliSurface(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(f.isPhoto ? Icons.volunteer_activism_rounded : Icons.flag_rounded, color: OhtliColors.stormyTeal, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text('${f.isPhoto ? 'Foto donada' : 'Reporte'} · ${f.poiName}',
                    style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Text(statusLabel, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: tone)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('De ${f.byName}$when', style: OhtliUi.body(size: 12.5)),
          const SizedBox(height: 12),
          if (f.isPhoto)
            // La foto actual del lugar (la del motor, donde se aplica la aprobación) junto a la
            // donada, para comparar
            FutureBuilder<Map<String, dynamic>?>(
              future: EnginePoiLookup.currentRaw(f.poiId),
              builder: (context, snap) {
                final d = snap.data ?? const {};
                final current = (d['photo_url'] ?? d['image_url'] ?? d['photo'] ?? '').toString();
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _photo(current, 'ACTUAL')),
                    const SizedBox(width: 12),
                    Expanded(child: _photo(f.photoUrl, 'DONADA')),
                  ],
                );
              },
            )
          else ...[
            for (final i in f.issues)
              if (i.field == 'solo_adultos')
                Padding(padding: const EdgeInsets.only(bottom: 6), child: _adultIssue(i))
              else
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                    text: '${placeFieldOf(i.field).label}: ',
                    style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
                  ),
                  TextSpan(
                    text: i.field == 'closed'
                        ? closedStatusText(i)
                        : (i.field == 'duplicate' ? 'es el mismo que' : (i.kind == kIssueMissing ? 'falta' : 'está mal')),
                    style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.warningText, fontWeight: FontWeight.w600),
                  ),
                  if (i.options.isNotEmpty)
                    TextSpan(text: ' · ${i.options.join(', ')}', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                  if (i.extra['movedTo'] is Map)
                    TextSpan(text: ' · se mudó a ${(i.extra['movedTo'] as Map)['name'] ?? ''}', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                  if (i.extra['reopens'] != null)
                    TextSpan(text: ' · reabre ${i.extra['reopens']}', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                  if (i.extra['closedDates'] is List)
                    TextSpan(text: ' · no abre: ${(i.extra['closedDates'] as List).join(', ')}', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                  if ((i.extra['detail'] ?? '').toString().isNotEmpty)
                    TextSpan(text: ' · «${i.extra['detail']}»', style: GoogleFonts.inter(fontSize: 13.5, fontStyle: FontStyle.italic, color: OhtliColors.subtleText)),
                  if (i.field == 'duplicate')
                    TextSpan(
                        text: ' ${duplicateOfText(i)}',
                        style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx))
                  else if (i.value.isNotEmpty && !_isPhotoUrl(i))
                    TextSpan(
                        text: ' → ${i.field == 'category' ? (kSuggestionCategories[i.value] ?? i.value) : i.value}',
                        style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                ])),
              ),
            // La foto reportada (puede ser una donación ya aprobada), para ver de cuál se trata
            for (final i in f.issues)
              if (_isPhotoUrl(i))
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: SizedBox(width: 160, child: _photo(i.value, 'REPORTADA')),
                ),
            if (f.note.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('«${f.note}»', style: GoogleFonts.inter(fontSize: 13, fontStyle: FontStyle.italic, color: OhtliColors.subtleText)),
            ],
          ],
          if (f.inReview) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.fact_check_outlined, size: 18, color: OhtliColors.stormyTeal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Se decide en «Lugares por verificar», con la ficha completa y lo que sugirió.',
                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.stormyTeal)),
                ),
              ],
            ),
          ],
          if (!f.pending && (f.reviewNote ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Motivo: ${f.reviewNote}', style: OhtliUi.body(size: 12.5)),
          ],
          if (f.removed != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(f.placeRemoved ? Icons.delete_outline_rounded : Icons.restore_rounded, size: 18, color: OhtliColors.warningText),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    f.placeRemoved
                        ? 'Se eliminó del catálogo${(f.removed!['nota'] ?? '').toString().isEmpty ? '' : ': «${f.removed!['nota']}»'}'
                        : 'Se eliminó del catálogo y después se devolvió.',
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.warningText),
                  ),
                ),
              ],
            ),
            if (f.placeRemoved && onRestorePlace != null && busyLabel == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OhtliSecondaryButton(label: 'Devolver al catálogo', icon: Icons.restore_rounded, onPressed: onRestorePlace),
              ),
            if (!f.pending && busyLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(busyLabel!, style: OhtliUi.body(size: 13)),
              ),
          ],
          if (f.pending) ...[
            const SizedBox(height: 14),
            busyLabel != null
                ? Row(children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: OhtliColors.stormyTeal)),
                    const SizedBox(width: 10),
                    Text(busyLabel!, style: OhtliUi.body(size: 13)),
                  ])
                : Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      f.isPhoto
                          ? OhtliPrimaryButton(label: 'Aprobar y usar', icon: Icons.check_rounded, onPressed: onApprove)
                          : OhtliPrimaryButton(
                              key: const ValueKey('send_to_review'),
                              label: 'Mandar a revisar',
                              icon: Icons.fact_check_outlined,
                              onPressed: onApprove,
                            ),
                      OhtliSecondaryButton(label: 'Rechazar', onPressed: onReject),
                      // «Cerró, se mudó o no existe»: puede terminar en eliminarlo (p. ej. «Cerró definitivamente»
                      // con «no es un lugar físico»); se resalta cuando dijo que no existe. Lo demás se decide al revisar.
                      if (!f.isPhoto && f.reportsClosed && onRemovePlace != null)
                        f.saysNotExists
                            ? OhtliPrimaryButton(
                                key: const ValueKey('remove_place'),
                                label: 'Eliminar del catálogo',
                                icon: Icons.delete_outline_rounded,
                                highlight: true,
                                onPressed: onRemovePlace,
                              )
                            : OhtliSecondaryButton(
                                key: const ValueKey('remove_place'),
                                label: 'Eliminar del catálogo',
                                icon: Icons.delete_outline_rounded,
                                onPressed: onRemovePlace,
                              ),
                    ],
                  ),
          ],
        ],
      ),
    );
  }
}
