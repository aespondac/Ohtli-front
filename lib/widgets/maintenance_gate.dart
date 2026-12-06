import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/admin.dart';
import '../services/app_url.dart';
import '../services/ohtli_sso.dart';
import '../theme/colors.dart';

/// `app_config/maintenance`: `enabled` (manual, ya), `startAt`/`endAt` (programado) y `message`.
class MaintenanceConfig {
  const MaintenanceConfig({this.enabled = false, this.startAt, this.endAt, this.message});
  final bool enabled;
  final DateTime? startAt;
  final DateTime? endAt;
  final String? message;

  factory MaintenanceConfig.fromMap(Map<String, dynamic>? d) {
    DateTime? ts(Object? v) => v is Timestamp ? v.toDate() : null;
    final m = (d?['message'] as String?)?.trim();
    return MaintenanceConfig(
      enabled: d?['enabled'] == true,
      startAt: ts(d?['startAt']),
      endAt: ts(d?['endAt']),
      message: (m ?? '').isEmpty ? null : m,
    );
  }

  bool get scheduled => startAt != null;
  bool scheduledActive(DateTime now) => startAt != null && !now.isBefore(startAt!) && (endAt == null || now.isBefore(endAt!));
  bool activeAt(DateTime now) => enabled || scheduledActive(now);

  /// Próximo instante en que cambia el estado programado (para volver a evaluar).
  DateTime? nextChange(DateTime now) {
    if (startAt != null && now.isBefore(startAt!)) return startAt;
    if (startAt != null && endAt != null && now.isBefore(endAt!)) return endAt;
    return null;
  }
}

/// Modo mantenimiento: con `app_config/maintenance.enabled == true` solo el superusuario
/// puede usar la app; el resto ve esta pantalla. También se programa con `startAt`/`endAt`.
/// Se maneja desde Mi cuenta → Administración → Mantenimiento (lib/screens/admin/maintenance_page.dart).
///
/// Es un bloqueo de la interfaz: si falla la lectura del documento la app queda abierta
/// (mejor eso que dejar a todos fuera por un error de red).
///
/// El mantenimiento es de la app de ohtli.quest: los subdominios (labs.ohtli.quest, api.ohtli.quest)
/// no se ven afectados, ni el inicio de sesión que ohtli.quest/sso les entrega. Las funciones
/// (functions/maintenance.js) y las reglas de Labs siguen el mismo criterio.
class MaintenanceGate extends StatefulWidget {
  const MaintenanceGate({super.key, required this.child});
  final Widget child;

  /// `ohtli.quest/sso?return=<subdominio>`: el inicio de sesión es para Labs o la API, no para la app.
  /// Se decide con la URL de entrada (la puerta envuelve a la pantalla que la lee, así que no puede
  /// esperar a que esa pantalla se construya).
  static bool isSsoLaunch(Uri launch, {required bool mainHost}) =>
      mainHost && launch.path.startsWith('/sso') && OhtliSso.parseReturnTarget(launch.queryParameters['return']) != null;

  /// Si el mantenimiento se aplica aquí: no en los subdominios ni en el SSO hacia ellos.
  static bool appliesHere() =>
      !(OhtliSso.isSubdomain || isSsoLaunch(AppUrl.launchUri, mainHost: OhtliSso.isMainHost));

  @override
  State<MaintenanceGate> createState() => _MaintenanceGateState();
}

/// Hora del servidor: el encabezado Date de una respuesta de Hosting (mismo origen). El reloj del
/// dispositivo no decide cuándo empieza o termina una ventana; las reglas y las funciones usan
/// además su propia hora, así que esto solo cuida lo que se ve.
Future<Duration?> fetchServerSkew() async {
  try {
    final before = DateTime.now();
    final res = await http.head(Uri.base.resolve('/version.json?t=${before.millisecondsSinceEpoch}')).timeout(const Duration(seconds: 5));
    final after = DateTime.now();
    final m = RegExp(r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2})').firstMatch(res.headers['date'] ?? '');
    if (m == null) return null;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final month = months.indexOf(m.group(2)!) + 1;
    if (month == 0) return null;
    final server = DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!));
    final mid = before.add(after.difference(before) ~/ 2);
    return server.difference(mid.toUtc());
  } catch (_) {
    return null;
  }
}

