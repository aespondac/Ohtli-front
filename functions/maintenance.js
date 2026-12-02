'use strict';
// Modo mantenimiento (app_config/maintenance), lado servidor. Misma lógica que inMaintenance()
// en firestore.rules: activo con `enabled` o dentro de la ventana startAt/endAt, medida con la
// hora del SERVIDOR (Date.now() aquí). Solo el superusuario pasa.
const SUPER_EMAIL = 'daniesponda120@gmail.com';
const CACHE_MS = 10 * 1000;
let cache = { at: 0, value: false };

function toMillis(v) {
  return v && typeof v.toMillis === 'function' ? v.toMillis() : null;
}

function isActive(data, now) {
  if (!data) return false;
  if (data.enabled === true) return true;
  const start = toMillis(data.startAt);
  const end = toMillis(data.endAt);
  return start !== null && now >= start && (end === null || now < end);
}

async function inMaintenance(admin, now = Date.now()) {
  if (now - cache.at < CACHE_MS) return cache.value;
  let value = false;
  try {
    const snap = await admin.firestore().collection('app_config').doc('maintenance').get();
    value = snap.exists && isActive(snap.data(), now);
  } catch (e) {
    console.error('maintenance: no se pudo leer', e);
    value = cache.value; // si falla la lectura se conserva el último estado conocido
  }
  cache = { at: now, value };
  return value;
}

function isSuperToken(decoded) {
  return !!decoded && decoded.email === SUPER_EMAIL && decoded.email_verified === true;
}

/** true si hay que rechazar la petición: mantenimiento activo y no es el superusuario. */
async function blocksRequest(admin, idToken) {
  if (!(await inMaintenance(admin))) return false;
  if (!idToken) return true;
  try {
    return !isSuperToken(await admin.auth().verifyIdToken(String(idToken)));
  } catch (_) {
    return true;
  }
}

function bearer(req) {
  const m = (req.get('Authorization') || '').match(/^Bearer (.+)$/);
  return m ? m[1] : null;
}

/** Cierra las sesiones de todas las cuentas menos la del superusuario (revoca sus tokens de actualización). */
async function revokeAllSessions(admin) {
  let revoked = 0;
  let token;
  do {
    const page = await admin.auth().listUsers(1000, token);
    for (const u of page.users) {
      if (u.email === SUPER_EMAIL) continue;
      try {
        await admin.auth().revokeRefreshTokens(u.uid);
        revoked++;
      } catch (e) {
        console.error('maintenance: revocar', u.uid, e);
      }
    }
    token = page.pageToken;
  } while (token);
  return revoked;
}

/** Instante en que empezó el mantenimiento vigente (ms), o null si no hay. */
function activationMs(data, now) {
  if (!isActive(data, now)) return null;
  const upd = toMillis(data.updatedAt);
  const start = toMillis(data.startAt);
  if (data.enabled === true) return upd !== null ? upd : now;
  return start;
}

module.exports = { revokeAllSessions, activationMs, isActive, inMaintenance, blocksRequest, bearer, isSuperToken, _reset: () => { cache = { at: 0, value: false }; } };
