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

// El mantenimiento es de la app de ohtli.quest. Labs (labs.ohtli.quest), la API (api.ohtli.quest) y
// los clientes de servidor no se ven afectados: solo se frena lo que viene de la app.
const APP_HOSTS = new Set(['ohtli.quest', 'www.ohtli.quest', 'othli-497404.web.app', 'othli-497404.firebaseapp.com']);

function isAppHost(host) {
  const h = String(host || '').toLowerCase();
  // Canales de vista previa de Hosting (othli-497404--pr-123-abc.web.app) también son la app.
  return APP_HOSTS.has(h) || /^othli-497404--[a-z0-9-]+\.web\.app$/.test(h);
}

function hostOf(url) {
  try {
    return new URL(url).hostname;
  } catch (_) {
    return null;
  }
}

/**
 * true si la petición viene de la app de ohtli.quest. Decide el Origin (el navegador lo pone en
 * toda petición entre orígenes y la página no lo puede cambiar); sin él, el Referer; y sin ninguno,
 * el dominio de Hosting por el que entró (ohtli.quest/v1/... llega con X-Forwarded-Host).
 */
function fromApp(req) {
  const origin = req.get('Origin');
  if (origin) return isAppHost(hostOf(origin));
  const referer = req.get('Referer');
  if (referer) return isAppHost(hostOf(referer));
  return isAppHost((req.get('X-Forwarded-Host') || '').split(',')[0].trim());
}

/** true si hay que rechazar la petición: viene de la app, el mantenimiento está activo y no es el superusuario. */
async function blocksAppRequest(admin, req) {
  return fromApp(req) && blocksRequest(admin, bearer(req));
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

module.exports = { revokeAllSessions, activationMs, isActive, inMaintenance, blocksRequest, blocksAppRequest, fromApp, isAppHost, bearer, isSuperToken, _reset: () => { cache = { at: 0, value: false }; } };
