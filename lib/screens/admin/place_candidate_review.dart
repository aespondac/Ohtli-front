import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;
import '../../models/poi_model.dart';
import '../../services/place_candidates_service.dart';
import '../../theme/colors.dart';
import '../../widgets/ohtli_ui.dart';
import '../../widgets/poi_detail_dialog.dart';
import 'place_fields_editor.dart';

export 'place_fields_editor.dart' show parseCoords;

/// Revisión humana de un lugar (solo superusuario).
///
/// A la izquierda, la ficha completa tal como la verá la gente. Aparte, lo que hay que verificar:
///  - alta (candidato de DENUE): por qué cayó a revisión y qué dice cada fuente de cada dato. La
///    ficha la arma el motor igual que el alta y la guarda: lo que se ve es lo que se da de alta.
///  - existente (ya en el catálogo): qué agente lo mandó, por qué, su evidencia y lo que sugiere.
/// En los dos, «Toda la ficha» deja corregir cualquier dato, el que ve la gente y el interno.
class PlaceCandidateReview extends StatefulWidget {
  final PlaceCandidate candidate;
  const PlaceCandidateReview({super.key, required this.candidate});

  /// Abre la revisión. Devuelve el mensaje de la decisión, o null si se cerró sin decidir.
  static Future<String?> open(BuildContext context, PlaceCandidate candidate) => showDialog<String>(
    context: context,
    barrierDismissible: false, // no perder correcciones por un clic afuera
    builder: (_) => PlaceCandidateReview(candidate: candidate),
  );

  @override
  State<PlaceCandidateReview> createState() => _PlaceCandidateReviewState();
}

/// Lo que dice una fuente de un dato.
class _Src {
  final String source;
  final String text;
  final bool? agrees; // true: coincide · false: no coincide · null: sin juicio
  final VoidCallback? use;
  const _Src(this.source, this.text, {this.agrees, this.use});
}

/// Código postal de cinco dígitos (DENUE lo guarda como número: 2490 es 02490).
String postalCode(Object? cp) {
  final t = (cp ?? '').toString().trim();
  return RegExp(r'^\d{1,5}$').hasMatch(t) ? t.padLeft(5, '0') : t;
}

/// Nombre con espacios normalizados (como lo guarda el motor).
String cleanSpaces(String s) => s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

class _PlaceCandidateReviewState extends State<PlaceCandidateReview> {
  PlaceCandidate get c => widget.candidate;

  late final TextEditingController _name = TextEditingController(text: c.name);
  late final TextEditingController _address = TextEditingController(text: c.address);
  late final TextEditingController _coords = TextEditingController(text: c.hasLocation ? '${c.lat}, ${c.lng}' : '');
  final TextEditingController _note = TextEditingController();
  late String _category = kCandidateCategories.containsKey(c.category) ? c.category : kCandidateCategories.keys.first;
  late String _alcaldia = c.alcaldia;
  late String _status = c.initialStatus;

  Map<String, dynamic>? _place; // ficha que armó el motor (alta) o la del catálogo (existente)
  String? _builtKey; // nombre|categoría|ubicación con que se armó
  List<FieldSpec> _specs = const []; // todos los datos que se pueden editar
  final Map<String, dynamic> _edits = {}; // correcciones de «Toda la ficha» (válidas)
  final Map<String, String> _badFields = {}; // textos que no se entienden
  bool _loadingPreview = true;
  Object? _previewError;
  String? _busy;

  @override
  void initState() {
    super.initState();
    for (final t in [_name, _address, _coords]) {
      t.addListener(_changed);
    }
    _loadPreview();
  }

