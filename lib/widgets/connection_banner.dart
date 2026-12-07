import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;

import '../theme/colors.dart';

/// Barra de estado de la conexión, al pie de toda la app.
///
/// Va en el `builder` de MaterialApp, fuera del Navigator, para que también se vea
/// en las pantallas que se abren encima de la principal (el visor de un viaje, el
/// editor, la ficha de un lugar): ahí es donde más importa saber que no hay red.
class ConnectionBanner extends StatefulWidget {
  const ConnectionBanner({super.key});

  static const offlineText =
      'Sin conexión, algunos datos podrían no guardarse o estar desactualizados';
  static const backOnlineText = 'Recuperaste la conexión';

  @override
  State<ConnectionBanner> createState() => _ConnectionBannerState();
}

class _ConnectionBannerState extends State<ConnectionBanner> {
  bool _show = false;
  bool _online = true;
  StreamSubscription? _onlineSub;
  StreamSubscription? _offlineSub;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) return;
    _online = web.window.navigator.onLine;
    _show = !_online;
    _onlineSub = web.EventStreamProviders.onlineEvent
        .forTarget(web.window)
        .listen((_) => _onChanged(true));
    _offlineSub = web.EventStreamProviders.offlineEvent
        .forTarget(web.window)
        .listen((_) => _onChanged(false));
  }

  void _onChanged(bool online) {
    _hideTimer?.cancel();
    setState(() {
      _online = online;
      _show = true;
    });
    if (online) {
      _hideTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _show = false);
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _onlineSub?.cancel();
    _offlineSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Alto según el texto: en un teléfono el aviso de sin conexión ocupa dos renglones
    // y con un alto fijo se cortaba el segundo.
    return AnimatedSize(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: !_show
          ? const SizedBox(width: double.infinity)
          : Material(
              color: _online ? OhtliColors.stormyTeal : OhtliColors.onyx,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 28),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 5),
                child: Text(
                  _online ? ConnectionBanner.backOnlineText : ConnectionBanner.offlineText,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    color: _online ? Colors.white : OhtliColors.cloudDancer,
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
    );
  }
}
