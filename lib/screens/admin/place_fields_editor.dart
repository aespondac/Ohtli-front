import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/poi_model.dart';
import '../../services/photo_storage.dart';
import '../../services/place_candidates_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';
import '../../utils/web_helpers.dart' show pickFile;
import '../trips/trip_traveler_tools.dart' deferred as traveler;
import 'place_field_pickers.dart';

/// El motor dice en español qué no aceptó («Horario: …», «Ya se decidió: …»): eso se muestra tal cual,
/// para que la persona sepa qué corregir. Lo demás (red, 500 sin detalle) usa el aviso genérico.
String engineError(Object error, String fallback) {
  if (error is StateError) {
    final msg = error.message.trim();
    if (msg.isNotEmpty && !msg.startsWith('El servidor respondió')) return msg;
  }
  return friendlyError(error, fallback: fallback);
}

/// Coordenadas pegadas a mano o desde Google Maps ("19.41, -99.16" o un enlace con @19.41,-99.16).
(double, double)? parseCoords(String text) {
  final m = RegExp(r'(-?\d{1,2}\.\d+)\s*[,\s]\s*(-?\d{1,3}\.\d+)').firstMatch(text);
  if (m == null) return null;
  final lat = double.tryParse(m.group(1)!), lng = double.tryParse(m.group(2)!);
  return lat == null || lng == null ? null : (lat, lng);
}

/// Mismo valor sin importar el tipo exacto (1 y 1.0, mapas con otro orden de claves).
bool sameValue(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  try {
    return _canonical(a) == _canonical(b);
  } catch (_) {
    return a == b;
  }
}

String _canonical(Object? v) {
  Object? sort(Object? x) {
    if (x is Map) {
      final keys = x.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: sort(x[k])};
    }
    if (x is List) return x.map(sort).toList();
    return x;
  }

  return jsonEncode(sort(v));
}

/// Texto con que se muestra un valor en su editor.
String fieldText(FieldSpec f, Object? v) {
  if (v == null) return '';
  if (f.type == 'ubicacion' && v is Map) return '${v['lat']}, ${v['lng']}';
  if (v is Map || v is List) {
    if (f.type == 'lista' && v is List) return v.join(', ');
    return const JsonEncoder.withIndent('  ').convert(v);
  }
  return v.toString();
}

/// Resumen corto de un valor (datos que no se editan, evidencia de los agentes).
String fieldSummary(Object? v, {int max = 160}) {
  if (v == null) return 'Sin dato';
  if (v is bool) return v ? 'Sí' : 'No';
  if (v is Map && v.containsKey('lat') && v.containsKey('lng') && v.length <= 3) return '${v['lat']}, ${v['lng']}';
  final t = v is String ? v : (v is List && v.every((e) => e is String) ? v.join(', ') : jsonEncode(v));
  return t.length > max ? '${t.substring(0, max)}…' : t;
}

const _kWeekdays = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

/// La evidencia de un agente, legible: un mapa como «clave: valor · …» (los días de la semana en orden,
/// lo demás como llegó) y una lista de mapas como renglones separados por « | ». Nunca más de [max].
String evidenceSummary(Object? v, {int max = 220}) {
  String cut(String t) => t.length > max ? '${t.substring(0, max)}…' : t;
  if (v is Map && !(v.containsKey('lat') && v.containsKey('lng'))) {
    final keys = v.keys.map((k) => k.toString()).toList();
    final at = {for (var i = 0; i < keys.length; i++) keys[i]: i};
    int day(String k) => _kWeekdays.contains(k) ? _kWeekdays.indexOf(k) : 7;
    keys.sort((a, b) => day(a) != day(b) ? day(a).compareTo(day(b)) : at[a]!.compareTo(at[b]!));
    return cut(keys.map((k) => '${humanizeKey(k)}: ${evidenceSummary(v[k], max: 80)}').join(' · '));
  }
  if (v is List && v.isNotEmpty && v.every((e) => e is Map)) {
    return cut(v.map((e) => evidenceSummary(e, max: 120)).join(' | '));
  }
  return fieldSummary(v, max: max);
}