  @override
  void dispose() {
    for (final t in [_name, _address, _coords, _note]) {
      t.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  (double, double)? get _location => parseCoords(_coords.text);

  /// Lo que cambia la ficha armada (descripción, Wikipedia, contexto urbano).
  String get _key {
    final loc = _location;
    return '${cleanSpaces(_name.text)}|$_category|${loc?.$1.toStringAsFixed(6)}|${loc?.$2.toStringAsFixed(6)}';
  }

  /// Lo mandaron desde «Reportes de lugares»: al decidir se cierra el reporte y se le avisa a quien lo hizo.
  bool get _fromCommunity => c.requests.any((r) => r.agent == 'comunidad');

  bool get _stale => !c.isExisting && _place != null && _builtKey != null && _builtKey != _key;

  /// Datos del alta que se editan en «Por verificar» (no en «Toda la ficha»).
  static const Set<String> _verifyKeys = {'name', 'category', 'address', 'alcaldia', 'location', 'operational_status'};

  /// Solo los datos que el administrador cambió (lo demás queda como lo trajeron las fuentes).
  Map<String, dynamic> get _fields => {..._verifyFields, ..._edits};

  /// Lo que se corrigió en «Por verificar» (solo el alta).
  Map<String, dynamic> get _verifyFields {
    final out = <String, dynamic>{};
    if (c.isExisting) return out;
    final name = cleanSpaces(_name.text);
    if (name != c.name) out['name'] = name;
    if (_category != c.category) out['category'] = _category;
    final address = cleanSpaces(_address.text);
    if (address != cleanSpaces(c.address)) out['address'] = address;
    if (_alcaldia != c.alcaldia && kCdmxAlcaldias.contains(_alcaldia)) out['alcaldia'] = _alcaldia;
    final loc = _location;
    if (loc != null && (loc.$1 != c.lat || loc.$2 != c.lng)) out['location'] = {'lat': loc.$1, 'lng': loc.$2};
    if (_status != c.initialStatus) out['operational_status'] = _status;
    return out;
  }

  static const Map<String, String> _fieldNames = {
    'name': 'nombre',
    'category': 'categoría',
    'address': 'dirección',
    'alcaldia': 'alcaldía',
    'location': 'ubicación',
    'operational_status': 'estado',
  };

  String _label(String key) {
    final spec = _specs.where((f) => f.key == key).firstOrNull;
    return _fieldNames[key] ?? spec?.label.toLowerCase() ?? kFieldShortLabels[key] ?? key;
  }

  String? get _invalid {
    if (!c.isExisting) {
      if (cleanSpaces(_name.text).length < 2) return 'Falta el nombre.';
      if (_location == null) return 'Las coordenadas no se entienden. Usa «19.4141, -99.1602».';
    }
    if (_badFields.isNotEmpty) return 'Revisa: ${_badFields.keys.map(_label).join(', ')}.';
    return null;
  }

  Future<void> _loadPreview() async {
    setState(() {
      _loadingPreview = true;
      _previewError = null;
    });
    final key = _key;
    try {
      final ok = !c.isExisting && cleanSpaces(_name.text).length >= 2 && _location != null;
      final res = await PlaceCandidatesService.preview(c.id, fields: ok ? _verifyFields : const {});
      if (!mounted) return;
      setState(() {
        _place = res.place;
        if (res.fields.isNotEmpty) _specs = res.fields;
        _builtKey = ok ? key : '${c.name}|${c.category}|${c.lat?.toStringAsFixed(6)}|${c.lng?.toStringAsFixed(6)}';
        _loadingPreview = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _previewError = e;
          _loadingPreview = false;
        });
      }
    }
  }

  /// La ficha que se ve: la del motor (o una mínima mientras llega) con las correcciones encima.
  Poi get _poi {
    final base = Map<String, dynamic>.from(
      _place ??
          {
            'poi_id': c.id,
            'name': c.name,
            'category': c.category,
            'address': c.address,
            'alcaldia': c.alcaldia,
            'location': {'lat': c.lat, 'lng': c.lng},
            'actividad_economica': (c.denue['actividad'] ?? '').toString(),
          },
    )..addAll(_edits);
    if (c.isExisting) return Poi.fromMap(base..['poi_id'] = c.id, c.id);
    final loc = _location;
    base
      ..['poi_id'] = c.id
      ..['name'] = cleanSpaces(_name.text).isEmpty ? c.name : cleanSpaces(_name.text)
      ..['category'] = _category
      ..['address'] = cleanSpaces(_address.text)
      ..['operational_status'] = _status
      ..['location'] = loc != null ? {'lat': loc.$1, 'lng': loc.$2} : {'lat': c.lat, 'lng': c.lng};
    return Poi.fromMap(base, c.id);
  }

  Future<void> _decide({required bool approve}) async {
    final name = cleanSpaces(_name.text).isEmpty ? c.name : cleanSpaces(_name.text);
    final shownName = (_edits['name'] ?? name).toString();
    if (approve && _invalid != null) {
      _toast(_invalid!, error: true);
      return;
    }
    final fields = approve ? _fields : const <String, dynamic>{};
    final changed = fields.keys.map(_label).join(', ');
    final existing = c.isExisting;
    final String title;
    final List<String> body;
    if (approve) {
      title = existing ? '¿Guardar «$shownName» como verificado?' : '¿Dar de alta «$shownName»?';
      body = [
        existing
            ? (changed.isEmpty
                  ? 'No cambias ningún dato: queda anotado que lo revisaste y que está bien.'
                  : 'Se guardan tus correcciones en el catálogo y la gente las verá en la ficha.')
            : 'Entra al catálogo con la ficha que estás viendo y el recomendador lo podrá usar.',
        if (changed.isNotEmpty) 'Corriges: $changed.',
        if (changed.isNotEmpty) 'Lo que corriges queda fijo: los refrescos automáticos ya no lo cambian.',
        if (_edits.containsKey('semantic_description')) 'Cambiaste la receta: el vector se vuelve a calcular.',
        if (!existing && _status == 'closed_temporarily') 'Entrará como cerrado temporalmente.',
        if (_stale) 'Cambiaste el nombre, la categoría o la ubicación: la descripción se vuelve a armar al guardar.',
        if (existing && _fromCommunity)
          changed.isEmpty
              ? 'A quien lo reportó se le avisa que revisaste el lugar y se quedó como estaba.'
              : 'A quien lo reportó se le avisa que su reporte se aprobó.',
        'Queda anotado que lo revisaste tú y quién lo mandó a revisión.',
      ];
    } else {
      title = existing ? '¿Sacar «${c.name}» del catálogo?' : '¿Rechazar «${c.name}»?';
      body = [
        existing
            ? 'Deja de aparecer en la app y en las recomendaciones. Queda anotado quién lo sacó y por qué; '
                  'se puede volver a meter desde el motor.'
            : 'No entrará al catálogo y el alta no lo volverá a proponer.',
        if (existing && _fromCommunity)
          'Si el reporte no tiene razón, mejor usa «Verificar» sin cambios: el lugar se queda y se le avisa a quien lo reportó.',
        if (_note.text.trim().isNotEmpty) 'Motivo: ${_note.text.trim()}',
      ];
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 440,
          child: Text(body.join('\n\n'), style: GoogleFonts.inter(fontSize: 13.5, height: 1.45)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: approve ? OhtliColors.stormyTeal : OhtliColors.accentFill,
              foregroundColor: Colors.white,
            ),
            child: Text(_actionLabel(approve)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = approve ? 'approve' : 'reject');
    try {
      if (approve) {
        await PlaceCandidatesService.approve(c.id, fields: fields, note: _note.text.trim());
      } else {
        await PlaceCandidatesService.reject(c.id, note: _note.text.trim());
      }
      if (!mounted) return;
      Navigator.of(context).pop(switch ((approve, existing)) {
        (true, true) => '«$shownName» quedó verificado${changed.isEmpty ? '' : ' con tus correcciones'}.',
        (true, false) => '«$shownName» ya está en el catálogo.',
        (false, true) => '«${c.name}» salió del catálogo.',
        (false, false) => '«${c.name}» quedó fuera.',
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      _toast(engineError(e, 'No se pudo completar. Intenta de nuevo.'), error: true);
    }
  }

  String _actionLabel(bool approve) =>
      c.isExisting ? (approve ? 'Guardar y verificar' : 'Sacar del catálogo') : (approve ? 'Dar de alta' : 'Rechazar');

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.inter()),
        backgroundColor: error ? OhtliColors.warning : OhtliColors.stormyTeal,
      ),
    );
  }

