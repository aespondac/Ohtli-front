import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Cuenta las consultas de «Cómo llegar» a Google Maps (servicio de indicaciones) de toda la
/// app en el mes, para usar solo las gratis: Google da 10,000 al mes; al llegar al límite (con
/// margen), la hoja muestra solo la ruta gratis del motor de Ohtli hasta el mes siguiente.
///
/// Un documento por mes en `usage_google_directions/{AAAA-MM}` con `count`. Las reglas solo
/// dejan sumar de uno en uno y solo a quien inició sesión (sin sesión, no se consulta a Google).

/// Consultas gratis al mes del servicio de indicaciones de Google (Essentials).
const int kGoogleDirectionsMonthlyFree = 10000;

/// Hasta dónde se usan: margen por consultas simultáneas y por la diferencia de horario con
/// el corte de mes de Google (hora del Pacífico).
const int kGoogleDirectionsSafeLimit = 9500;

/// El mes de la cuenta ("2026-12"), en UTC.
String quotaMonthKey(DateTime now) {
  final u = now.toUtc();
  return '${u.year}-${u.month.toString().padLeft(2, '0')}';
}

/// ¿Quedan consultas gratis este mes?
bool googleQuotaLeft(int used, {int limit = kGoogleDirectionsSafeLimit}) => used < limit;

class GoogleDirectionsQuota {
  static DocumentReference<Map<String, dynamic>> _doc(DateTime now) =>
      FirebaseFirestore.instance.collection('usage_google_directions').doc(quotaMonthKey(now));

  /// Aparta una consulta si quedan gratis este mes. Devuelve false sin sesión, si ya se
  /// acabaron o si no se pudo contar (ante la duda, no se consulta a Google).
  static Future<bool> tryReserve({DateTime? now}) async {
    if (FirebaseAuth.instance.currentUser == null) return false;
    final at = now ?? DateTime.now();
    try {
      final ref = _doc(at);
      final snap = await ref.get();
      final used = (snap.data()?['count'] as num?)?.toInt() ?? 0;
      if (!googleQuotaLeft(used)) return false;
      await ref.set({'count': FieldValue.increment(1)}, SetOptions(merge: true));
      return true;
    } catch (e) {
      debugPrint('[Cómo llegar] no se pudo contar la consulta a Google: $e');
      return false;
    }
  }
}
