import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Encabezados para las peticiones al catálogo de lugares (/v1/pois y /pois_catalog.json).
///
/// - X-Firebase-AppCheck: el gateway solo entrega el catálogo completo a quien trae un token válido
///   (reCAPTCHA v3 en web); un scraper sin navegador real no se lo lleva de una sola vez. Ver
///   functions/anti_scraping.js.
/// - Authorization: con sesión, el ID token; en mantenimiento el servidor deja pasar solo al
///   superusuario y necesita saber quién pide (functions/maintenance.js).
///
/// Si algo falla se manda la petición sin ese encabezado.
Future<Map<String, String>> appCheckHeaders() async {
  final headers = <String, String>{};
  try {
    final token = await FirebaseAppCheck.instance.getToken().timeout(const Duration(seconds: 6));
    if (token != null && token.isNotEmpty) headers['X-Firebase-AppCheck'] = token;
  } catch (e) {
    debugPrint('[app-check] sin token: $e');
  }
  try {
    final idToken = await FirebaseAuth.instance.currentUser?.getIdToken().timeout(const Duration(seconds: 6));
    if (idToken != null && idToken.isNotEmpty) headers['Authorization'] = 'Bearer $idToken';
  } catch (_) {}
  return headers;
}