  // ---------- Textos de las fuentes ----------

  static String _meters(Object? v) => v is num ? '${v.round()} m' : '';
  static String _human(Object? v) => (v ?? '').toString().replaceAll('_', ' ').trim();
  static Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

  static String _titleCase(String s) =>
      s.toLowerCase().split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' ');

  static String googleStatus(Object? s) => switch ((s ?? '').toString()) {
    'OPERATIONAL' => 'Abierto',
    'CLOSED_TEMPORARILY' => 'Cerrado temporalmente',
    'CLOSED_PERMANENTLY' => 'Cerrado definitivamente',
    '' => 'Sin dato',
    final x => x,
  };

  /// Por qué cayó a revisión, con los datos de este lugar.
  String get reasonDetail {
    final n = c.sources('nombre');
    final cat = c.sources('categoria');
    switch (c.reason) {
      case 'probable':
        final near = _map(n['google_cercano']);
        final ov = c.overture;
        final conf = ov?['confidence'] is num ? '${((ov!['confidence'] as num) * 100).round()} % de confianza' : '';
        final where = [
          conf,
          if (ov?['distance_m'] is num) 'a ${_meters(ov!['distance_m'])}',
        ].where((s) => s.isNotEmpty).join(', ');
        return 'Overture lo tiene${where.isEmpty ? '' : ' ($where)'}, pero Google no lo encontró con ese nombre'
            '${near != null && (near['name'] ?? '').toString().isNotEmpty ? '; lo más parecido fue «${near['name']}» a ${_meters(near['distance_m'])}' : ''}. '
            'Confirma que existe y que el nombre es el correcto.';
      case 'posible_duplicado':
        final s = c.similar;
        return 'Google lo confirma, pero el catálogo ya tiene ${s == null ? 'un lugar con un nombre parecido' : '«${s['name']}» a ${_meters(s['distance_m'])}'}. '
            'Si es el mismo lugar, recházalo; si es otro (otra sucursal u otro giro), apruébalo.';
      case 'cerrado_temporal':
        return 'Google dice que cerró temporalmente. Si confirmaste que ya abrió, cambia el estado a «Operando»; '
            'si no, entra como cerrado temporalmente o recházalo.';
      case 'revisar_tipo':
        return 'Google lo tiene como «${_human(cat['google'])}» y DENUE como «${(cat['denue'] ?? 'sin dato')}». '
            'Elige la categoría correcta, o recházalo si no es un lugar para el catálogo.';
      case 'posible_solo_adultos':
        final hint = adultHintText(c.adultHint);
        return '${hint.isEmpty ? c.reasonText : '$hint.'} '
            'Si es solo para adultos por contenido sexual, pon «Solo para adultos (+18)» en «Sí» en «Toda la ficha».';
    }
    return c.reasonText;
  }

  String get _mapsUrl {
    final pid = (c.google?['place_id'] ?? '').toString();
    if (pid.isNotEmpty) {
      return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(c.name)}&query_place_id=${Uri.encodeComponent(pid)}';
    }
    final loc = _location;
    return 'https://www.google.com/maps/search/?api=1&query=${loc?.$1 ?? c.lat},${loc?.$2 ?? c.lng}';
  }

  List<String> get _sites {
    final out = <String>[];
    final o = c.overture;
    if (o != null && o['sitios'] is List) {
      out.addAll((o['sitios'] as List).map((e) => e.toString()).where((s) => s.startsWith('http')));
    }
    final w = (c.denue['sitio_internet'] ?? '').toString().trim();
    if (w.isNotEmpty) out.add(w.startsWith('http') ? w : 'https://$w');
    return out.toSet().take(3).toList();
  }

  // ---------- Panel «Por verificar» ----------

  InputDecoration _input(String hint) => InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: GoogleFonts.inter(fontSize: 13, color: OhtliColors.subtleText),
    filled: true,
    fillColor: OhtliColors.inputBg,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
  );

  TextStyle get _fieldStyle => GoogleFonts.inter(fontSize: 14, color: OhtliColors.onyx, fontWeight: FontWeight.w600);

  Widget _dropdown(String value, Map<String, String> options, ValueChanged<String> onChanged) {
    final items = {if (!options.containsKey(value) && value.isNotEmpty) value: value, ...options};
    return DropdownButtonFormField<String>(
      initialValue: value.isEmpty ? null : value,
      isExpanded: true,
      decoration: _input('Elige una opción'),
      dropdownColor: OhtliColors.cardBg,
      style: _fieldStyle,
      items: [
        for (final e in items.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _busy != null ? null : (v) => v == null ? null : setState(() => onChanged(v)),
    );
  }

  Widget _sourceRow(_Src s) {
    final (IconData? icon, Color color) = switch (s.agrees) {
      true => (Icons.check_circle_rounded, OhtliColors.stormyTeal),
      false => (Icons.error_outline_rounded, OhtliColors.warning),
      null => (null, OhtliColors.subtleText),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 70,
            child: Text(
              s.source,
              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: OhtliColors.accentText),
            ),
          ),
          Expanded(
            child: Text(s.text, style: GoogleFonts.inter(fontSize: 12.5, height: 1.35, color: OhtliColors.onyx)),
          ),
          if (icon != null) ...[const SizedBox(width: 6), Icon(icon, size: 15, color: color)],
          if (s.use != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: InkWell(
                onTap: _busy != null ? null : s.use,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  child: Text(
                    'Usar',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: OhtliColors.stormyTeal),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _item({
    required String label,
    required IconData icon,
    required bool flagged,
    required List<_Src> sources,
    Widget? editor,
    String? hint,
    List<Widget> links = const [],
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: flagged ? OhtliColors.warning.withValues(alpha: 0.75) : OhtliColors.cardBorder,
          width: flagged ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: flagged ? OhtliColors.warningText : OhtliColors.subtleText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w800, color: OhtliColors.onyx),
                ),
              ),
              if (flagged)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: OhtliColors.warning.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Motivo de la revisión',
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: OhtliColors.warningText,
                    ),
                  ),
                ),
            ],
          ),
          if (editor != null) ...[const SizedBox(height: 10), editor],
          ...sources.map(_sourceRow),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(hint, style: GoogleFonts.inter(fontSize: 11.5, height: 1.35, color: OhtliColors.subtleText)),
            ),
          if (links.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 4, children: links),
            ),
        ],
      ),
    );
  }

  Widget _link(String label, String url, {IconData icon = Icons.open_in_new_rounded}) => TextButton.icon(
    onPressed: () => web.window.open(url, '_blank'),
    icon: Icon(icon, size: 15),
    label: Text(label, style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600)),
    style: TextButton.styleFrom(
      foregroundColor: OhtliColors.stormyTeal,
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
  );

  List<Widget> _dataItems() {
    final n = c.sources('nombre');
    final cat = c.sources('categoria');
    final dir = c.sources('direccion');
    final ub = c.sources('ubicacion');
    final st = c.sources('estado');
    final name = cleanSpaces(_name.text);
    _Src nameSrc(String source, Object? value, {bool? agrees, bool title = false}) {
      final v = (value ?? '').toString().trim();
      if (v.isEmpty) return _Src(source, 'Sin dato');
      final use = title ? _titleCase(v) : v;
      return _Src(source, v, agrees: agrees, use: use == name ? null : () => setState(() => _name.text = use));
    }

    final near = _map(n['google_cercano']);
    final googleName = (n['google'] ?? '').toString().isNotEmpty
        ? nameSrc('Google', n['google'], agrees: n['google_igual'] as bool?)
        : _Src(
            'Google',
            near != null && (near['name'] ?? '').toString().isNotEmpty
                ? 'No lo encontró con ese nombre; lo más parecido fue «${near['name']}» a ${_meters(near['distance_m'])}'
                : (c.google == null ? 'Sin consulta' : 'No lo encontró'),
            agrees: c.google == null ? null : false,
          );
    final address = [
      (dir['denue'] ?? '').toString(),
      if ((dir['colonia'] ?? '').toString().isNotEmpty) 'Col. ${dir['colonia']}',
      if ((dir['cp'] ?? '').toString().isNotEmpty) 'CP ${postalCode(dir['cp'])}',
      (dir['alcaldia'] ?? '').toString(),
    ].where((s) => s.trim().isNotEmpty).join(', ');
    final googleType = [
      _human(cat['google']),
      if (cat['google_tipos'] is List) '(${(cat['google_tipos'] as List).take(3).map(_human).join(', ')})',
    ].where((s) => s.isNotEmpty).join(' ');

    return [
      _item(
        label: 'Nombre',
        icon: Icons.badge_outlined,
        flagged: c.flagged == 'nombre',
        editor: TextField(
          controller: _name,
          enabled: _busy == null,
          style: _fieldStyle,
          decoration: _input('Nombre del lugar'),
        ),
        sources: [
          nameSrc('DENUE', n['denue'], title: true),
          googleName,
          if (c.overture != null) nameSrc('Overture', n['overture'], agrees: n['overture_igual'] as bool?),
        ],
      ),
      _item(
        label: 'Categoría',
        icon: Icons.category_outlined,
        flagged: c.flagged == 'categoria',
        editor: _dropdown(_category, kCandidateCategories, (v) => _category = v),
        sources: [
          _Src('DENUE', (cat['denue'] ?? 'Sin dato').toString()),
          _Src('Google', googleType.isEmpty ? (c.google == null ? 'Sin consulta' : 'Sin dato') : googleType),
          if (c.overture != null)
            _Src('Overture', _human(cat['overture']).isEmpty ? 'Sin dato' : _human(cat['overture'])),
        ],
      ),
      _item(
        label: 'Estado',
        icon: Icons.storefront_outlined,
        flagged: c.flagged == 'estado',
        editor: _dropdown(_status, kCandidateStatuses, (v) => _status = v),
        sources: [
          _Src(
            'Google',
            googleStatus(st['google']),
            agrees: st['google'] == null ? null : (st['google'] == 'OPERATIONAL') == (_status == 'operational'),
          ),
          if (c.overture != null) _Src('Overture', st['overture'] == null ? 'Sin dato' : _human(st['overture'])),
        ],
      ),
      if (c.flagged == 'duplicado' || c.similar != null)
        _item(
          label: '¿Ya está en el catálogo?',
          icon: Icons.copy_all_rounded,
          flagged: c.flagged == 'duplicado',
          sources: [
            _Src(
              'Catálogo',
              c.similar == null
                  ? 'Sin un lugar parecido cerca'
                  : '«${c.similar!['name']}» a ${_meters(c.similar!['distance_m'])} de este punto',
              agrees: c.similar == null ? true : false,
            ),
          ],
          hint: 'Si es el mismo lugar, recházalo para no repetirlo. Si es otra sucursal u otro giro, apruébalo.',
          links: [
            if (c.similar != null && c.hasLocation)
              _link(
                'Ver «${c.similar!['name']}» en Google Maps',
                'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent('${c.similar!['name']}')}%20${c.lat},${c.lng}',
              ),
          ],
        ),
      _item(
        label: 'Dirección',
        icon: Icons.signpost_outlined,
        flagged: false,
        editor: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _address,
              enabled: _busy == null,
              style: _fieldStyle,
              decoration: _input('Calle y número'),
            ),
            const SizedBox(height: 8),
            _dropdown(_alcaldia, {for (final a in kCdmxAlcaldias) a: a}, (v) => _alcaldia = v),
          ],
        ),
        sources: [_Src('DENUE', address.isEmpty ? 'Sin dato' : address)],
        hint: 'Solo DENUE trae la dirección; Google y Overture no la guardamos.',
      ),
      _item(
        label: 'Ubicación',
        icon: Icons.place_outlined,
        flagged: false,
        editor: TextField(
          controller: _coords,
          enabled: _busy == null,
          style: _fieldStyle,
          decoration: _input(
            '19.4141, -99.1602',
          ).copyWith(errorText: _location == null ? 'No se entienden las coordenadas' : null),
        ),
        sources: [
          _Src('DENUE', 'Es el punto de DENUE (INEGI)'),
          if (ub['google_m'] is num)
            _Src(
              'Google',
              'Lo ubica a ${_meters(ub['google_m'])} de este punto',
              agrees: (ub['google_m'] as num) <= 150,
            ),
          if (ub['overture_m'] is num)
            _Src(
              'Overture',
              'Lo ubica a ${_meters(ub['overture_m'])} de este punto',
              agrees: (ub['overture_m'] as num) <= 150,
            ),
        ],
        hint: 'Para moverlo, en Google Maps haz clic derecho sobre el lugar, copia las coordenadas y pégalas aquí.',
        links: [_link('Ver en Google Maps', _mapsUrl, icon: Icons.map_outlined)],
      ),
    ];
  }

  Widget _reasonCard() {
    final tone = c.reason == 'probable' ? OhtliColors.accent : OhtliColors.warning;
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tone.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'POR QUÉ ESTÁ EN REVISIÓN',
                  style: OhtliUi.eyebrow(c.reason == 'probable' ? OhtliColors.accentText : OhtliColors.warningText),
                ),
              ),
              for (final a in c.agents) agentChip(a),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            kCandidateReasons[c.reason] ?? c.reason,
            style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx),
          ),
          const SizedBox(height: 4),
          Text(reasonDetail, style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: OhtliColors.onyx)),
        ],
      ),
    );
  }

  /// Aviso de que el alta puede ser solo para adultos (contenido sexual): lo que dice cada fuente. No es una
  /// etiqueta pública; el administrador fija el dato en «Toda la ficha».
  Widget _adultCard() {
    final hint = adultHintText(c.adultHint);
    if (hint.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('candidate_adult_hint'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: OhtliColors.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OhtliColors.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.eighteen_up_rating_outlined, size: 20, color: OhtliColors.warningText),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PUEDE SER SOLO PARA ADULTOS', style: OhtliUi.eyebrow(OhtliColors.warningText)),
                const SizedBox(height: 4),
                Text('$hint.', style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: OhtliColors.onyx)),
                const SizedBox(height: 4),
                Text(
                  c.adultByName
                      ? 'Por el nombre ya entra con «Solo para adultos (+18)» en «Sí». Si no lo es, cámbialo en «Toda la ficha».'
                      : 'Overture tiene ruido: confírmalo. Si lo es, pon «Solo para adultos (+18)» en «Sí» en «Toda la ficha».',
                  style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: OhtliColors.subtleText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Pastilla con el agente que mandó el lugar a revisión.
  static Widget agentChip(String agent) => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: OhtliColors.stormyTeal.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.smart_toy_outlined, size: 12, color: OhtliColors.stormyTeal),
        const SizedBox(width: 4),
        Text(
          kAgentNames[agent] ?? humanizeKey(agent),
          style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, color: OhtliColors.stormyTeal),
        ),
      ],
    ),
  );

  static String _date(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    return d == null ? '' : '${d.day}/${d.month}/${d.year}';
  }

  /// Evidencia que dejó un agente: un renglón por dato (o el texto, si no es un mapa).
  List<Widget> _evidence(Object? ev) {
    if (ev == null) return const [];
    final rows = ev is Map
        ? ev.entries.map((e) => _Src(_evidenceLabel(e.key.toString()), evidenceSummary(e.value)))
        : [_Src('Evidencia', evidenceSummary(ev, max: 400))];
    return rows.map(_sourceRow).toList();
  }

  /// Nombre de un dato de la evidencia: el del campo de la ficha si lo es («Horario», no «Opening hours»).
  String _evidenceLabel(String key) {
    final spec = _specs.where((f) => f.key == key).firstOrNull;
    final short = kFieldShortLabels[key];
    return spec?.label ?? humanizeKey(short ?? key);
  }

  /// Qué agente lo mandó y por qué (lugares del catálogo).
  Widget _requestsCard() => Container(
    margin: const EdgeInsets.only(top: 16),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: OhtliColors.warning.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: OhtliColors.warning.withValues(alpha: 0.35)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('QUIÉN LO MANDÓ Y POR QUÉ', style: OhtliUi.eyebrow(OhtliColors.warningText)),
        if (c.requests.isEmpty) ...[
          const SizedBox(height: 6),
          Text(c.reasonText, style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: OhtliColors.onyx)),
        ],
        for (final r in c.requests) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  kCandidateReasons[r.reason] ?? humanizeKey(r.reason),
                  style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w800, color: OhtliColors.onyx),
                ),
              ),
              agentChip(r.agent),
            ],
          ),
          const SizedBox(height: 4),
          Text(r.detail, style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: OhtliColors.onyx)),
          ..._evidence(r.evidence),
          if (r.suggestions.isNotEmpty)
            _sourceRow(
              _Src(
                'Sugiere',
                r.suggestions.entries.map((e) => '${_label(e.key)}: ${fieldSummary(e.value, max: 80)}').join(' · '),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                if (_date(r.askedAt).isNotEmpty) 'Lo pidió el ${_date(r.askedAt)}',
                if (r.times > 1) '${r.times} veces (la última el ${_date(r.lastAt)})',
              ].join(' · '),
              style: GoogleFonts.inter(fontSize: 11.5, color: OhtliColors.subtleText),
            ),
          ),
        ],
      ],
    ),
  );

  /// «Toda la ficha»: cualquier dato, el que ve la gente y el interno.
  List<Widget> _allFields() => [
    const SizedBox(height: 20),
    Text('TODA LA FICHA', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
    const SizedBox(height: 2),
    Text(
      c.isExisting
          ? 'Corrige cualquier dato. La ficha de la izquierda cambia al momento; se guarda al verificar.'
          : 'Cualquier otro dato de la ficha que armó el motor. Nombre, categoría, estado, dirección y ubicación se corrigen arriba.',
      style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: OhtliColors.subtleText),
    ),
    const SizedBox(height: 8),
    if (_specs.isEmpty)
      Text(
        _loadingPreview ? 'Cargando los datos…' : 'Sin la ficha del motor no se pueden editar los demás datos.',
        style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
      )
    else
      PlaceFieldsEditor(
        fields: _specs,
        place: _place ?? const {},
        edits: _edits,
        errors: _badFields,
        skip: c.isExisting ? const {} : _verifyKeys,
        suggestions: c.suggestions,
        enabled: _busy == null,
        onEdit: (k, v) => setState(() => _edits[k] = v),
        onReset: (k) => setState(() => _edits.remove(k)),
        onError: (k, e) => setState(() => e == null ? _badFields.remove(k) : _badFields[k] = e),
      ),
  ];

  Widget _previewState() {
    Widget row(Widget lead, String text, {Widget? action}) => Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: OhtliColors.stormyTeal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: GoogleFonts.inter(fontSize: 12.5, height: 1.35, color: OhtliColors.onyx)),
          ),
          ?action,
        ],
      ),
    );
    if (_loadingPreview) {
      return row(
        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        c.isExisting ? 'Cargando la ficha del catálogo…' : 'Armando la ficha como quedará en el catálogo…',
      );
    }
    if (_previewError != null) {
      return row(
        Icon(Icons.cloud_off_rounded, size: 18, color: OhtliColors.warningText),
        'No se pudo armar la ficha: ${engineError(_previewError!, 'intenta de nuevo')}. Lo que ves son solo los datos de las fuentes.',
        action: TextButton(onPressed: _loadPreview, child: const Text('Reintentar')),
      );
    }
    if (_stale) {
      return row(
        Icon(Icons.refresh_rounded, size: 18, color: OhtliColors.stormyTeal),
        'Cambiaste el nombre, la categoría o la ubicación: la descripción se arma otra vez.',
        action: TextButton(onPressed: _invalid == null ? _loadPreview : null, child: const Text('Actualizar')),
      );
    }
    return const SizedBox.shrink();
  }

  /// Título del panel. En escritorio queda fijo arriba, donde también va el botón de cerrar de la ficha.
  Widget _header() => Padding(
    padding: const EdgeInsets.only(right: 48),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.fact_check_rounded, size: 14, color: OhtliColors.accentText),
            const SizedBox(width: 6),
            Text('POR VERIFICAR', style: OhtliUi.eyebrow(OhtliColors.accentText)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          c.isExisting
              ? (_fromCommunity ? 'Alguien reportó este lugar' : 'Un agente pide tu revisión')
              : 'Antes de darlo de alta',
          style: OhtliUi.title(size: 21),
        ),
      ],
    ),
  );

  List<Widget> _content() {
    final changes = _fields.keys.map(_label).toList();
    if (c.isExisting) {
      return [_requestsCard(), _previewState(), ..._allFields(), ..._closing(changes)];
    }
    final d = c.denue;
    final extra = [
      if ((d['tamano'] ?? '').toString().isNotEmpty) d['tamano'].toString(),
      if ((d['fecha_alta'] ?? '').toString().isNotEmpty) 'registrado en ${d['fecha_alta']}',
      if ((d['razon_social'] ?? '').toString().isNotEmpty) 'razón social: ${d['razon_social']}',
    ].join(' · ');
    final checked = DateTime.tryParse(c.checkedAt ?? '');
    return [
      _reasonCard(),
      _adultCard(),
      _previewState(),
      const SizedBox(height: 18),
      Text('LO QUE DICE CADA FUENTE', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
      const SizedBox(height: 2),
      Text(
        'Corrige lo que no cuadre: la ficha de la izquierda cambia al momento y se guarda al aprobar.',
        style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: OhtliColors.subtleText),
      ),
      ..._dataItems(),
      if (extra.isNotEmpty || _sites.isNotEmpty || checked != null)
        _item(
          label: 'Más evidencia',
          icon: Icons.inventory_2_outlined,
          flagged: false,
          sources: [
            if (extra.isNotEmpty) _Src('DENUE', extra),
            if (c.overture?['fuentes'] is List)
              _Src('Overture', 'fuentes: ${(c.overture!['fuentes'] as List).join(', ')}'),
          ],
          hint: checked == null
              ? null
              : 'Google y Overture se consultaron el ${checked.day}/${checked.month}/${checked.year}.',
          links: [for (final s in _sites) _link(Uri.tryParse(s)?.host.replaceFirst('www.', '') ?? s, s)],
        ),
      ..._allFields(),
      ..._closing(changes),
    ];
  }

  /// Nota y resumen de lo que se va a corregir.
  List<Widget> _closing(List<String> changes) => [
    const SizedBox(height: 16),
    TextField(
      controller: _note,
      enabled: _busy == null,
      maxLines: 2,
      minLines: 1,
      style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx),
      decoration: _input(
        c.isExisting
            ? 'Nota (opcional): qué revisaste o por qué lo sacas'
            : 'Nota (opcional): qué revisaste o por qué lo rechazas',
      ),
    ),
    if (changes.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Vas a corregir: ${changes.join(', ')}.',
          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.stormyTeal),
        ),
      ),
  ];

  Widget _actions() => Row(
    children: [
      Expanded(
        child: SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            onPressed: _busy != null ? null : () => _decide(approve: false),
            icon: _busy == 'reject'
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.block_rounded, size: 18),
            label: Text(_actionLabel(false)),
            style: OutlinedButton.styleFrom(
              foregroundColor: OhtliColors.accent,
              side: BorderSide(color: OhtliColors.accent.withValues(alpha: 0.5)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: OhtliPrimaryButton(
          label: c.isExisting ? 'Verificar' : 'Aprobar',
          icon: Icons.verified_rounded,
          loading: _busy == 'approve',
          onPressed: _busy != null || _invalid != null ? null : () => _decide(approve: true),
          expand: true,
        ),
      ),
    ],
  );

  Widget _panel() => LayoutBuilder(
    builder: (context, box) {
      if (box.hasBoundedHeight) {
        // Escritorio: columna lateral con su propio scroll y la decisión siempre a la vista.
        return Container(
          decoration: BoxDecoration(
            color: OhtliColors.innerCardBg,
            border: Border(left: BorderSide(color: OhtliColors.cardBorder)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 26, 20, 4), child: _header()),
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: _content()),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: OhtliColors.cardBorder)),
                ),
                child: _actions(),
              ),
            ],
          ),
        );
      }
      // Celular: sección antes de la ficha.
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        decoration: BoxDecoration(
          color: OhtliColors.innerCardBg,
          border: Border(bottom: BorderSide(color: OhtliColors.cardBorder)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_header(), ..._content(), const SizedBox(height: 16), _actions()],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => PoiDetailDialog(poi: _poi, surface: 'admin_review', reviewPanel: _panel());
}
