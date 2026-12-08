import '../models/trip_model.dart';

/// ¿La sorpresa sigue cerrada para [uid]?
///
/// Es la misma regla que aplica firestore.rules a `details/content` (función
/// `surpriseOpenFor`): si se abre al publicarse, queda cerrada hasta que el autor
/// la publique; si tiene fecha para ese destinatario, hasta ese momento exacto;
/// sin fecha, ya está abierta. El autor y quien no es destinatario nunca la ven
/// cerrada. La tarjeta (portada difuminada y «De …») sí se ve desde el borrador.
bool isSurpriseLockedFor(Trip trip, String? uid, {DateTime? now}) {
  if (uid == null || trip.userId == uid) return false;
  if (!trip.isSurprise || !trip.surpriseTargetIds.contains(uid)) return false;
  if (trip.unlockOnPublish) return trip.status != 'published';
  final unlock = trip.surpriseUnlockDates[uid];
  if (unlock == null) return false;
  return (now ?? DateTime.now()).isBefore(unlock);
}

/// ¿[uid] recibe [trip] como sorpresa (y no es el autor)? Entonces solo lo ve en
/// modo lectura, nunca en el editor, aunque siga en borrador.
bool isSurpriseRecipient(Trip trip, String? uid) =>
    uid != null && trip.userId != uid && trip.isSurprise && trip.surpriseTargetIds.contains(uid);
