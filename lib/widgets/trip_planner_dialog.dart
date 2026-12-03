import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;
import '../models/poi_model.dart';
import '../services/app_url.dart';
import '../screens/trips/trip_screens.dart' deferred as trips;

/// Wrapper de compatibilidad hacia atrás que redirige a la pantalla completa del planificador
/// (`TripPlannerPage`).
/// Garantiza que el onboarding y planeador de viaje nunca se abran como un modal.
class TripPlannerDialog {
  static Future<void> show(
    BuildContext context, {
    Poi? initialOriginPoi,
    // Empieza en el plan hecho a mano (forma de ruta, con quién y fecha).
    bool startManual = false,
    // Empieza directo en el plan con IA.
    bool startAi = false,
    List<Map<String, dynamic>>? initialGeneratedOptions,
    String? initialActiveJobId,
    String? optionsJobId,
    String? originName,
  }) async {
    // El planificador vive con las demás pantallas de viajes, en la parte diferida
    await trips.loadLibrary();
    if (!context.mounted) return;
    trips.TripPlannerPage.open(
      context,
      initialOriginPoi: initialOriginPoi,
      startManual: startManual,
      startAi: startAi,
      initialGeneratedOptions: initialGeneratedOptions,
      initialActiveJobId: initialActiveJobId,
      optionsJobId: optionsJobId,
      originName: originName,
    );
  }

  /// «Cuéntanos tu viaje» desde Explorar: la caja que se escribe sola se transforma en la del
  /// planificador (Hero) mientras el resto se funde, y la URL pasa a /planear sin recargar.
  /// Al cerrar vuelve a la ruta de antes. También abre el planificador al entrar por /planear.
  static bool _open = false;

  static Future<void> showFromPrompt(BuildContext context) async {
    if (_open) return;
    _open = true;
    try {
      await trips.loadLibrary();
      if (!context.mounted) return;
      final nav = Navigator.of(context, rootNavigator: true);
      final before = '${web.window.location.pathname}${web.window.location.search}';
      final pushedEntry = AppUrl.normalize(web.window.location.pathname) != AppUrl.plannerPath;
      AppUrl.instance.pendingPlanner = false;
      AppUrl.instance.overlayPath = AppUrl.plannerPath;
      AppUrl.instance.show(AppUrl.plannerPath);
      await nav.push(trips.TripPlannerPage.promptRoute());
      AppUrl.instance.overlayPath = null;
      // Si se cerró con su flecha (no con Atrás del navegador), la URL sigue en /planear
      if (AppUrl.enabled && AppUrl.normalize(web.window.location.pathname) == AppUrl.plannerPath) {
        if (pushedEntry && !nav.canPop()) {
          web.window.history.back();
        } else {
          AppUrl.instance.show(pushedEntry ? before : AppUrl.homeTabPaths[0]!, replace: true);
        }
      }
    } finally {
      _open = false;
    }
  }
}