/// Valor de un dato a partir de lo que se escribió, o el error (el motor vuelve a validar al guardar).
(Object?, String?) parseFieldText(FieldSpec f, String text) {
  final t = text.trim();
  if (t.isEmpty) return f.required ? (null, 'No puede quedar vacío.') : (null, null);
  String? range(num n) {
    if ((f.min != null && n < f.min!) || (f.max != null && n > f.max!)) return 'Entre ${f.min} y ${f.max}.';
    return null;
  }

  switch (f.type) {
    case 'entero':
      final n = int.tryParse(t.replaceAll(',', ''));
      if (n == null) return (null, 'Debe ser un número entero.');
      return (n, range(n));
    case 'numero':
      final n = double.tryParse(t.replaceAll(',', ''));
      if (n == null) return (null, 'Debe ser un número.');
      return (n, range(n));
    case 'url':
      return t.startsWith('https://') && !t.contains(' ') ? (t, null) : (null, 'Debe ser un enlace https://');
    case 'ubicacion':
      final c = parseCoords(t);
      return c == null ? (null, 'Usa «19.4141, -99.1602».') : ({'lat': c.$1, 'lng': c.$2}, null);
    case 'mapa':
    case 'json':
      try {
        final v = jsonDecode(t);
        if (f.type == 'mapa' && v is! Map && v is! List) return (null, 'Debe ser un mapa {…} o una lista […].');
        return (v, null);
      } catch (_) {
        if (f.type == 'json') return (t, null);
        return (null, 'No es JSON válido.');
      }
    case 'texto':
      final one = t.split(RegExp(r'\s+')).join(' ');
      if (f.min != null && one.length < f.min!) return (null, 'Mínimo ${f.min} caracteres.');
      if (f.max != null && one.length > f.max!) return (null, 'Máximo ${f.max} caracteres.');
      return (one, null);
    default:
      return (t, null);
  }
}

/// Etiqueta de una opción fija.
String optionLabel(FieldSpec f, String value) {
  if (value.isEmpty) return 'Sin dato';
  // Categorías del catálogo (la principal y los usos del recinto): en español, con la clave
  if (f.key == 'category' || f.key == 'usos') return '${Poi.categoryLabel(value)} ($value)';
  return kFieldOptionLabels[value] ?? humanizeKey(value);
}

/// Editor de todos los datos de la ficha de un lugar: lo que ve la gente y lo interno.
///
/// Recibe los valores del motor y las correcciones; avisa cada corrección válida con [onEdit] (o
/// [onReset] si volvió al valor original) y cada texto que no se entiende con [onError].
class PlaceFieldsEditor extends StatefulWidget {
  final List<FieldSpec> fields;
  final Map<String, dynamic> place;
  final Map<String, dynamic> edits;
  final Map<String, String> errors;

  /// Datos que se editan en otra sección del panel.
  final Set<String> skip;

  /// Lo que sugirieron los agentes ({dato: valor}).
  final Map<String, dynamic> suggestions;
  final bool enabled;
  final void Function(String key, Object? value) onEdit;
  final void Function(String key) onReset;
  final void Function(String key, String? error) onError;

  const PlaceFieldsEditor({
    super.key,
    required this.fields,
    required this.place,
    required this.edits,
    required this.onEdit,
    required this.onReset,
    required this.onError,
    this.errors = const {},
    this.skip = const {},
    this.suggestions = const {},
    this.enabled = true,
  });

  @override
  State<PlaceFieldsEditor> createState() => _PlaceFieldsEditorState();
}

class _PlaceFieldsEditorState extends State<PlaceFieldsEditor> {
  final Map<String, TextEditingController> _text = {};
  final Map<String, TextEditingController> _adders = {};
  String _query = '';
  bool _showPublic = true;
  bool _showInternal = false;
  bool _uploading = false;

  static const _textTypes = {'texto', 'texto_largo', 'url', 'horario', 'entero', 'numero', 'ubicacion', 'mapa', 'json'};

  @override
  void didUpdateWidget(PlaceFieldsEditor old) {
    super.didUpdateWidget(old);
    if (!identical(old.place, widget.place)) {
      // La ficha se volvió a armar: los datos que nadie corrigió toman el valor nuevo.
      for (final f in widget.fields) {
        final c = _text[f.key];
        if (c != null && !widget.edits.containsKey(f.key) && !widget.errors.containsKey(f.key)) {
          c.text = fieldText(f, widget.place[f.key]);
        }
      }
    }
  }

