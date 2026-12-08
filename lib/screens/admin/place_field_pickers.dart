import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/colors.dart';
import '../../utils/opening_hours.dart';
import '../../widgets/ohtli_ui.dart';

/// Elegir varias opciones de una lista larga (usos del recinto, géneros…) en una ventana con buscador,
/// en lugar de pintar todas las opciones dentro de la ficha. Devuelve la selección o null si se canceló.
Future<List<String>?> pickFieldOptions(
  BuildContext context, {
  required String title,
  required List<String> options,
  required List<String> selected,
  required String Function(String) labelOf,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => _OptionsDialog(title: title, options: options, selected: selected, labelOf: labelOf),
  );
}

class _OptionsDialog extends StatefulWidget {
  final String title;
  final List<String> options;
  final List<String> selected;
  final String Function(String) labelOf;
  const _OptionsDialog({required this.title, required this.options, required this.selected, required this.labelOf});

  @override
  State<_OptionsDialog> createState() => _OptionsDialogState();
}

class _OptionsDialogState extends State<_OptionsDialog> {
  late final List<String> _picked = [...widget.selected];
  String _query = '';

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áà]'), 'a')
      .replaceAll(RegExp('[éè]'), 'e')
      .replaceAll(RegExp('[íì]'), 'i')
      .replaceAll(RegExp('[óò]'), 'o')
      .replaceAll(RegExp('[úùü]'), 'u');

  @override
  Widget build(BuildContext context) {
    final q = _norm(_query.trim());
    // Lo que ya estaba elegido y no viene en las opciones se conserva y se puede quitar
    final all = [...widget.options, for (final s in widget.selected) if (!widget.options.contains(s)) s];
    final shown = [for (final o in all) if (q.isEmpty || _norm('${widget.labelOf(o)} $o').contains(q)) o];
    return AlertDialog(
      backgroundColor: OhtliColors.cardBg,
      title: Text(widget.title, style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _query = v),
              style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Buscar',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                filled: true,
                fillColor: OhtliColors.innerCardBg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _picked.isEmpty ? 'Nada elegido' : (_picked.length == 1 ? '1 elegido' : '${_picked.length} elegidos'),
                style: GoogleFonts.inter(fontSize: 12, color: OhtliColors.subtleText),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: Text('Ninguna opción coincide.', style: GoogleFonts.inter(fontSize: 13, color: OhtliColors.subtleText)))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final o = shown[i];
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          activeColor: OhtliColors.stormyTeal,
                          value: _picked.contains(o),
                          title: Text(widget.labelOf(o), style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                          onChanged: (on) => setState(() => on == true ? _picked.add(o) : _picked.remove(o)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        OhtliPrimaryButton(compact: true, label: 'Listo', onPressed: () => Navigator.of(context).pop(_picked)),
      ],
    );
  }
}

const _kDayCodes = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
const _kDayLetters = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];

/// Un tramo del horario: qué días y de qué hora a qué hora (o cerrado esos días).
class HoursSlot {
  Set<int> days;
  TimeOfDay open;
  TimeOfDay close;
  bool closed;
  HoursSlot(this.days, this.open, this.close, {this.closed = false});
}

String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Días en formato OSM: consecutivos como rango («Mo-Fr»), sueltos con coma («Mo,We»).
String osmDays(Set<int> days) {
  final d = days.toList()..sort();
  final parts = <String>[];
  var i = 0;
  while (i < d.length) {
    var j = i;
    while (j + 1 < d.length && d[j + 1] == d[j] + 1) {
      j++;
    }
    parts.add(j > i ? '${_kDayCodes[d[i]]}-${_kDayCodes[d[j]]}' : _kDayCodes[d[i]]);
    i = j + 1;
  }
  return parts.join(',');
}

/// Horario en formato OSM a partir de los tramos («Mo-Fr 09:00-18:00; Sa 10:00-14:00; Su off»).
String osmHours(List<HoursSlot> slots, {bool always = false}) {
  if (always) return '24/7';
  return [
    for (final s in slots)
      if (s.days.isNotEmpty) '${osmDays(s.days)} ${s.closed ? 'off' : '${_hhmm(s.open)}-${_hhmm(s.close)}'}',
  ].join('; ');
}

/// Armar un horario eligiendo días y horas, sin escribir el formato de OSM. Devuelve el texto OSM
/// o null si se canceló.
Future<String?> buildOpeningHours(BuildContext context, {String current = ''}) {
  return showDialog<String>(context: context, builder: (_) => _HoursDialog(current: current));
}

class _HoursDialog extends StatefulWidget {
  final String current;
  const _HoursDialog({required this.current});

  @override
  State<_HoursDialog> createState() => _HoursDialogState();
}

class _HoursDialogState extends State<_HoursDialog> {
  final List<HoursSlot> _slots = [HoursSlot({0, 1, 2, 3, 4}, const TimeOfDay(hour: 9, minute: 0), const TimeOfDay(hour: 18, minute: 0))];
  bool _always = false;

  Future<void> _pick(HoursSlot s, bool open) async {
    final t = await showTimePicker(
      context: context,
      initialTime: open ? s.open : s.close,
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t != null) setState(() => open ? s.open = t : s.close = t);
  }

  Widget _slot(HoursSlot s, int i) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: OhtliColors.innerCardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: OhtliColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (var d = 0; d < 7; d++)
                      FilterChip(
                        key: ValueKey('dia_${i}_$d'),
                        label: Text(_kDayLetters[d], style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700)),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        selected: s.days.contains(d),
                        onSelected: (on) => setState(() => on ? s.days.add(d) : s.days.remove(d)),
                      ),
                  ],
                ),
              ),
              if (_slots.length > 1)
                IconButton(
                  tooltip: 'Quitar tramo',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _slots.removeAt(i)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!s.closed) ...[
                OutlinedButton(onPressed: () => _pick(s, true), child: Text('Abre ${_hhmm(s.open)}')),
                OutlinedButton(onPressed: () => _pick(s, false), child: Text('Cierra ${_hhmm(s.close)}')),
              ],
              FilterChip(
                label: Text('Cerrado esos días', style: GoogleFonts.inter(fontSize: 12)),
                selected: s.closed,
                onSelected: (on) => setState(() => s.closed = on),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final osm = osmHours(_slots, always: _always);
    final muted = GoogleFonts.inter(fontSize: 12, color: OhtliColors.subtleText);
    return AlertDialog(
      backgroundColor: OhtliColors.cardBg,
      title: Text('Horario', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.current.trim().isNotEmpty)
                Text('Ahora dice: ${formatOpeningHours(widget.current).isEmpty ? widget.current : formatOpeningHours(widget.current)}', style: muted),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: OhtliColors.stormyTeal,
                title: Text('Abierto las 24 horas', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                value: _always,
                onChanged: (v) => setState(() => _always = v),
              ),
              if (!_always) ...[
                for (var i = 0; i < _slots.length; i++) _slot(_slots[i], i),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _slots.add(HoursSlot({5}, const TimeOfDay(hour: 10, minute: 0), const TimeOfDay(hour: 14, minute: 0)))),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Agregar otro tramo'),
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(osm.isEmpty ? 'Marca al menos un día.' : 'Quedará: ${formatOpeningHours(osm)}', style: muted),
              if (osm.isNotEmpty) Text(osm, style: GoogleFonts.robotoMono(fontSize: 11, color: OhtliColors.subtleText)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        OhtliPrimaryButton(compact: true, label: 'Usar este horario', onPressed: osm.isEmpty ? null : () => Navigator.of(context).pop(osm)),
      ],
    );
  }
}
