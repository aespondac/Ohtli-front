import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/poi_model.dart';
import 'app_check_headers.dart';

/// Ficha vigente de un lugar del catálogo: la del motor (`/v1/pois?ids=`), la misma fuente que la
/// lista de Lugares.
///
/// La colección `pois` del Firestore de la app es una réplica que solo se escribe al dar de alta
/// un lugar: no recibe el refresco diario (horario, precio y cierre de Google) ni los rellenos, y
/// no tiene los lugares de DENUE, SIC ni mercados. Medido el 4-dic-2026: 2,838 lugares frente a
/// 13,559 del motor, todos con algún campo distinto (792 sin el horario que el motor sí tiene).
/// Por eso aquí solo sirve de último recurso cuando el motor no responde, y lo que se lea de ella
/// no debe guardarse como si fuera la ficha vigente.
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
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String poiId) replicaReader = _readReplica;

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
      final m = Map<String, dynamic>.from(item);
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

  /// Ficha para mostrar un lugar: la del motor; solo si el motor no respondió, la réplica de la
  /// app (`fromEngine: false`, para no guardarla como vigente). poi null si ninguna lo tiene.
  static Future<({Poi? poi, bool fromEngine})> current(String poiId) async {
    if (poiId.isEmpty) return (poi: null, fromEngine: false);
    final found = await byIds([poiId]);
    if (found != null) return (poi: found[poiId], fromEngine: true);
    final d = await replicaReader(poiId);
    return (poi: d == null ? null : Poi.fromMap(d, poiId), fromEngine: false);
  }

  /// Documento crudo para quien solo necesita un campo (p. ej. la foto): el del motor y, si no
  /// respondió, el de la réplica. null si no se encontró en ninguna.
  static Future<Map<String, dynamic>?> currentRaw(String poiId) async {
    if (poiId.isEmpty) return null;
    final found = await rawByIds([poiId]);
    if (found != null) return found[poiId];
    return replicaReader(poiId);
  }

  /// Documento de la réplica de la app, solo para cuando el motor no respondió. null si no existe
  /// o no se pudo leer.
  static Future<Map<String, dynamic>?> replicaDoc(String poiId) => replicaReader(poiId);

  static Future<Map<String, dynamic>?> _readReplica(String poiId) async {
    try {
      return (await FirebaseFirestore.instance.collection('pois').doc(poiId).get()).data();
    } catch (e) {
      debugPrint('[EnginePoiLookup] tampoco se pudo leer la réplica de $poiId: $e');
      return null;
    }
  }
}
