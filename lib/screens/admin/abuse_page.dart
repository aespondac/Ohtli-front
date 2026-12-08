import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/admin.dart';
import '../../services/poi_suggestion_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';

/// Cuentas y redes sancionadas por intentos repetidos de inyección de instrucciones en «Cuéntanos tu
/// viaje» (solo superusuario). Motor: core/abuse.py y api/admin_abuse.py (GET /v1/admin/abuse,
/// POST /v1/admin/abuse/restore, /unblock-network). La cuenta suspendida no vuelve sola: se revisa
/// aquí lo que escribió y se devuelve si fue un error. La red se libera sola a los días que diga la política.
class AbusePage extends StatefulWidget {
  /// Para probarla sin el motor.
  final Future<Map<String, dynamic>> Function()? loader;
  final Future<Map<String, dynamic>> Function(String path, Map<String, dynamic> body)? poster;

  const AbusePage({super.key, this.loader, this.poster});

  @override
  State<AbusePage> createState() => _AbusePageState();
}

/// «8 dic 2026, 14:05» en hora local.
String abuseWhenText(Object? iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  return '${d.day} ${months[d.month - 1]} ${d.year}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Qué patrón disparó el guardia, en palabras.
const kAbuseReasons = <String, String>{
  'ignorar_instrucciones': 'Pidió ignorar las instrucciones',
  'revelar_prompt': 'Pidió ver el prompt',
  'cambiar_rol': 'Quiso cambiar el papel del asistente',
  'marca_de_rol': 'Marcas de rol (system:, [INST])',
  'romper_cerco': 'Intentó cerrar el cerco del texto',
  'codigo': 'Código o script',
  'varias_senales': 'Varias señales juntas',
};

class _AbusePageState extends State<AbusePage> {
  Map<String, dynamic>? _data;
  Object? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final res = await (widget.loader ?? () => PoiSuggestionService.getAdmin('/v1/admin/abuse'))();
      if (mounted) setState(() => _data = res);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _post(String id, String path, Map<String, dynamic> body, String ok) async {
    setState(() => _busy.add(id));
    try {
      await (widget.poster ?? PoiSuggestionService.postAdmin)(path, body);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok), backgroundColor: OhtliColors.stormyTeal));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyError(e, fallback: 'No se pudo. Intenta de nuevo.')), backgroundColor: OhtliColors.warning));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _restore(String uid, String who) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Devolver la cuenta?'),
        content: Text('$who vuelve a poder entrar y armar planes. Se borran sus intentos y se libera su red.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Devolver')),
        ],
      ),
    );
    if (yes == true) await _post('u_$uid', '/v1/admin/abuse/restore', {'uid': uid}, 'Cuenta devuelta');
  }

  String _who(String? uid) {
    if (uid == null) return 'Sin sesión';
    final a = (_data?['accounts'] as Map?)?[uid];
    if (a is Map) {
      final name = '${a['name'] ?? ''}'.trim();
      final email = '${a['email'] ?? ''}'.trim();
      if (name.isNotEmpty && email.isNotEmpty) return '$name · $email';
      if (name.isNotEmpty || email.isNotEmpty) return name.isNotEmpty ? name : email;
    }
    return uid;
  }

  Widget _card(Widget child) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: OhtliColors.inputBg, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    if (widget.loader == null && !isSuperUser()) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Esta sección es solo para el administrador de Ohtli.', style: GoogleFonts.inter())),
      );
    }
    final data = _data;
    final Widget body;
    if (data == null && _error == null) {
      body = const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal));
    } else if (data == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(friendlyError(_error!, fallback: 'No se pudo cargar la lista.'), style: GoogleFonts.inter()),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _load, child: const Text('Reintentar')),
        ]),
      );
    } else {
      final blocks = [for (final b in (data['blocks'] as List? ?? const [])) Map<String, dynamic>.from(b as Map)];
      final events = [for (final e in (data['events'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
      final policy = Map<String, dynamic>.from(data['policy'] as Map? ?? const {});
      final side = ((MediaQuery.sizeOf(context).width - 900) / 2).clamp(16.0, 4000.0);
      body = ListView(
        padding: EdgeInsets.fromLTRB(side, 8, side, 32),
        children: [
          Text(
            'Cada texto que intenta darle instrucciones al asistente se rechaza y cuenta como un intento. '
            'Al intento ${policy['warn_at'] ?? 2} la persona recibe el último aviso; al ${policy['suspend_at'] ?? 3} '
            '(en ${policy['window_days'] ?? 30} días) se suspende la cuenta y su red queda bloqueada '
            '${policy['network_block_days'] ?? 7} días. La cuenta no vuelve sola: revísala aquí.',
            style: OhtliUi.body(size: 13),
          ),
          const SizedBox(height: 16),
          Text('Bloqueos vigentes', style: OhtliUi.title(size: 16)),
          const SizedBox(height: 8),
          if (blocks.isEmpty)
            const OhtliEmptyState(icon: Icons.verified_user_outlined, title: 'Nadie sancionado', message: 'No hay cuentas ni redes bloqueadas.'),
          for (final b in blocks)
            _card(Row(children: [
              Icon(b['kind'] == 'cuenta' ? Icons.person_off_outlined : Icons.wifi_off_rounded, color: OhtliColors.warning),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b['kind'] == 'cuenta' ? _who('${b['key']}') : 'Red ${b['key']}',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                  Text(
                    [
                      '${b['reason'] ?? ''}',
                      abuseWhenText(b['at']),
                      if (b['until'] != null) 'hasta ${abuseWhenText(b['until'])}',
                      if (b['kind'] == 'cuenta' && b['auth_disabled'] == false) 'no se pudo desactivar en Firebase Auth',
                    ].where((s) => s.isNotEmpty).join(' · '),
                    style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
                  ),
                ]),
              ),
              const SizedBox(width: 8),
              _busy.contains(b['id'])
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : b['kind'] == 'cuenta'
                      ? OutlinedButton(onPressed: () => _restore('${b['key']}', _who('${b['key']}')), child: const Text('Devolver'))
                      : OutlinedButton(
                          onPressed: () => _post('${b['id']}', '/v1/admin/abuse/unblock-network', {'network': b['key']}, 'Red liberada'),
                          child: const Text('Liberar')),
            ])),
          const SizedBox(height: 16),
          Text('Intentos recientes', style: OhtliUi.title(size: 16)),
          const SizedBox(height: 8),
          if (events.isEmpty)
            const OhtliEmptyState(icon: Icons.shield_outlined, title: 'Sin intentos', message: 'Nadie ha intentado manipular al asistente.'),
          for (final e in events)
            _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_who(e['uid'] as String?)} · intento ${e['strike'] ?? '?'}',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
              Text(
                [
                  abuseWhenText(e['at']),
                  '${e['endpoint'] ?? ''}',
                  for (final r in (e['reasons'] as List? ?? const [])) kAbuseReasons['$r'] ?? '$r',
                ].where((s) => s.isNotEmpty).join(' · '),
                style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
              ),
              const SizedBox(height: 6),
              SelectableText('${e['text'] ?? ''}', style: GoogleFonts.robotoMono(fontSize: 12.5, color: OhtliColors.onyx)),
            ])),
        ],
      );
    }
    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: OhtliColors.onyx,
        title: Text('Cuentas sancionadas', style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh_rounded), onPressed: _load)],
      ),
      body: body,
    );
  }
}
