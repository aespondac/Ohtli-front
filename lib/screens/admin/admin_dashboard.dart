import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/admin_inbox.dart';
import '../../services/place_candidates_service.dart';
import '../../services/place_merges_service.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';
import '../../widgets/deferred_view.dart';
import '../../widgets/maintenance_gate.dart';
import '../trips/trip_screens.dart' deferred as trips;
import 'abuse_page.dart';
import 'admin_inbox_page.dart';
import 'explore_featured_page.dart';
import 'limbo_page.dart';
import 'maintenance_page.dart';
import 'place_candidates_page.dart';
import 'place_merges_page.dart';
import 'place_suggestions_page.dart';
import 'trip_audit_page.dart';

/// Mi cuenta → Panel de administración: en una sola vista el estado de la app (con el
/// mantenimiento a un toque), lo que espera revisión y las herramientas de contenido.
class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key, this.isMobile = false});
  final bool isMobile;

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  final _maintenanceDoc = FirebaseFirestore.instance.collection('app_config').doc('maintenance');
  // Los flujos se crean una vez: el tablero se redibuja cada 30 s y no debe volver a suscribirse
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _maintenanceStream = _maintenanceDoc.snapshots();
  late final Stream<int> _suggestionsStream = PoiSuggestionService.watchPendingCount();
  // Viene del motor (no de Firestore del front): se vuelve a pedir al regresar de la página
  Stream<int> _candidatesStream = PlaceCandidatesService.watchPendingCount();
  Stream<int> _mergesStream = PlaceMergesService.watchPendingCount();
  late final Map<AdminInboxSection, Stream<int>> _inboxStreams = {
    for (final s in AdminInboxSection.values) s: AdminInbox.watchPending(s),
  };
  Duration _skew = Duration.zero;
  Timer? _tick;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    fetchServerSkew().then((s) {
      if (s != null && mounted) setState(() => _skew = s);
    });
    // El estado programado cambia con la hora: se redibuja cada 30 s
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  DateTime get _now => DateTime.now().add(_skew);

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _setMaintenance(bool on) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(on ? '¿Mandar la app a mantenimiento?' : '¿Quitar el mantenimiento?'),
        content: Text(on
            ? 'Solo tú podrás usar Ohtli. Se cierran las sesiones de todos los demás y el servidor rechaza sus peticiones hasta que lo quites.'
            : 'La app vuelve a estar abierta para todos. También se borra la ventana programada, si había una.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: on ? OhtliColors.warning : OhtliColors.stormyTeal, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(on ? 'Activar' : 'Quitar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _maintenanceDoc.set({
        'enabled': on,
        if (!on) 'startAt': FieldValue.delete(),
        if (!on) 'endAt': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _fmt(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final today = _now;
    final sameDay = d.year == today.year && d.month == today.month && d.day == today.day;
    final time = '${two(d.hour)}:${two(d.minute)}';
    return sameDay ? 'hoy a las $time' : 'el ${two(d.day)}/${two(d.month)} a las $time';
  }

  // ───────────────────────── Estado de la app ─────────────────────────

  Widget _statusCard() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _maintenanceStream,
      builder: (context, snap) {
        final data = snap.data?.data();
        final cfg = MaintenanceConfig.fromMap(data);
        final now = _now;
        final active = cfg.activeAt(now);
        final upcoming = !active && cfg.startAt != null && now.isBefore(cfg.startAt!);
        final revoked = data?['sessionsRevokedAt'] is Timestamp ? (data!['sessionsRevokedAt'] as Timestamp).toDate() : null;

        final (Color tone, IconData icon, String title, String detail) = active
            ? (
                OhtliColors.warning,
                Icons.construction_rounded,
                'En mantenimiento',
                [
                  cfg.enabled ? 'Activado a mano.' : 'Por la ventana programada.',
                  if (!cfg.enabled && cfg.endAt != null) 'Termina ${_fmt(cfg.endAt!)}.',
                  if (revoked != null) 'Sesiones cerradas ${_fmt(revoked)}.',
                ].join(' '),
              )
            : upcoming
                ? (
                    OhtliColors.accent,
                    Icons.schedule_rounded,
                    'Abierta · mantenimiento programado',
                    'Empieza ${_fmt(cfg.startAt!)}${cfg.endAt != null ? ' y termina ${_fmt(cfg.endAt!)}' : ''}.',
                  )
                : (OhtliColors.stormyTeal, Icons.check_circle_rounded, 'Abierta para todos', 'Nadie está bloqueado.');

        final actions = <Widget>[
          if (active)
            FilledButton.icon(
              onPressed: _busy ? null : () => _setMaintenance(false),
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: const Text('Quitar mantenimiento'),
              style: FilledButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white),
            )
          else
            FilledButton.icon(
              onPressed: _busy ? null : () => _setMaintenance(true),
              icon: const Icon(Icons.construction_rounded, size: 18),
              label: const Text('Mantenimiento ahora'),
              style: FilledButton.styleFrom(backgroundColor: OhtliColors.warning, foregroundColor: Colors.white),
            ),
          OutlinedButton.icon(
            onPressed: () => _open(const MaintenancePage()),
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: Text(upcoming ? 'Cambiar programación' : 'Programar'),
            style: OutlinedButton.styleFrom(
              foregroundColor: OhtliColors.accentText,
              side: BorderSide(color: OhtliColors.accentText.withValues(alpha: 0.6)),
            ),
          ),
          if (upcoming)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: OhtliColors.accentText),
              onPressed: _busy ? null : () => _setMaintenance(false),
              child: const Text('Cancelar programación'),
            ),
        ];

        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: tone.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, color: tone, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('ESTADO DE LA APP',
                      style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: OhtliColors.subtleText)),
                  const SizedBox(height: 2),
                  Text(title, style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
                ]),
              ),
              if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: 8),
            Text(detail, style: GoogleFonts.inter(fontSize: 13.5, height: 1.4, color: OhtliColors.subtleText)),
            if (cfg.message != null) ...[
              const SizedBox(height: 6),
              Text('Mensaje: «${cfg.message}»',
                  style: GoogleFonts.inter(fontSize: 12.5, fontStyle: FontStyle.italic, color: OhtliColors.subtleText)),
            ],
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ]),
        );
      },
    );
  }

  // ───────────────────────── Por revisar ─────────────────────────

  Widget _pendingTile({
    required IconData icon,
    required String label,
    required Stream<int> count,
    required VoidCallback onTap,
  }) {
    return StreamBuilder<int>(
      stream: count,
      builder: (context, snap) {
        final n = snap.data;
        final has = (n ?? 0) > 0;
        return Material(
          color: OhtliColors.inputBg,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: has ? OhtliColors.accent.withValues(alpha: 0.45) : OhtliColors.cardBorder),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(icon, size: 20, color: has ? OhtliColors.accent : OhtliColors.subtleText),
                  const Spacer(),
                  Icon(Icons.chevron_right_rounded, size: 18, color: OhtliColors.subtleText),
                ]),
                const SizedBox(height: 10),
                Text(
                  n == null ? '—' : '$n',
                  style: GoogleFonts.outfit(fontSize: 28, fontWeight: FontWeight.w800, color: has ? OhtliColors.onyx : OhtliColors.subtleText, height: 1),
                ),
                const SizedBox(height: 4),
                Text(label, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                // Sin cuenta (cargando o sin respuesta) no se dice «Al día»: sin dato no es cero.
                Text(n == null ? ' ' : (has ? 'Por revisar' : 'Al día'),
                    style: GoogleFonts.inter(fontSize: 11.5, color: OhtliColors.subtleText)),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _pendingGrid() {
    final tiles = [
      _pendingTile(
        icon: Icons.add_location_alt_outlined,
        label: 'Lugares sugeridos',
        count: _suggestionsStream,
        onTap: () => _open(const PlaceSuggestionsPage()),
      ),
      _pendingTile(
        icon: Icons.fact_check_outlined,
        label: 'Lugares por verificar',
        count: _candidatesStream,
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const PlaceCandidatesPage()));
          if (mounted) setState(() => _candidatesStream = PlaceCandidatesService.watchPendingCount());
        },
      ),
      _pendingTile(
        icon: Icons.join_inner_rounded,
        label: 'Posibles duplicados',
        count: _mergesStream,
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const PlaceMergesPage()));
          if (mounted) setState(() => _mergesStream = PlaceMergesService.watchPendingCount());
        },
      ),
      for (final (section, icon) in const [
        (AdminInboxSection.donations, Icons.volunteer_activism_outlined),
        (AdminInboxSection.reports, Icons.flag_outlined),
        (AdminInboxSection.feedback, Icons.rate_review_outlined),
      ])
        _pendingTile(
          icon: icon,
          label: section.label,
          count: _inboxStreams[section]!,
          onTap: () => _open(AdminInboxPage(initial: section)),
        ),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 760 ? tiles.length : c.maxWidth >= 480 ? 3 : 2;
      const gap = 10.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: gap, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
    });
  }

  // ───────────────────────── Herramientas ─────────────────────────

  Widget _toolRow(IconData icon, String title, String subtitle, VoidCallback onTap) => ListTile(
        onTap: onTap,
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: OhtliColors.stormyTeal.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, size: 20, color: OhtliColors.accentText),
        ),
        title: Text(title, style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
        subtitle: Text(subtitle, style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText)),
        trailing: Icon(Icons.chevron_right_rounded, color: OhtliColors.subtleText),
      );

  Widget _tools() {
    final rows = [
      _toolRow(Icons.push_pin_outlined, 'Destacados de Explorar', 'Qué viajes salen en el bloque principal', () => _open(const ExploreFeaturedPage())),
      _toolRow(Icons.new_releases_outlined, 'Notas de versión', 'La crónica de cada versión',
          () => _open(DeferredView(load: trips.loadLibrary, builder: (_) => trips.ReleaseNotesAdminPage()))),
      _toolRow(Icons.manage_search_rounded, 'Auditoría de viajes', 'Por qué un viaje no cumplió lo pedido', () => _open(const TripAuditPage())),
      _toolRow(Icons.restore_from_trash_rounded, 'Lugares fuera del catálogo', 'Los que sacaron el administrador o el Recolector; devuélvelos',
          () => _open(const LimboPage())),
      _toolRow(Icons.gpp_maybe_outlined, 'Cuentas sancionadas', 'Intentos de manipular al asistente; devuelve cuentas',
          () => _open(const AbusePage())),
      _toolRow(Icons.construction_rounded, 'Mantenimiento', 'Programar ventanas y el mensaje del aviso', () => _open(const MaintenancePage())),
    ];
    return Container(
      decoration: BoxDecoration(color: OhtliColors.inputBg, borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (int i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 68, color: OhtliColors.cardBorder.withValues(alpha: 0.6)),
          rows[i],
        ],
      ]),
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
        child: Text(text.toUpperCase(),
            style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: OhtliColors.onyx.withValues(alpha: 0.5))),
      );

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 32),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _statusCard(),
        _heading('Por revisar'),
        _pendingGrid(),
        _heading('Contenido y herramientas'),
        _tools(),
      ]),
    );
  }
}