  @override
  void dispose() {
    for (final c in [..._text.values, ..._adders.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Object? _value(String key) => widget.edits.containsKey(key) ? widget.edits[key] : widget.place[key];

  void _set(FieldSpec f, Object? value) {
    widget.onError(f.key, null);
    if (sameValue(value, widget.place[f.key])) {
      widget.onReset(f.key);
    } else {
      widget.onEdit(f.key, value);
    }
  }

  void _reset(FieldSpec f) {
    widget.onError(f.key, null);
    widget.onReset(f.key);
    _text[f.key]?.text = fieldText(f, widget.place[f.key]);
  }

  void _use(FieldSpec f, Object? value) {
    _set(f, value);
    _text[f.key]?.text = fieldText(f, value);
  }

  TextEditingController _controller(FieldSpec f) =>
      _text.putIfAbsent(f.key, () => TextEditingController(text: fieldText(f, _value(f.key))));

  InputDecoration _input(String hint, {String? error}) => InputDecoration(
    isDense: true,
    hintText: hint,
    errorText: error,
    errorMaxLines: 3,
    hintStyle: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
    filled: true,
    // Dentro de una tarjeta: el fondo de campo normal es del mismo color que la tarjeta en modo oscuro.
    fillColor: OhtliColors.innerCardBg,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: OhtliColors.cardBorder),
    ),
  );

  TextStyle get _style => GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx);

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áà]'), 'a')
      .replaceAll(RegExp('[éè]'), 'e')
      .replaceAll(RegExp('[íì]'), 'i')
      .replaceAll(RegExp('[óò]'), 'o')
      .replaceAll(RegExp('[úùü]'), 'u');

  bool _matches(FieldSpec f) {
    final q = _norm(_query.trim());
    return q.isEmpty || _norm('${f.label} ${f.key}').contains(q);
  }

  FieldSpec? _spec(String key) {
    for (final f in widget.fields) {
      if (f.key == key) return f;
    }
    return null;
  }

  /// Sube una foto desde el equipo y deja su enlace en «Foto (URL)». Si el crédito está vacío, pone a
  /// quien la subió. Nada se guarda en el lugar hasta que se guarda la ficha.
  Future<void> _uploadPhoto(FieldSpec f) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final messenger = ScaffoldMessenger.of(context);
    // La galería se abre ya, en el mismo toque; el recortador llega aparte (ver pickFile)
    final picking = pickFile(accept: 'image/*');
    await traveler.loadLibrary();
    if (!mounted) return;
    final dataUrl = await traveler.cropPickedPhoto(context, picking, aspectRatio: 4 / 3);
    if (dataUrl == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final id = DateTime.now().millisecondsSinceEpoch;
      final url = await PhotoStorage.uploadDataUrl('place_donations/${user.uid}/admin_$id.jpg', dataUrl);
      if (!mounted) return;
      _use(f, url);
      final credit = _spec('photo_credit');
      if (credit != null && credit.editable && (_value('photo_credit') ?? '').toString().trim().isEmpty) {
        _use(credit, (user.displayName ?? '').trim().isEmpty ? 'Ohtli' : user.displayName!.trim());
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: 'No se pudo subir la foto. Intenta de nuevo.'))));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Arma el horario eligiendo días y horas (place_field_pickers) y lo deja en formato OSM.
  Future<void> _buildHours(FieldSpec f) async {
    final osm = await buildOpeningHours(context, current: (_value(f.key) ?? '').toString());
    if (osm != null && mounted) _use(f, osm);
  }

  Widget _toolButton(String label, IconData icon, VoidCallback? onPressed, {bool busy = false}) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: onPressed,
      icon: busy
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(icon, size: 16),
      label: Text(label, style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700)),
      style: TextButton.styleFrom(
        foregroundColor: OhtliColors.stormyTeal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 30),
      ),
    ),
  );

  Widget _editor(FieldSpec f) {
    final enabled = widget.enabled;
    final error = widget.errors[f.key];
    if (_textTypes.contains(f.type)) {
      final multi = f.type == 'texto_largo' || f.type == 'mapa' || f.type == 'json';
      final field = TextField(
        controller: _controller(f),
        enabled: enabled,
        minLines: multi ? 2 : 1,
        maxLines: multi ? 10 : 1,
        keyboardType: f.type == 'entero' || f.type == 'numero' ? TextInputType.number : null,
        style: f.type == 'mapa' || f.type == 'json'
            ? GoogleFonts.robotoMono(fontSize: 12, color: OhtliColors.onyx)
            : _style,
        decoration: _input(switch (f.type) {
          'ubicacion' => '19.4141, -99.1602',
          'horario' => 'Mo-Fr 09:00-18:00; Sa 10:00-14:00',
          'url' => 'https://…',
          _ => 'Sin dato',
        }, error: error),
        onChanged: (t) {
          final (value, err) = parseFieldText(f, t);
          if (err != null) {
            widget.onError(f.key, err);
          } else {
            _set(f, value);
          }
        },
      );
      // Horario: se puede armar con días y horas. Foto: se puede subir desde el equipo.
      if (f.type == 'horario') {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [field, _toolButton('Armar horario', Icons.schedule_rounded, enabled ? () => _buildHours(f) : null)],
        );
      }
      if (f.key == 'photo_url') {
        final url = (_value(f.key) ?? '').toString();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (url.startsWith('https://'))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      url,
                      height: 120,
                      width: 160,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            field,
            _toolButton(
              url.isEmpty ? 'Subir foto' : 'Subir otra foto',
              Icons.add_a_photo_outlined,
              enabled && !_uploading ? () => _uploadPhoto(f) : null,
              busy: _uploading,
            ),
          ],
        );
      }
      return field;
    }
    if (f.type == 'si_no') {
      final v = _value(f.key);
      Widget chip(String label, bool? value) => ChoiceChip(
        label: Text(label, style: GoogleFonts.inter(fontSize: 12.5)),
        selected: v == value,
        onSelected: enabled ? (_) => _set(f, value) : null,
      );
      return Wrap(spacing: 6, children: [chip('Sí', true), chip('No', false), chip('Sin dato', null)]);
    }
    if (f.type == 'opcion') {
      final v = (_value(f.key) ?? '').toString();
      final options = <String>[
        if (!f.required) '',
        ...?f.options,
        if (v.isNotEmpty && !(f.options ?? const []).contains(v)) v,
      ];
      return DropdownButtonFormField<String>(
        key: ValueKey('${f.key}|$v'),
        initialValue: options.contains(v) ? v : null,
        isExpanded: true,
        decoration: _input('Elige una opción', error: error),
        dropdownColor: OhtliColors.cardBg,
        style: _style,
        items: [
          for (final o in options)
            DropdownMenuItem(
              value: o,
              child: Text(optionLabel(f, o), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: enabled ? (o) => _set(f, (o == null || o.isEmpty) ? null : o) : null,
      );
    }
    if (f.type == 'lista') {
      final items = (_value(f.key) is List) ? (_value(f.key) as List).map((e) => e.toString()).toList() : <String>[];
      if (f.options != null) {
        // Solo lo elegido; las opciones se abren en una ventana con buscador (antes se pintaban todas)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (items.isEmpty)
              Text('Nada elegido', style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText))
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final it in items)
                    InputChip(
                      label: Text(optionLabel(f, it), style: GoogleFonts.inter(fontSize: 12)),
                      onDeleted: enabled ? () => _set(f, items.where((x) => x != it).toList()) : null,
                    ),
                ],
              ),
            _toolButton(
              'Elegir de ${f.options!.length} opciones',
              Icons.checklist_rounded,
              enabled
                  ? () async {
                      final picked = await pickFieldOptions(
                        context,
                        title: f.label,
                        options: f.options!,
                        selected: items,
                        labelOf: (o) => optionLabel(f, o),
                      );
                      if (picked != null && mounted) _set(f, picked);
                    }
                  : null,
            ),
          ],
        );
      }
      final adder = _adders.putIfAbsent(f.key, () => TextEditingController());
      void add() {
        final t = adder.text.trim();
        if (t.isEmpty || items.contains(t)) return;
        _set(f, [...items, t]);
        adder.clear();
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final it in items)
                  InputChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(it, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12)),
                    ),
                    onDeleted: enabled ? () => _set(f, items.where((x) => x != it).toList()) : null,
                  ),
              ],
            ),
          const SizedBox(height: 6),
          TextField(
            controller: adder,
            enabled: enabled,
            style: _style,
            decoration: _input('Agregar y Enter').copyWith(
              suffixIcon: IconButton(icon: const Icon(Icons.add_rounded, size: 18), onPressed: enabled ? add : null),
            ),
            onSubmitted: (_) => add(),
          ),
        ],
      );
    }
    if (f.type == 'rango') {
      final v = _value(f.key) is Map ? Map<String, dynamic>.from(_value(f.key) as Map) : <String, dynamic>{};
      final lo = _text.putIfAbsent('${f.key}.min', () => TextEditingController(text: v['min']?.toString() ?? ''));
      final hi = _text.putIfAbsent('${f.key}.max', () => TextEditingController(text: v['max']?.toString() ?? ''));
      void changed(String _) {
        final a = double.tryParse(lo.text.trim().replaceAll(',', ''));
        final b = double.tryParse(hi.text.trim().replaceAll(',', ''));
        if (lo.text.trim().isEmpty && hi.text.trim().isEmpty) return _set(f, null);
        if (a == null || (hi.text.trim().isNotEmpty && (b == null || b < a))) {
          return widget.onError(f.key, 'Mínimo, y máximo mayor o igual (o vacío).');
        }
        _set(f, {'min': a, 'max': b});
      }

      return Row(
        children: [
          Expanded(
            child: TextField(
              controller: lo,
              enabled: enabled,
              style: _style,
              decoration: _input('Mínimo', error: error),
              onChanged: changed,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: hi,
              enabled: enabled,
              style: _style,
              decoration: _input('Máximo'),
              onChanged: changed,
            ),
          ),
        ],
      );
    }
    return Text(fieldSummary(_value(f.key)), style: _style);
  }

  Widget _row(FieldSpec f) {
    final changed = widget.edits.containsKey(f.key);
    final suggestion = widget.suggestions[f.key];
    final hasSuggestion = widget.suggestions.containsKey(f.key) && !sameValue(suggestion, _value(f.key));
    final muted = OhtliColors.subtleText;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.errors.containsKey(f.key)
              ? OhtliColors.warning
              : (changed ? OhtliColors.stormyTeal.withValues(alpha: 0.7) : OhtliColors.cardBorder),
          width: changed ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: f.label,
                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w800, color: OhtliColors.onyx),
                      ),
                      if (f.label != f.key)
                        TextSpan(
                          text: '  ${f.key}',
                          style: GoogleFonts.robotoMono(fontSize: 10.5, color: muted),
                        ),
                    ],
                  ),
                ),
              ),
              if (changed && f.editable)
                TextButton.icon(
                  onPressed: widget.enabled ? () => _reset(f) : null,
                  icon: const Icon(Icons.undo_rounded, size: 15),
                  label: Text('Deshacer', style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: TextButton.styleFrom(
                    foregroundColor: OhtliColors.stormyTeal,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 28),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (f.editable) _editor(f) else Text(fieldSummary(_value(f.key)), style: _style),
          if (changed)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Antes: ${fieldSummary(widget.place[f.key], max: 120)}',
                style: GoogleFonts.inter(fontSize: 11.5, color: muted),
              ),
            ),
          if (hasSuggestion)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Icon(Icons.smart_toy_outlined, size: 14, color: OhtliColors.accentText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Sugerencia de un agente: ${fieldSummary(suggestion, max: 120)}',
                      style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.onyx),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.enabled && f.editable ? () => _use(f, suggestion) : null,
                    child: Text('Usar', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          if (!f.editable && (f.whyNot ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(f.whyNot!, style: GoogleFonts.inter(fontSize: 11.5, color: muted)),
            ),
          if ((f.help ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(f.help!, style: GoogleFonts.inter(fontSize: 11.5, height: 1.35, color: muted)),
            ),
        ],
      ),
    );
  }

  Widget _group(String title, String subtitle, List<FieldSpec> fields, bool open, ValueChanged<bool> toggle) {
    final edited = fields.where((f) => widget.edits.containsKey(f.key)).length;
    final searching = _query.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => toggle(!open),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(
                  open || searching ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  size: 20,
                  color: OhtliColors.onyx,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$title · ${fields.length}', style: OhtliUi.eyebrow(OhtliColors.onyx)),
                      Text(subtitle, style: GoogleFonts.inter(fontSize: 11.5, color: OhtliColors.subtleText)),
                    ],
                  ),
                ),
                if (edited > 0)
                  Text(
                    edited == 1 ? '1 corregido' : '$edited corregidos',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: OhtliColors.stormyTeal,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (open || searching) ...fields.map(_row),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.fields.where((f) => !widget.skip.contains(f.key) && _matches(f)).toList();
    final public = visible.where((f) => f.isPublic).toList();
    final internal = visible.where((f) => !f.isPublic).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v),
          style: _style,
          decoration: _input(
            'Buscar un dato (horario, precio, receta…)',
          ).copyWith(prefixIcon: const Icon(Icons.search_rounded, size: 18)),
        ),
        const SizedBox(height: 6),
        if (public.isNotEmpty)
          _group(
            'LO QUE VE LA GENTE',
            'Aparece en la ficha del lugar.',
            public,
            _showPublic,
            (v) => setState(() => _showPublic = v),
          ),
        if (internal.isNotEmpty)
          _group(
            'DATOS INTERNOS',
            'Los usan los agentes para recomendar y armar viajes.',
            internal,
            _showInternal,
            (v) => setState(() => _showInternal = v),
          ),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Ningún dato coincide.',
              style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
            ),
          ),
      ],
    );
  }
}
