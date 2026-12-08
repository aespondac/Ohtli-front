import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;

import '../services/cdmx_transit.dart';
import '../services/mi_signage.dart';
import '../services/route_directions.dart';
import '../services/route_directions_web.dart';
import '../services/route_paths.dart' show LatLng;
import '../services/trip_transfers.dart';
import '../theme/colors.dart';
import 'mi_line_badge.dart';

/// Planes y viajes en los que ya se mostró el aviso de «Cómo llegar»: [seen] con [scope] al final,
/// sin repetir y con los [max] más recientes.
List<String> rememberNoticeScope(List<String> seen, String scope, {int max = 300}) {
  final out = [for (final s in seen) if (s != scope) s, scope];
  return out.length > max ? out.sublist(out.length - max) : out;
}

/// El aviso de «Cómo llegar» se muestra la primera vez que se toca el botón en cada plan o viaje
/// (`plan:<id>`, `trip:<id>`). Se recuerda en este navegador; si no se puede guardar, en la sesión.
/// Antes (hasta el 8-dic-2026) salía en el formulario del plan con IA, al pedir «Con indicaciones».
class DirectionsNotice {
  static const _storageKey = 'ohtli_directions_notice_v1';
  static final Set<String> _session = {};

  static List<String> _stored() {
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw == null) return const [];
      return [for (final v in (jsonDecode(raw) as List)) v.toString()];
    } catch (_) {
      return const [];
    }
  }

  static bool seen(String scope) => _session.contains(scope) || _stored().contains(scope);

  static void markSeen(String scope) {
    _session.add(scope);
    try {
      web.window.localStorage.setItem(_storageKey, jsonEncode(rememberNoticeScope(_stored(), scope)));
    } catch (_) {}
  }

  @visibleForTesting
  static void reset() {
    _session.clear();
    try {
      web.window.localStorage.removeItem(_storageKey);
    } catch (_) {}
  }
}

/// Aviso de que las rutas son orientativas y de que una sale de un servicio externo (Google Maps).
Future<void> showDirectionsNotice(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.directions_rounded, color: OhtliColors.stormyTeal),
      title: Text('Antes de ver cómo llegar', style: GoogleFonts.outfit(fontWeight: FontWeight.w800)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(
          'En cada traslado verás una ruta de Ohtli, hecha con datos abiertos (OpenStreetMap y el GTFS de la CDMX), '
          'y otra de Google Maps, un servicio externo a Ohtli, mientras haya consultas disponibles en el mes. '
          'Ninguna refleja siempre obras, cierres, cambios en el transporte o situaciones de riesgo, y Ohtli no '
          'controla la información de terceros. Revisa el camino antes de salir y durante el recorrido.',
          style: GoogleFonts.inter(fontSize: 14, height: 1.45),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido')),
      ],
    ),
  );
}

/// El aviso, solo la primera vez que se pide «Cómo llegar» en el plan o viaje [scope].
Future<void> directionsNoticeOnce(BuildContext context, String scope) async {
  if (DirectionsNotice.seen(scope)) return;
  await showDirectionsNotice(context);
  DirectionsNotice.markSeen(scope);
}

