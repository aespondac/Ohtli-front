import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/route_paths.dart';
import '../../services/trip_endpoints.dart';
import '../../services/trip_transfers.dart';
import '../../theme/colors.dart';
import '../../widgets/ohtli_ui.dart';
import '../../widgets/osrm_map_widget.dart';
import '../../widgets/route_style.dart';

/// Lo que el motor entregó en un trabajo, para la auditoría: cada alternativa con sus paradas en
/// orden, el medio de cada tramo y su ruta en el mismo mapa del planificador (a pie puntos, cada
/// medio de su color, base Esri en el respaldo). Datos: `entrega` de /v1/admin/audit/jobs/{id}
/// (motor: core/entrega.py). Si el motor aún no la envía, se arma con el trabajo
/// (`job.result` y `job.request`, o `job.request_local` en la batería de escenarios local).

Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const [];

/// Lo entregado en un trabajo (null si no se entregó ninguna alternativa).
Map<String, dynamic>? auditDeliveryOf(Map<String, dynamic> bundle) {
  final saved = _m(bundle['entrega']);
  if (_l(saved['options']).isNotEmpty) return saved;
  final job = _m(bundle['job']);
  final result = _m(job['result']);
  final options = _l(result['options']).whereType<Map>().map(Map<String, dynamic>.from).toList();
  if (options.isEmpty) return null;
  final req = _m(job['request']).isNotEmpty ? _m(job['request']) : _m(job['request_local']);
  return {
    'fuente': 'trabajo',
    'solicitud': req,
    'options': options,
    if (result['options_note'] != null) 'options_note': result['options_note'],
    if (result['options_filter'] != null) 'options_filter': result['options_filter'],
  };
}

/// El trazo de una alternativa entregada como puntos [lat, lng]: la polilínea que guarda la
/// auditoría (`trazo.path`) o, en lo armado con el trabajo, la geometría del motor.
List<List<double>> auditOptionGeometry(Map option) {
  final path = _m(option['trazo'])['path'];
  if (path is String && path.isNotEmpty) return decodePath(path);
  return optionGeometry(option);
}

/// La alternativa como la recibe el mapa del planificador (paradas, traslado final y trazo).
Map<String, dynamic> auditOptionForMap(Map option) => {...Map<String, dynamic>.from(option), 'osm_route_geometry': auditOptionGeometry(option)};

/// Inicio y fin de la alternativa, igual que en el planificador ([optionEndpointsOf]).
({Map<String, dynamic>? start, Map<String, dynamic>? end}) auditOptionEndpoints(Map<String, dynamic> delivery, Map option) =>
    optionEndpointsOf(request: _m(delivery['solicitud']), route: _l(option['route']), finalLeg: option['final_leg']);

LatLng? _ll(Map<String, dynamic>? p) {
  final lat = p?['lat'], lng = p?['lng'];
  return lat is num && lng is num ? (lat: lat.toDouble(), lng: lng.toDouble()) : null;
}

/// Los pedazos del mapa de una alternativa entregada (null si no trae trazo).
List<RouteLegDraw>? auditOptionPieces(Map<String, dynamic> delivery, Map option) {
  final ends = auditOptionEndpoints(delivery, option);
  return optionPieces(auditOptionForMap(option), start: _ll(ends.start), end: _ll(ends.end));
}

String _money(dynamic v) {
  if (v is! num) return '';
  return v == v.roundToDouble() ? '\$${v.round()}' : '\$${v.toStringAsFixed(2)}';
}

String _mins(dynamic v) {
  if (v is! num) return '';
  final m = v.round();
  if (m < 60) return '$m min';
  return '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}';
}

String _km(dynamic v) => v is num ? '${v < 10 ? v.toStringAsFixed(1) : v.round()} km' : '';

TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color? c}) => GoogleFonts.inter(fontSize: size, fontWeight: w, color: c ?? OhtliColors.onyx);

const _originLabel = {'ag': 'elegida por el AG', 'relleno': 'relleno', 'reintento': 'reintento', 'sugerida': 'sugerida de camino'};

/// Por qué el filtro final quitó una alternativa (motor: agents/orquestador/filtro_final.py).
const _removedReason = {'empty': 'sin paradas', 'duplicate': 'repetida', 'single_stop': 'una sola parada', 'failed_request': 'no cumple lo pedido'};

/// Las alternativas entregadas de un trabajo, una a la vez, con su mapa y sus paradas.
class AuditDeliveredOptions extends StatefulWidget {
  final Map<String, dynamic> delivery;

