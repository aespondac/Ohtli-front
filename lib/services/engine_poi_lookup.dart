import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/poi_model.dart';
import 'app_check_headers.dart';
import 'place_local_changes.dart';

/// Ficha vigente de un lugar del catálogo: la del motor (`/v1/pois?ids=`), la misma fuente que la
/// lista de Lugares.
///
/// No se usa la colección `pois` del Firestore de la app: era una réplica que solo se escribía al
/// dar de alta un lugar (medido el 4-dic-2026: 2,838 lugares frente a 13,559 del motor, todos con
/// algún campo distinto) y pasa a ser un índice mínimo (id, nombre, ubicación y estado) para las
/// reglas y las funciones. Si el motor no responde, quien llama usa lo que ya tiene (la parada del
/// itinerario) o avisa; nunca una ficha vieja.
class EnginePoiLookup {
  EnginePoiLookup._();

  static const String _apiUrl = String.fromEnvironment('yollotlApiUrl', defaultValue: 'https://api.ohtli.quest');

  /// Sin App Check el gateway recorta `ids` a 20 sin avisar (functions/anti_scraping.js): se
  /// piden de 20 en 20 para que ninguno se pierda.
  static const int idsPerRequest = 20;
  static const Duration _timeout = Duration(seconds: 25);

  @visibleForTesting
  static http.Client? client;
  @visibleForTesting
  static Future<Map<String, String>> Function() headers = appCheckHeaders;

  /// Fichas del motor tal como llegan (sin vectores), por id. Los ids que el motor no tiene no
  /// aparecen. null si el motor no respondió (sin red, error o mantenimiento).
  static Future<Map<String, Map<String, dynamic>>?> rawByIds(Iterable<String> ids) async {
    final wanted = <String>{for (final id in ids) if (id.trim().isNotEmpty) id.trim()}.toList();
    if (wanted.isEmpty) return {};
    final chunks = [
      for (var i = 0; i < wanted.length; i += idsPerRequest)
        wanted.sublist(i, i + idsPerRequest > wanted.length ? wanted.length : i + idsPerRequest),
    ];
    try {
      final h = await headers();
      final parts = await Future.wait(chunks.map((chunk) => _fetchChunk(chunk, h)));
      if (parts.any((p) => p == null)) return null;
      return {for (final p in parts) ...p!};
    } catch (e) {
      debugPrint('[EnginePoiLookup] el motor no respondió: $e');
      return null;
    }
  }

  static Future<Map<String, Map<String, dynamic>>?> _fetchChunk(List<String> chunk, Map<String, String> h) async {
    final uri = Uri.parse('$_apiUrl/v1/pois').replace(queryParameters: {'ids': chunk.join(',')});
    final c = client;
    final res = await (c != null ? c.get(uri, headers: h) : http.get(uri, headers: h)).timeout(_timeout);
    if (res.statusCode != 200) {
      debugPrint('[EnginePoiLookup] HTTP ${res.statusCode} al pedir ${chunk.length} lugares');
      return null;
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    final list = decoded is Map ? decoded['pois'] : null;
    if (list is! List) return null;
    final out = <String, Map<String, dynamic>>{};
    for (final item in list) {
      if (item is! Map) continue;
      // Lo recién aprobado desde este dispositivo va encima mientras el motor renueva su caché
      final m = PlaceLocalChanges.apply(Map<String, dynamic>.from(item));
      final id = (m['poi_id'] ?? '').toString();
      if (id.isNotEmpty) out[id] = m;
    }
    return out;
  }

  /// Fichas del motor por id; null si el motor no respondió.
  static Future<Map<String, Poi>?> byIds(Iterable<String> ids) async {
    final raw = await rawByIds(ids);
    if (raw == null) return null;
    return {for (final e in raw.entries) e.key: Poi.fromMap(e.value, e.key)};
  }

  /// Ficha vigente de un lugar; null si el motor no respondió o no lo tiene.
  static Future<Poi?> current(String poiId) async {
    if (poiId.isEmpty) return null;
    return (await byIds([poiId]))?[poiId];
  }

  /// Documento crudo del motor (p. ej. para comparar la foto); null si no respondió o no lo tiene.
  static Future<Map<String, dynamic>?> currentRaw(String poiId) async {
    if (poiId.isEmpty) return null;
    return (await rawByIds([poiId]))?[poiId];
  }
}