/// Hoja "Cómo llegar" de un traslado: una ruta de Ohtli y una de Google Maps según el modo, el
/// paso a paso de la elegida y el enlace para revisarla en Google Maps. En el editor,
/// [onUseRoute] pasa la ruta elegida al traslado (tiempo, distancia y líneas). La primera vez en
/// cada plan o viaje ([noticeScope]) sale antes el aviso ([directionsNoticeOnce]).
Future<void> showRouteDirectionsSheet(
  BuildContext context, {
  required String noticeScope,
  required String fromLabel,
  required String toLabel,
  required String origin,
  required String destination,
  required String modeId,
  LatLng? fromPoint,
  LatLng? toPoint,
  DateTime? departure,
  bool isDark = false,
  void Function(RouteOption option)? onUseRoute,
  VoidCallback? onOpenMaps,
}) async {
  await directionsNoticeOnce(context, noticeScope);
  if (!context.mounted) return;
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
        fromPoint: fromPoint,
        toPoint: toPoint,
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

  /// Coordenadas de las paradas: con ellas el motor de Ohtli da su ruta.
  final LatLng? fromPoint, toPoint;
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
    this.fromPoint,
    this.toPoint,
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

  /// Una ruta del motor de Ohtli y una de Google Maps (si quedan consultas gratis en el mes).
  Future<DirectionsResult> _load() =>
      widget.loader?.call() ??
      fetchRouteChoices(
        origin: widget.origin,
        destination: widget.destination,
        modeId: widget.modeId,
        from: widget.fromPoint,
        to: widget.toPoint,
        departure: widget.departure,
      );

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
                    if (routes.isNotEmpty)
                      Text(
                        [
                          _isGoogle(routes[_selected])
                              ? 'Ruta e indicaciones de Google Maps.'
                              : 'Ruta de Ohtli con datos de © OpenStreetMap y el GTFS de la CDMX.',
                          if (routes[_selected].transitSteps.any((s) => isMiLine(cdmxLineStyle(s))))
                            'Logotipos y pictogramas de Movilidad Integrada (SEMOVI).',
                        ].join(' '),
                        style: GoogleFonts.inter(fontSize: 11, color: _sub),
                      ),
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
                      _providerChip(r),
                      if (selected) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.check_circle_rounded, color: OhtliColors.stormyTeal, size: 20),
                      ],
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

  static bool _isGoogle(RouteOption r) => r.provider.startsWith('Google');

  /// De dónde sale la ruta: Ohtli (OSM + GTFS) o Google Maps.
  Widget _providerChip(RouteOption r) {
    final google = _isGoogle(r);
    final Color c = google ? const Color(0xFF4285F4) : const Color(0xFF2E9E6B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: widget.isDark ? 0.25 : 0.12), borderRadius: BorderRadius.circular(8)),
      child: Text(google ? 'Google Maps' : 'Ohtli',
          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: widget.isDark ? Colors.white : c)),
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

  /// Insignia de la línea como en la señalética de Movilidad Integrada: logotipo del organismo
  /// e identificador de la línea.
  Widget _linePill(RouteStep s) => _lineBadge(cdmxLineStyle(s));

  Widget _lineBadge(TransitLineStyle st, {bool large = false}) => MiLineBadge(st, large: large);

  /// Estación en el trazo: su pictograma oficial de Movilidad Integrada (que ya lleva los
  /// colores de las líneas con que hace transbordo) o, si no lo hay, un círculo del color de la
  /// línea; en un transbordo, el borde lleva los colores de las dos líneas.
  Widget _stationMark(TransitLineStyle st, String? station, {Color? transfer}) {
    final icon = miStationIcon(st.system, st.line, station);
    if (icon == null) return _stationNode(Color(st.color), transfer: transfer);
    return Image.asset(icon, width: 30, height: 30, filterQuality: FilterQuality.medium, semanticLabel: station);
  }

  Widget _stationNode(Color line, {Color? transfer}) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: line,
        gradient: transfer == null
            ? null
            : SweepGradient(colors: [line, line, transfer, transfer], stops: const [0, 0.5, 0.5, 1]),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(shape: BoxShape.circle, color: widget.isDark ? const Color(0xFF17171A) : Colors.white),
      ),
    );
  }

  /// El paso a paso de la ruta elegida.
  List<Widget> _steps(RouteOption r) {
    final transfers = transferAfter(r.steps);
    return [
      Text('Paso a paso', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: _sub)),
      const SizedBox(height: 8),
      for (int i = 0; i < r.steps.length; i++)
        r.steps[i].isTransit
            ? _transitStep(r.steps[i], last: i == r.steps.length - 1, transferTo: transfers[i])
            : _step(r.steps[i], last: i == r.steps.length - 1),
    ];
  }

  /// Un tramo en transporte: estación de subida, la línea (insignia, sentido, paradas) y la
  /// estación de bajada sobre una franja del color de la línea; si ahí se cambia, el transbordo.
  Widget _transitStep(RouteStep s, {required bool last, RouteStep? transferTo}) {
    final st = cdmxLineStyle(s);
    final line = Color(st.color);
    final TransitLineStyle? next = transferTo == null ? null : cdmxLineStyle(transferTo);
    final n = s.numStops;
    final ride = [
      if (n != null && n > 0) n == 1 ? '1 parada' : '$n paradas',
      if (s.durationText.isNotEmpty) s.durationText,
      if (s.headwayMins != null) 'pasa cada ${s.headwayMins} min',
    ].join(' · ');
    TextStyle station() => GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: _fg);
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 14),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 30,
              child: Column(
                children: [
                  const SizedBox(height: 1),
                  _stationMark(st, s.departureStop),
                  Expanded(child: Container(width: 6, color: line)),
                  _stationMark(st, s.arrivalStop, transfer: next == null ? null : Color(next.color)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(s.departureStop ?? 'Estación de subida', style: station())),
                      if (s.departureTime != null) Text('sale ${s.departureTime}', style: GoogleFonts.inter(fontSize: 12, color: _sub)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _lineBadge(st, large: true),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(st.longLabel, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: _fg)),
                            if ((s.headsign ?? '').isNotEmpty)
                              Text('Dirección ${s.headsign}', style: GoogleFonts.inter(fontSize: 12.5, color: _sub)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (ride.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(ride, style: GoogleFonts.inter(fontSize: 12, color: _sub)),
                    ),
                  const SizedBox(height: 10),
                  Text(s.arrivalStop ?? 'Estación de bajada', style: station()),
                  if (next != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        children: [
                          Icon(Icons.swap_horiz_rounded, size: 16, color: _sub),
                          const SizedBox(width: 4),
                          Text('Transbordo a ', style: GoogleFonts.inter(fontSize: 12, color: _sub)),
                          _lineBadge(next),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(RouteStep s, {required bool last}) {
    final Color tint = _sub;
    final title = s.instruction.isEmpty ? _modeLabel(s.mode) : s.instruction;
    final meta = [if (s.durationText.isNotEmpty) s.durationText, if (s.distanceText.isNotEmpty) s.distanceText].join(' · ');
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
                  decoration: BoxDecoration(color: tint.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: Icon(_modeIcon(s.mode), size: 15, color: _fg),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: tint.withValues(alpha: 0.35),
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

}
