import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/colors.dart';
import '../../widgets/maintenance_gate.dart';

/// Panel de administración: manda la app a mantenimiento, la reabre o programa la ventana.
class MaintenancePage extends StatefulWidget {
  const MaintenancePage({super.key});

  @override
  State<MaintenancePage> createState() => _MaintenancePageState();
}

class _MaintenancePageState extends State<MaintenancePage> {
  final _doc = FirebaseFirestore.instance.collection('app_config').doc('maintenance');
  final _message = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _enabled = false;
  DateTime? _start;
  DateTime? _end;
  Duration _skew = Duration.zero; // hora del servidor (ver fetchServerSkew)

  @override
  void initState() {
    super.initState();
    fetchServerSkew().then((s) {
      if (s != null && mounted) setState(() => _skew = s);
    });
    _doc.get().then((snap) {
      final c = MaintenanceConfig.fromMap(snap.data());
      if (!mounted) return;
      setState(() {
        _enabled = c.enabled;
        _start = c.startAt;
        _end = c.endAt;
        _message.text = c.message ?? '';
        _loading = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<DateTime?> _pick(DateTime? current) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current ?? now.add(const Duration(hours: 1))),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  String _fmt(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _save() async {
    if (_start != null && _end != null && !_end!.isAfter(_start!)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('El fin debe ser después del inicio.')));
      return;
    }
    setState(() => _saving = true);
    try {
      await _doc.set({
        'enabled': _enabled,
        'message': _message.text.trim(),
        'startAt': _start == null ? FieldValue.delete() : Timestamp.fromDate(_start!),
        'endAt': (_start == null || _end == null) ? FieldValue.delete() : Timestamp.fromDate(_end!),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mantenimiento guardado.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = OhtliColors.cardBg;
    final now = DateTime.now().add(_skew);
    final preview = MaintenanceConfig(enabled: _enabled, startAt: _start, endAt: _end);
    final active = preview.activeAt(now);
    final status = _enabled
        ? 'En mantenimiento ahora (manual).'
        : preview.scheduledActive(now)
            ? 'En mantenimiento por la ventana programada.'
            : (_start != null && now.isBefore(_start!))
                ? 'La app está abierta; entrará en mantenimiento el ${_fmt(_start!)}.'
                : 'La app está abierta para todos.';

    Widget dateRow(String label, DateTime? value, ValueChanged<DateTime?> onChanged) => ListTile(
          title: Text(label, style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
          subtitle: Text(value == null ? 'Sin definir' : _fmt(value), style: GoogleFonts.inter(color: OhtliColors.subtleText)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Elegir fecha y hora',
              icon: const Icon(Icons.edit_calendar_outlined),
              onPressed: () async {
                final d = await _pick(value);
                if (d != null) onChanged(d);
              },
            ),
            if (value != null)
              IconButton(tooltip: 'Quitar', icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => onChanged(null)),
          ]),
        );

    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: OhtliColors.cloudDancer,
        elevation: 0,
        title: Text('Mantenimiento', style: GoogleFonts.inter(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              onPressed: _saving || _loading ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_outlined, size: 18),
              label: const Text('Guardar'),
              style: ElevatedButton.styleFrom(backgroundColor: OhtliColors.stormyTeal, foregroundColor: Colors.white, elevation: 0),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal))
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: (active ? OhtliColors.warning : OhtliColors.stormyTeal).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(children: [
                      Icon(active ? Icons.construction_rounded : Icons.check_circle_outline, color: active ? OhtliColors.warningText : OhtliColors.accentText),
                      const SizedBox(width: 10),
                      Expanded(child: Text(status, style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: OhtliColors.onyx))),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16)),
                    child: SwitchListTile(
                      value: _enabled,
                      onChanged: (v) => setState(() => _enabled = v),
                      activeThumbColor: OhtliColors.stormyTeal,
                      title: Text('Mantenimiento ahora', style: GoogleFonts.inter(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                      subtitle: Text('Solo tú puedes usar la app hasta que lo apagues.',
                          style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16)),
                    child: Column(children: [
                      dateRow('Programar inicio', _start, (d) => setState(() => _start = d)),
                      dateRow('Programar fin (opcional)', _end, (d) => setState(() => _end = d)),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: Text(
                          'Con inicio, la app entra y sale de mantenimiento sola a esas horas (hora de este dispositivo). Sin fin, dura hasta que quites el inicio.',
                          style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _message,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: 'Mensaje para los usuarios (opcional)',
                      filled: true,
                      fillColor: card,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                    ),
                  ),
                ]),
              ),
            ),
    );
  }
}
