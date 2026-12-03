import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';

/// Encabezado de App Check para las peticiones al catálogo de lugares (/v1/pois y
/// /pois_catalog.json). El gateway solo entrega el catálogo completo a quien trae un token válido
/// (reCAPTCHA v3 en web): así un scraper sin navegador real no se lo lleva de una sola vez.
/// Ver functions/anti_scraping.js. Si no hay token, se manda la petición sin él (consultas chicas).
Future<Map<String, String>> appCheckHeaders() async {
  try {
    final token = await FirebaseAppCheck.instance.getToken().timeout(const Duration(seconds: 6));
    if (token != null && token.isNotEmpty) return {'X-Firebase-AppCheck': token};
  } catch (e) {
    debugPrint('[app-check] sin token: $e');
  }
  return const {};
}