  /// Lo que la auditoría sabe de cada alternativa (`audit.options`) y lo que se entregó con la
  /// narración (`job.result.options`), por posición: proveedor de traslados y orden de la ruta.
  final List<Map<String, dynamic>> auditOptions;
  final List<Map<String, dynamic>> resultOptions;

  const AuditDeliveredOptions({super.key, required this.delivery, this.auditOptions = const [], this.resultOptions = const []});

  @override
  State<AuditDeliveredOptions> createState() => _AuditDeliveredOptionsState();
}

class _AuditDeliveredOptionsState extends State<AuditDeliveredOptions> {
  int _sel = 0;

  List<Map<String, dynamic>> get _options => _l(widget.delivery['options']).map(_m).toList();

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: OhtliColors.cardBg,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: OhtliColors.cardBorder),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );

  Widget _note() {
    final note = '${widget.delivery['options_note'] ?? ''}'.trim();
    final filter = _m(widget.delivery['options_filter']);
    final removed = _l(filter['removed']).map(_m).toList();
    final fromJob = widget.delivery['fuente'] == 'trabajo';
    final lines = <Widget>[
      if (filter['generated'] != null)
        Text(
          'Generadas ${filter['generated']} · entregadas ${filter['delivered'] ?? _options.length}'
          '${removed.isEmpty ? '' : ' · quitadas: ${removed.map((r) => '${r['option_id']} (${_removedReason['${r['reason']}'] ?? r['reason']})').join(', ')}'}',
          style: _t(12.5, c: OhtliColors.subtleText),
        ),
      if (note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Nota para la persona: $note', style: _t(13)),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          fromJob ? 'Armado con el trabajo (itinerary_jobs): es anterior al registro de lo entregado.' : 'Guardado en la auditoría al entregar.',
          style: _t(11.5, c: OhtliColors.subtleText),
        ),
      ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines);
  }

  Widget _pills(Map<String, dynamic> o, Map<String, dynamic> a) {
    final cost = o['total_cost_mxn'], transport = o['total_transport_cost_mxn'];
    final pct = o['budget_used_pct'] ?? a['budget_used_pct'];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (o['start_time'] != null || o['end_time'] != null) OhtliMetaPill(icon: Icons.schedule_rounded, label: '${o['start_time'] ?? '…'} – ${o['end_time'] ?? '…'}'),
        if (o['total_duration_mins'] is num) OhtliMetaPill(icon: Icons.hourglass_bottom_rounded, label: _mins(o['total_duration_mins'])),
        if (cost is num)
          OhtliMetaPill(
            icon: Icons.payments_outlined,
            label: '${_money(cost)} en lugares${transport is num && transport > 0 ? ' + ${_money(transport)} traslados' : ''}${pct is num ? ' · $pct %' : ''}',
          ),
        if (o['total_travel_mins'] is num)
          OhtliMetaPill(
            icon: Icons.route_rounded,
            label: '${_mins(o['total_travel_mins'])} de traslado${o['total_travel_km'] is num ? ' · ${_km(o['total_travel_km'])}' : ''}',
          ),
        if (o['transport_mode_label'] != null || o['transport_mode'] != null)
          OhtliMetaPill(icon: plannerModeOf('${o['transport_mode']}').icon, label: '${o['transport_mode_label'] ?? o['transport_mode']}'),
      ],
    );
  }

  /// Un traslado: medio (ícono y color del mapa), minutos, km y costo.
  Widget _leg({required String? mode, String? label, dynamic mins, dynamic km, dynamic cost}) {
    final draw = normalizeLegMode(mode);
    final color = routeColorOf(draw, isDark: Theme.of(context).brightness == Brightness.dark);
    final facts = [label ?? transferModeOf(draw).label, if (mins is num) _mins(mins), if (km is num) _km(km), if (cost is num && cost > 0) _money(cost)];
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 2, 0, 2),
      child: Row(
        children: [
          Container(width: 3, height: 22, color: color.withValues(alpha: 0.7)),
          const SizedBox(width: 15),
          Icon(transferModeOf(draw).icon, size: 15, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(facts.join(' · '), style: _t(12, c: OhtliColors.subtleText)),
          ),
        ],
      ),
    );
  }

  Widget _endpoint(String label, Map<String, dynamic>? p) => p == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Icon(Icons.flag_rounded, size: 20, color: OhtliColors.stormyTeal),
              const SizedBox(width: 10),
              Flexible(
                child: Text('$label · ${p['name'] ?? ''}', style: _t(12.5, w: FontWeight.w600)),
              ),
            ],
          ),
        );

  Widget _stop(int i, Map<String, dynamic> s) {
    final price = s['price_mxn'];
    final badges = [
      if (s['selection_origin'] != null) _originLabel['${s['selection_origin']}'] ?? '${s['selection_origin']}',
      if (s['intent_match'] == true) 'de lo pedido',
      if (s['probably_closed'] == true) 'quizá cerrado',
      if (s['outside_typical_mins'] is num && (s['outside_typical_mins'] as num) > 0) '${s['outside_typical_mins']} min fuera de su horario típico',
    ];
    final stay = s['stay_duration_mins'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: OhtliColors.stormyTeal, shape: BoxShape.circle),
            child: Text(
              '${i + 1}',
              style: _t(11, w: FontWeight.w700, c: Colors.white),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${s['name'] ?? s['poi_id']}', style: _t(13.5, w: FontWeight.w700)),
                Text(
                  [
                    '${s['arrival_time'] ?? '…'} – ${s['departure_time'] ?? '…'}${stay is num ? ' (${_mins(stay)})' : ''}',
                    if (s['category'] != null) '${s['category']}',
                    if (s['alcaldia'] != null) '${s['alcaldia']}',
                    price is num ? '${_money(price)}${s['price_is_estimate'] == true ? ' estimado' : ''}' : 'precio sin dato',
                  ].join(' · '),
                  style: _t(12, c: OhtliColors.subtleText),
                ),
                if (badges.isNotEmpty)
                  Text(
                    badges.join(' · '),
                    style: _t(11.5, w: FontWeight.w600, c: OhtliColors.stormyTeal),
                  ),
                if (s['sugerida'] == true && s['motivo_sugerida'] != null) Text('${s['motivo_sugerida']}', style: _t(11.5, c: OhtliColors.subtleText)),
                SelectableText(
                  '${s['poi_id'] ?? ''}',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: OhtliColors.subtleText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stops(Map<String, dynamic> o, ({Map<String, dynamic>? start, Map<String, dynamic>? end}) ends) {
    final route = _l(o['route']).map(_m).toList();
    final fl = _m(o['final_leg']);
    final startIsFirst = ends.start != null && route.isNotEmpty && ends.start!['name'] == route.first['name'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!startIsFirst) _endpoint('Inicio', ends.start),
        for (var i = 0; i < route.length; i++) ...[
          if (i > 0 || !startIsFirst)
            if (route[i]['travel_time_from_prev_mins'] != null || route[i]['transport_mode'] != null)
              _leg(
                mode: route[i]['transport_mode']?.toString(),
                label: route[i]['transport_mode_label']?.toString(),
                mins: route[i]['travel_time_from_prev_mins'],
                km: route[i]['travel_distance_from_prev_km'],
                cost: route[i]['transport_cost_mxn'],
              ),
          _stop(i, route[i]),
        ],
        if (fl.isNotEmpty) ...[
          _leg(mode: fl['transport_mode']?.toString(), label: fl['transport_mode_label']?.toString(), mins: fl['mins'], km: fl['km'], cost: fl['transport_cost_mxn']),
          _endpoint(fl['to'] == 'origin' ? 'Regreso al inicio' : 'Fin', ends.end),
        ] else if (ends.end != null && route.isNotEmpty && !'${ends.end!['name']}'.contains('${route.last['name']}'))
          _endpoint('Fin', ends.end),
      ],
    );
  }

  Widget _map(Map<String, dynamic> o, ({Map<String, dynamic>? start, Map<String, dynamic>? end}) ends, double height) {
    final geometry = auditOptionGeometry(o);
    final mode = plannerModeOf('${o['transport_mode']}');
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: OsrmMapWidget(
        // Una llave por alternativa: el mapa se vuelve a dibujar al cambiar de alternativa.
        key: ValueKey('audit-map-$_sel-${o['option_id']}'),
        stops: _l(o['route']),
        startPoint: ends.start,
        endPoint: ends.end,
        routeGeometry: geometry.isEmpty ? null : geometry,
        routeLegs: auditOptionPieces(widget.delivery, o),
        height: height,
        isDark: Theme.of(context).brightness == Brightness.dark,
        modeIcon: mode.icon,
        modeLabel: mode.label,
        googleTravelMode: mode.googleTravelMode,
      ),
    );
  }

  Widget _json(String label, dynamic v) => Material(
    type: MaterialType.transparency,
    child: Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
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
              const JsonEncoder.withIndent('  ').convert(v),
              style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: OhtliColors.onyx),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final options = _options;
    if (options.isEmpty) {
      return const OhtliEmptyState(icon: Icons.alt_route_rounded, title: 'Sin alternativas', message: 'Este trabajo no entregó alternativas.');
    }
    final sel = _sel.clamp(0, options.length - 1);
    final o = options[sel];
    final a = widget.auditOptions.where((x) => x['option_id'] == o['option_id']).firstOrNull ?? widget.auditOptions.elementAtOrNull(sel) ?? const {};
    final r = widget.resultOptions.where((x) => x['option_id'] == o['option_id']).firstOrNull ?? widget.resultOptions.elementAtOrNull(sel) ?? const {};
    final ends = auditOptionEndpoints(widget.delivery, o);
    final limitations = _l(o['limitations']).map((e) => '$e').where((e) => e.trim().isNotEmpty).toList();
    final choices = _l(o['choices']).map((e) => '$e').where((e) => e.trim().isNotEmpty).toList();
    final missing = _l(o['required_places']).map(_m).where((p) => p['included'] == false).toList();
    final trazo = _m(o['trazo']);
    final wide = MediaQuery.sizeOf(context).width >= 1180;
    final headline = '${o['editorial_headline'] ?? r['editorial_headline'] ?? o['theme'] ?? ''}';

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          headline.isEmpty ? 'Alternativa ${sel + 1}' : headline,
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
        ),
        Text(
          [
            '${o['option_id'] ?? ''}',
            if (o['theme'] != null) '${o['theme']}',
            if (o['variant_label'] != null) '${o['variant_label']}',
            'textos: ${o['narration_source'] ?? r['narration_source'] ?? a['narration_source'] ?? '?'}',
            if (a['travel_matrix_provider'] != null) 'traslados: ${a['travel_matrix_provider']}',
          ].join(' · '),
          style: _t(12, c: OhtliColors.subtleText),
        ),
        const SizedBox(height: 10),
        _pills(o, a),
        if (limitations.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final l in limitations)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: OhtliColors.warningText),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(l, style: _t(12.5, c: OhtliColors.warningText)),
                ),
              ],
            ),
        ],
        if (choices.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Decidió el motor: ${choices.join(' · ')}', style: _t(12.5)),
          ),
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Lo nombrado que no entró: ${missing.map((p) => '${p['name']} (${p['reason'] == 'closed' ? 'cerrado' : 'no cupo'})').join(', ')}',
              style: _t(12.5, c: OhtliColors.warningText),
            ),
          ),
        const SizedBox(height: 14),
        _stops(o, ends),
        if ('${r['route_rationale'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Orden: ${r['route_rationale']}', style: _t(12, c: OhtliColors.subtleText)),
          ),
      ],
    );

    final mapNote = Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        trazo.isEmpty && auditOptionGeometry(o).isEmpty
            ? 'El motor no entregó trazo: el mapa une las paradas en recta.'
            : [
                'Trazo${trazo['provider'] != null ? ' de ${trazo['provider']}' : ''}',
                if (trazo['profile'] != null) 'perfil ${trazo['profile']}',
                '${trazo['puntos'] ?? auditOptionGeometry(o).length} puntos${trazo['puntos_originales'] != null ? ' (de ${trazo['puntos_originales']})' : ''}',
              ].join(' · '),
        style: _t(11.5, c: OhtliColors.subtleText),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _card([
          Text(
            'Alternativas entregadas',
            style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
          ),
          const SizedBox(height: 6),
          _note(),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < options.length; i++)
                OhtliChoiceChip(
                  label: 'Alternativa ${i + 1} · ${_l(options[i]['route']).length} paradas',
                  icon: Icons.alt_route_rounded,
                  selected: i == sel,
                  onTap: () => setState(() => _sel = i),
                ),
            ],
          ),
        ]),
        _card([
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: info),
                const SizedBox(width: 18),
                SizedBox(
                  width: 560,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_map(o, ends, 460), mapNote]),
                ),
              ],
            )
          else ...[
            _map(o, ends, 320),
            mapNote,
            const SizedBox(height: 14),
            info,
          ],
          const SizedBox(height: 8),
          _json('Lo entregado (JSON)', o),
        ]),
      ],
    );
  }
}