class _MaintenanceGateState extends State<MaintenanceGate> {
  static const _loadTimeout = Duration(seconds: 4);

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  StreamSubscription<User?>? _authSub;
  Timer? _timer;
  bool _loaded = false;
  MaintenanceConfig _cfg = const MaintenanceConfig();
  Timer? _boundary;
  Timer? _resync;
  Duration _skew = Duration.zero;
  bool _signingOut = false;
  DateTime get _now => DateTime.now().add(_skew);
  User? _user = FirebaseAuth.instance.currentUser;
  // El superusuario entra por el inicio de sesión normal: mientras no haya sesión se deja
  // pasar a la app (solo muestra el acceso), y con sesión ya decide el correo.
  bool _adminLogin = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_loadTimeout, () {
      if (mounted && !_loaded) setState(() => _loaded = true);
    });
    _sub = FirebaseFirestore.instance.collection('app_config').doc('maintenance').snapshots().listen((snap) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _cfg = MaintenanceConfig.fromMap(snap.data());
      });
      _scheduleBoundary();
    }, onError: (Object _) {
      if (mounted) setState(() => _loaded = true);
    });
    _syncClock();
    _resync = Timer.periodic(const Duration(minutes: 5), (_) => _syncClock());
    _authSub = FirebaseAuth.instance.userChanges().listen((u) {
      if (mounted) setState(() => _user = u);
    });
  }

  Future<void> _syncClock() async {
    final skew = await fetchServerSkew();
    if (skew == null || !mounted) return;
    setState(() => _skew = skew);
    _scheduleBoundary();
  }

  void _scheduleBoundary() {
    _boundary?.cancel();
    final next = _cfg.nextChange(_now);
    if (next != null) {
      _boundary = Timer(next.difference(_now) + const Duration(milliseconds: 500), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _resync?.cancel();
    _sub?.cancel();
    _authSub?.cancel();
    _timer?.cancel();
    _boundary?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!MaintenanceGate.appliesHere()) return widget.child;
    if (!_loaded) return ColoredBox(color: OhtliColors.cloudDancer);
    if (!_cfg.activeAt(_now) || isSuperUser(_user)) return widget.child;
    // Con mantenimiento activo no queda ninguna sesión de otra persona: se cierra sola.
    if (_user != null && !_signingOut) {
      _signingOut = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await FirebaseAuth.instance.signOut();
        } catch (_) {}
        _signingOut = false;
      });
    }
    if (_user == null && _adminLogin) {
      return Stack(children: [
        Positioned.fill(child: widget.child),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Material(
            color: OhtliColors.xoconostle,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(children: [
                  const Expanded(
                    child: Text('Mantenimiento: solo el administrador puede iniciar sesión.',
                        style: TextStyle(color: Colors.white, fontSize: 12.5)),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _adminLogin = false),
                    child: const Text('Volver', style: TextStyle(color: Colors.white)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]);
    }
    return _MaintenanceScreen(
      message: _cfg.message,
      signedIn: _user != null,
      onAdmin: () => setState(() => _adminLogin = true),
    );
  }
}

class _MaintenanceScreen extends StatelessWidget {
  const _MaintenanceScreen({required this.message, required this.signedIn, required this.onAdmin});
  final String? message;
  final bool signedIn;
  final VoidCallback onAdmin;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OhtliColors.cloudDancer,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.construction_rounded, size: 56, color: OhtliColors.accentText),
              const SizedBox(height: 20),
              Text('Ohtli está en mantenimiento',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
              const SizedBox(height: 12),
              Text(
                message ?? 'Estamos haciendo ajustes para mejorar tu experiencia. Vuelve en un rato: tus viajes siguen guardados.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.45, color: OhtliColors.subtleText),
              ),
              const SizedBox(height: 28),
              if (!signedIn)
                TextButton(onPressed: onAdmin, child: const Text('Acceso de administrador')),
            ]),
          ),
        ),
      ),
    );
  }
}
