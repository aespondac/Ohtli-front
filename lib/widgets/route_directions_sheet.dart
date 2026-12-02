import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;

import '../services/route_directions.dart';
import '../services/route_directions_web.dart';
import '../services/trip_transfers.dart';
import '../theme/colors.dart';

/// Hoja "Cómo llegar" de un traslado: las rutas que convienen según el modo (Google Maps),
/// el paso a paso de la elegida y el enlace para revisarla en Google Maps. En el editor,
/// [onUseRoute] pasa la ruta elegida al traslado (tiempo, distancia y líneas).
Future<void> showRouteDirectionsSheet(
  BuildContext context, {
  required String fromLabel,
  required String toLabel,
  required String origin,
  required String destination,
  required String modeId,
  DateTime? departure,
  bool isDark = false,
  void Function(RouteOption option)? onUseRoute,
  VoidCallback? onOpenMaps,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: isDark ? const Color(0xFF17171A) : OhtliColors.cloudDancer,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => RouteDirectionsView(
        fromLabel: fromLabel,
        toLabel: toLabel,
        origin: origin,
        destination: destination,
        modeId: modeId,
        departure: departure,
        isDark: isDark,
        scrollController: scroll,
        onUseRoute: onUseRoute == null
            ? null
            : (o) {
                Navigator.of(ctx).pop();
                onUseRoute(o);
              },
        onOpenMaps: onOpenMaps,
      ),
    ),
  );
}

class RouteDirectionsView extends StatefulWidget {
  final String fromLabel, toLabel, origin, destination, modeId;
  final DateTime? departure;
  final bool isDark;
  final ScrollController? scrollController;
  final void Function(RouteOption option)? onUseRoute;
  final VoidCallback? onOpenMaps;

  /// Solo para pruebas: en lugar de pedir las rutas a Google.
  @visibleForTesting
  final Future<DirectionsResult> Function()? loader;

  const RouteDirectionsView({
    super.key,
    required this.fromLabel,
    required this.toLabel,
    required this.origin,
    required this.destination,
    required this.modeId,
    this.departure,
    this.isDark = false,
    this.scrollController,
    this.onUseRoute,
    this.onOpenMaps,
    this.loader,
  });

  @override
  State<RouteDirectionsView> createState() => _RouteDirectionsViewState();
}

class _RouteDirectionsViewState extends State<RouteDirectionsView> {
  late final DirectionsSpec _spec = directionsSpecFor(widget.modeId);
  late final TransferMode _mode = transferModeOf(widget.modeId);
  late Future<DirectionsResult> _future = _load();
  int _selected = 0;

  Future<DirectionsResult> _load() =>
      widget.loader?.call() ??
      fetchRouteOptions(origin: widget.origin, destination: widget.destination, spec: _spec, departure: widget.departure);

  String get _mapsUrl =>
      googleMapsDirectionsUrl(origin: widget.origin, destination: widget.destination, travelMode: _spec.urlMode);

  void _openMaps() {
    widget.onOpenMaps?.call();
    web.window.open(_mapsUrl, '_blank');
  }

