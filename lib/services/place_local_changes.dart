import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Cambios a un lugar que se acaban de aplicar desde este dispositivo (p. ej. aprobar una foto donada).
///
/// El motor los guarda al momento, pero el catálogo llega a la app por copias que tardan en renovarse:
/// la que la app ya tiene en memoria y en el navegador, la copia estática (cada 30 min) y la caché del
/// motor (5 min). Sin esto, quien aprobaba una foto seguía viendo la anterior (8-dic-2026). Mientras
/// las copias se ponen al día, estos cambios se aplican encima de lo que llegue, también tras recargar,
/// y caducan solos a la hora. Solo se guardan valores que el motor ya confirmó.
class PlaceLocalChanges {
  PlaceLocalChanges._();

  static const String storageKey = 'ohtli_place_local_changes_v1';
  static const Duration ttl = Duration(hours: 1);

  /// Último lugar con un cambio nuevo (para que el catálogo en memoria se rehaga).
  static final ValueNotifier<String?> changed = ValueNotifier(null);

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static Map<String, Map<String, dynamic>>? _memory;

  static Map<String, Map<String, dynamic>> _entries() {
    final cached = _memory;
    if (cached != null) return cached;
    final out = <String, Map<String, dynamic>>{};
    try {
      final raw = kIsWeb ? web.window.localStorage.getItem(storageKey) : null;
      final decoded = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is Map) {
        for (final e in decoded.entries) {
          if (e.value is Map) out[e.key.toString()] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    } catch (_) {}
    return _memory = out;
  }

  static bool _expired(Map<String, dynamic> entry) {
    final at = entry['at'];
    if (at is! num) return true;
    return now().millisecondsSinceEpoch - at.toInt() > ttl.inMilliseconds;
  }

  static void _save(Map<String, Map<String, dynamic>> entries) {
    entries.removeWhere((_, e) => _expired(e));
    _memory = entries;
    if (!kIsWeb) return;
    try {
      if (entries.isEmpty) {
        web.window.localStorage.removeItem(storageKey);
      } else {
        web.window.localStorage.setItem(storageKey, jsonEncode(entries));
      }
    } catch (_) {}
  }

  /// Anota que [poiId] ya tiene [fields] (claves de la ficha del motor, p. ej. `photo_url`).
  static void record(String poiId, Map<String, dynamic> fields) {
    if (poiId.isEmpty || fields.isEmpty) return;
    final entries = _entries();
    final previous = entries[poiId];
    final merged = <String, dynamic>{
      if (previous != null && !_expired(previous) && previous['fields'] is Map) ...Map<String, dynamic>.from(previous['fields'] as Map),
      ...fields,
    };
    entries[poiId] = {'at': now().millisecondsSinceEpoch, 'fields': merged};
    _save(entries);
    changed.value = null; // avisa aunque sea el mismo lugar dos veces seguidas
    changed.value = poiId;
  }

  /// [raw] (una ficha del motor) con los cambios vigentes de su lugar encima; igual si no hay ninguno.
  static Map<String, dynamic> apply(Map<String, dynamic> raw) {
    final entries = _entries();
    if (entries.isEmpty) return raw;
    final id = (raw['poi_id'] ?? raw['id'] ?? '').toString();
    final entry = entries[id];
    if (entry == null) return raw;
    if (_expired(entry)) {
      _save(entries);
      return raw;
    }
    final fields = entry['fields'];
    if (fields is! Map) return raw;
    return {...raw, ...Map<String, dynamic>.from(fields)};
  }

  /// Como al recargar la página: se olvida lo de memoria y se vuelve a leer del navegador.
  @visibleForTesting
  static void forgetMemoryForTest() => _memory = null;

  @visibleForTesting
  static void resetForTest() {
    _memory = null;
    now = DateTime.now;
    if (kIsWeb) web.window.localStorage.removeItem(storageKey);
  }
}
