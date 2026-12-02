'use strict';

// Aviso «tus rutas con IA están listas» (o «no pudimos terminarlas») aunque Ohtli esté cerrado.
// El motor refleja el estado de cada trabajo en itinerary_jobs/{jobId} de este proyecto; cuando
// pasa a listo o fallido se crea el mismo aviso que crea la app abierta (OhtliLiveAlerts), con el
// mismo id (users/{uid}/notifications/itinerary_{jobId}). Como se crea con create(), sale un solo
// aviso (y un solo push) lo cree la app o el servidor.
// Es un port de itineraryJobReady/itineraryJobFailed (lib/widgets/ohtli_live_alerts.dart) y de
// itineraryJobLabel/itineraryJobMessage (lib/services/notification_text.dart); los dos lados
// prueban test/fixtures/itinerary_job_cases.dart.

function str(v) {
  return typeof v === 'string' ? v.trim() : '';
}

function isMap(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function jobReady(data) {
  if (!isMap(data)) return false;
  const status = String(data.status ?? '');
  const options = isMap(data.result) && Array.isArray(data.result.options) ? data.result.options : [];
  const chosen = data.created_trip_id != null || status === 'chosen' || status === 'dismissed';
  return !chosen && options.length > 0;
}

function jobFailed(data) {
  if (!isMap(data)) return false;
  const status = String(data.status ?? '');
  return status === 'failed' || status === 'error';
}

/** Los del plan en grupo los avisa el motor (a votar), no este aviso. */
function isGroupJob(data) {
  return isMap(data) && (data.group_trip_id != null || (isMap(data.request) && data.request.group_trip_id != null));
}

function jobLabel(job) {
  const req = isMap(job.request) ? job.request : {};
  const origin = str(job.origin_name ?? req.origin_name);
  if (origin && origin.toLowerCase() !== 'ciudad de méxico') return `desde ${origin}`;
  let mood = str(req.mood_text).replace(/\s+/g, ' ');
  if (!mood) return null;
  // Igual que Dart: substring(0, 39) cuenta unidades UTF-16, como String.slice.
  if (mood.length > 40) mood = `${mood.slice(0, 39).trimEnd()}…`;
  return `para «${mood}»`;
}

function jobMessage(job, failed) {
  const label = jobLabel(job);
  if (failed) {
    return label == null ? 'No pudimos terminar tus rutas con IA. Intenta de nuevo.' : `No pudimos terminar tus rutas ${label}. Intenta de nuevo.`;
  }
  const opts = isMap(job.result) && Array.isArray(job.result.options) ? job.result.options.length : 3;
  return `¡Listo! Tienes ${opts} rutas con IA${label == null ? '' : ` ${label}`} para elegir.`;
}

/**
 * El aviso que toca cuando el trabajo cambió de [before] a [after] (null si no toca): solo al
 * pasar a listo o fallido, y solo para trabajos de una persona (no de un plan en grupo).
 */
function alertForJobChange(jobId, before, after) {
  if (!isMap(after) || isGroupJob(after)) return null;
  const uid = str(after.user_id || after.userId);
  if (!uid) return null;
  const doneAfter = jobReady(after) || jobFailed(after);
  const doneBefore = jobReady(before) || jobFailed(before);
  if (!doneAfter || doneBefore) return null;
  const failed = jobFailed(after);
  return {
    uid,
    notifId: `itinerary_${jobId}`,
    data: {
      type: failed ? 'itinerary_failed' : 'itinerary_ready',
      job_id: jobId,
      message: jobMessage(after, failed),
      read: false,
    },
  };
}

/** Crea el aviso si la app no lo creó antes. Devuelve qué pasó, para el registro. */
async function createJobAlert(db, alert, timestamp) {
  const ref = db.collection('users').doc(alert.uid).collection('notifications').doc(alert.notifId);
  try {
    await ref.create({ ...alert.data, timestamp });
    return 'creado';
  } catch (e) {
    // 6 = ALREADY_EXISTS: la app abierta ya lo creó (y ya sonó).
    if (e && (e.code === 6 || e.code === 'already-exists')) return 'ya existía';
    throw e;
  }
}

module.exports = { jobReady, jobFailed, isGroupJob, jobLabel, jobMessage, alertForJobChange, createJobAlert };