  Color get _fg => widget.isDark ? Colors.white : const Color(0xFF1F2A2A);
  Color get _sub => widget.isDark ? Colors.white60 : OhtliColors.subtleText;
  Color get _card => widget.isDark ? const Color(0xFF1E1E22) : Colors.white;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DirectionsResult>(
      future: _future,
      builder: (context, snap) {
        final result = snap.data;
        final routes = result?.routes ?? const <RouteOption>[];
        if (_selected >= routes.length) _selected = 0;
        return Column(
          children: [
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: _sub.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _header(),
                  const SizedBox(height: 16),
                  if (snap.connectionState != ConnectionState.done)
                    _loading()
                  else if (snap.hasError)
                    _error(snap.error)
                  else ...[
                    if (result!.widenedTransit) _note('No hay ruta solo ${_mode.verb}; estas combinan otros transportes públicos.'),
                    for (final (i, badges) in [for (final e in routeBadges(routes).entries) (e.key, e.value)])
                      _option(i, routes[i], badges),
                    const SizedBox(height: 14),
                    if (routes.isNotEmpty) ..._steps(routes[_selected]),
                    if (routes.isNotEmpty && routes[_selected].warnings.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      for (final w in routes[_selected].warnings)
                        Text(w, style: GoogleFonts.inter(fontSize: 11.5, height: 1.35, color: _sub)),
                    ],
                    const SizedBox(height: 10),
                    Text('Rutas e indicaciones de Google Maps.', style: GoogleFonts.inter(fontSize: 11, color: _sub)),
                  ],
                ],
              ),
            ),
            _footer(routes),
          ],
        );
      },
    );
  }

  Widget _header() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(color: OhtliColors.stormyTeal.withValues(alpha: widget.isDark ? 0.25 : 0.12), shape: BoxShape.circle),
          child: Icon(_mode.icon, color: widget.isDark ? Colors.white : OhtliColors.stormyTeal, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cómo llegar', style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold, color: _fg)),
              const SizedBox(height: 2),
              Text('${widget.fromLabel}  →  ${widget.toLabel}', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: _fg)),
              Text(_mode.label, style: GoogleFonts.inter(fontSize: 12.5, color: _sub)),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Cerrar',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.close_rounded, color: _sub),
        ),
      ],
    );
  }

  Widget _loading() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          children: [
            const CircularProgressIndicator(color: OhtliColors.stormyTeal),
            const SizedBox(height: 14),
            Text('Buscando las rutas que te convienen…', style: GoogleFonts.inter(fontSize: 13, color: _sub)),
          ],
        ),
      );

  Widget _error(Object? error) {
    final noRoutes = error is DirectionsException && error.reason == DirectionsFailure.noRoutes;
    final text = noRoutes
        ? 'Google Maps no encontró una ruta ${_mode.verb.isEmpty ? '' : '${_mode.verb} '}entre estas paradas. Prueba otro modo o revísala en Google Maps.'
        : 'No pudimos traer las indicaciones aquí. Puedes verlas en Google Maps.';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        children: [
          Icon(noRoutes ? Icons.wrong_location_outlined : Icons.cloud_off_rounded, size: 34, color: _sub),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center, style: GoogleFonts.inter(fontSize: 13.5, height: 1.4, color: _fg)),
          if (!noRoutes)
            TextButton.icon(
              onPressed: () => setState(() => _future = _load()),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text('Reintentar', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  Widget _note(String text) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: OhtliColors.cempasuchil.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            const Icon(Icons.info_outline_rounded, size: 17, color: OhtliColors.cempasuchil),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: GoogleFonts.inter(fontSize: 12.5, height: 1.35, color: _fg))),
          ],
        ),
      );

  /// Una ruta para elegir: tiempo, distancia, horario, líneas y etiquetas.
  Widget _option(int i, RouteOption r, List<String> badges) {
    final selected = i == _selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        selected: selected,
        button: true,
        label: 'Ruta ${i + 1}: ${r.durationText}, ${r.summary}',
        child: Material(
          color: _card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: selected ? OhtliColors.stormyTeal : (widget.isDark ? Colors.white12 : OhtliColors.cardBorder),
              width: selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _selected = i),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // En pantallas angostas, la distancia y el horario bajan de renglón.
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            Text(r.durationText, style: GoogleFonts.outfit(fontSize: 19, fontWeight: FontWeight.bold, color: _fg)),
                            Text(r.distanceText, style: GoogleFonts.inter(fontSize: 12.5, color: _sub)),
                            if (r.departureTime != null && r.arrivalTime != null)
                              Text('${r.departureTime} – ${r.arrivalTime}', style: GoogleFonts.inter(fontSize: 12.5, color: _sub)),
                          ],
                        ),
                      ),
                      if (selected) const Icon(Icons.check_circle_rounded, color: OhtliColors.stormyTeal, size: 20),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _lineStrip(r),
                  if (badges.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final b in badges)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: OhtliColors.stormyTeal.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                            child: Text(b, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: widget.isDark ? Colors.white : OhtliColors.stormyTeal)),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Caminata y líneas de la ruta en una tira: 🚶 → [L2] → [L1] → 🚶
  Widget _lineStrip(RouteOption r) {
    final items = <Widget>[];
    String? lastMode;
    for (final s in r.steps) {
      // Las vueltas seguidas a pie (o en auto, en bici) son un solo tramo en la tira.
      if (!s.isTransit && s.mode == lastMode) continue;
      lastMode = s.isTransit ? null : s.mode;
      if (items.isNotEmpty) items.add(Icon(Icons.chevron_right_rounded, size: 16, color: _sub));
      items.add(s.isTransit ? _linePill(s) : Icon(_modeIcon(s.mode), size: 17, color: _sub));
    }
    if (r.transitSteps.isEmpty && r.summary.isNotEmpty) {
      items.add(const SizedBox(width: 6));
      // Dentro de un Wrap no va Flexible: el texto se limita con un ancho máximo.
      items.add(ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Text('Por ${r.summary}', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12.5, color: _fg)),
      ));
    }
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 2, runSpacing: 4, children: items);
  }

  Widget _linePill(RouteStep s) {
    final bg = _hex(s.lineColor) ?? OhtliColors.stormyTeal;
    final fg = _hex(s.lineTextColor) ?? (bg.computeLuminance() > 0.5 ? Colors.black : Colors.white);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_vehicleIcon(s.vehicleType), size: 13, color: fg),
          const SizedBox(width: 3),
          Text(s.lineName ?? s.lineLongName ?? s.vehicleName ?? '', style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg)),
        ],
      ),
    );
  }

  /// El paso a paso de la ruta elegida.
  List<Widget> _steps(RouteOption r) {
    return [
      Text('Paso a paso', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: _sub)),
      const SizedBox(height: 8),
      for (int i = 0; i < r.steps.length; i++) _step(r.steps[i], last: i == r.steps.length - 1),
    ];
  }

  Widget _step(RouteStep s, {required bool last}) {
    final Color tint = s.isTransit ? (_hex(s.lineColor) ?? OhtliColors.stormyTeal) : _sub;
    final title = s.isTransit ? s.transitSentence : (s.instruction.isEmpty ? _modeLabel(s.mode) : s.instruction);
    final meta = [if (s.durationText.isNotEmpty) s.durationText, if (s.distanceText.isNotEmpty) s.distanceText, if (s.departureTime != null) 'sale ${s.departureTime}']
        .join(' · ');
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 30,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: tint.withValues(alpha: s.isTransit ? 1 : 0.15), shape: BoxShape.circle),
                  child: Icon(s.isTransit ? _vehicleIcon(s.vehicleType) : _modeIcon(s.mode),
                      size: 15, color: s.isTransit ? (_hex(s.lineTextColor) ?? Colors.white) : _fg),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: s.isTransit ? 4 : 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: tint.withValues(alpha: s.isTransit ? 0.9 : 0.35),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 4, bottom: last ? 0 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: GoogleFonts.inter(fontSize: 13.5, height: 1.35, fontWeight: FontWeight.w600, color: _fg)),
                  if (meta.isNotEmpty) Text(meta, style: GoogleFonts.inter(fontSize: 12, color: _sub)),
                  for (final d in s.details.take(6))
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text('· $d', style: GoogleFonts.inter(fontSize: 12, height: 1.3, color: _sub)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(List<RouteOption> routes) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: BoxDecoration(
          color: widget.isDark ? const Color(0xFF17171A) : OhtliColors.cloudDancer,
          border: Border(top: BorderSide(color: widget.isDark ? Colors.white10 : OhtliColors.cardBorder)),
        ),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.onUseRoute != null && routes.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => widget.onUseRoute!(routes[_selected]),
                style: OutlinedButton.styleFrom(foregroundColor: OhtliColors.stormyTeal, shape: const StadiumBorder()),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: Text('Usar esta ruta', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
              ),
            FilledButton.icon(
              onPressed: _openMaps,
              style: FilledButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white, shape: const StadiumBorder()),
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              label: Text('Abrir en Google Maps', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  static Color? _hex(String? s) {
    if (s == null) return null;
    final h = s.replaceAll('#', '');
    if (h.length != 6) return null;
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  static IconData _modeIcon(String mode) => switch (mode) {
        'DRIVING' => Icons.directions_car_rounded,
        'BICYCLING' => Icons.pedal_bike_rounded,
        'TRANSIT' => Icons.directions_transit_rounded,
        _ => Icons.directions_walk_rounded,
      };

  static String _modeLabel(String mode) => switch (mode) {
        'DRIVING' => 'Maneja',
        'BICYCLING' => 'En bici',
        _ => 'Camina',
      };

  static IconData _vehicleIcon(String? type) => switch (type) {
        'SUBWAY' || 'METRO_RAIL' => Icons.subway_rounded,
        'BUS' || 'INTERCITY_BUS' || 'TROLLEYBUS' || 'SHARE_TAXI' => Icons.directions_bus_rounded,
        'TRAM' || 'MONORAIL' || 'RAIL' => Icons.tram_rounded,
        'HEAVY_RAIL' || 'COMMUTER_TRAIN' || 'HIGH_SPEED_TRAIN' || 'LONG_DISTANCE_TRAIN' => Icons.train_rounded,
        'GONDOLA_LIFT' || 'CABLE_CAR' || 'FUNICULAR' => Icons.cable_rounded,
        'FERRY' => Icons.directions_boat_rounded,
        _ => Icons.directions_transit_rounded,
      };
}
