const functions = require('firebase-functions');
const admin = require('firebase-admin');

admin.initializeApp();
const maintenance = require('./maintenance');
const antiScraping = require('./anti_scraping');
const zlib = require('zlib');

// Motor Yollotl (Cloud Run). Solo el gateway y las funciones lo llaman con GATEWAY_KEY.
const ENGINE_URL = 'https://api-xluju5gywq-uc.a.run.app';

/**
 * Helper to strip markdown characters and formatting to yield a clean description text.
 */
function stripMarkdown(text) {
  if (!text) return '';
  return text
    .replace(/(\*\*|__)(.*?)\1/g, '$2')          // bold
    .replace(/(\*|_)(.*?)\1/g, '$2')             // italics
    .replace(/~~(.*?)~~/g, '$2')                 // strikethrough
    .replace(/`{1,3}(.*?)\`{1,3}/g, '$1')        // code blocks
    .replace(/\[(.*?)\]\((.*?)\)/g, '$1')        // markdown links
    .replace(/[#*+\-`\[\]\(\){}~]/g, '')         // remaining syntax characters
    .replace(/\s+/g, ' ')                        // collapse whitespace
    .trim();
}

exports.serveTripMeta = functions.https.onRequest(async (req, res) => {
  // Rastreadores de IA: ni vista previa ni redirección (ver functions/anti_scraping.js)
  if (antiScraping.isAiBot(req.headers['user-agent'])) {
    res.status(403).set('X-Robots-Tag', 'noai, noimageai').send('Forbidden');
    return;
  }
  const pathParts = req.path.split('/').filter(Boolean); // Remove empty strings
  // Expected path format: /viajes/authorId/tripId
  // pathParts will be: ['viajes', 'authorId', 'tripId']
  
  let authorId = null;
  let tripId = null;

  if (pathParts.length >= 3 && pathParts[0] === 'viajes') {
    authorId = pathParts[1];
    tripId = pathParts[2];
  }

  // If we couldn't parse the IDs, redirect humans or return simple empty response for bots
  if (!authorId || !tripId) {
    const userAgent = req.headers['user-agent'] || '';
    const isBot = /facebookexternalhit|twitterbot|whatsapp|slackbot|telegrambot|google\-structured\-data\-testing\-tool|linkedinbot|embedly|quora link preview|rogue/i.test(userAgent);
    
    if (isBot) {
      return res.status(404).send('Not Found');
    } else {
      return res.redirect(302, `https://${req.hostname}/`);
    }
  }

  const userAgent = req.headers['user-agent'] || '';
  const isBot = /facebookexternalhit|twitterbot|whatsapp|slackbot|telegrambot|google\-structured\-data\-testing\-tool|linkedinbot|embedly|quora link preview|rogue/i.test(userAgent);

  if (isBot) {
    try {
      const db = admin.firestore();
      const tripDoc = await db.collection('users').doc(authorId).collection('trips').doc(tripId).get();

      if (tripDoc.exists) {
        const tripData = tripDoc.data();
        
        // Only show previews for published public trips
        if (tripData && tripData.status === 'published' && tripData.visibility === 'public') {
          const title = tripData.title || 'Bitácora de Viaje | Ohtli';
          const rawDescription = tripData.description || 'El viaje empieza aquí. Sigue mis pasos en Ohtli.';
          const description = stripMarkdown(rawDescription);
          const coverUrl = tripData.coverUrl || `https://${req.hostname}/assets/logo.svg`;

          // Generate dynamic HTML with meta tags
          res.status(200).send(`<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>${title}</title>
    <meta name="description" content="${description}">
    
    <!-- Open Graph / Facebook -->
    <meta property="og:type" content="website">
    <meta property="og:title" content="${title}">
    <meta property="og:description" content="${description}">
    <meta property="og:image" content="${coverUrl}">
    <meta property="og:url" content="https://${req.hostname}/viajes/${authorId}/${tripId}">
    
    <!-- Twitter -->
    <meta name="twitter:card" content="summary_large_image">
    <meta name="twitter:title" content="${title}">
    <meta name="twitter:description" content="${description}">
    <meta name="twitter:image" content="${coverUrl}">
  </head>
  <body>
    <h1>${title}</h1>
    <p>${description}</p>
    <img src="${coverUrl}" alt="Cover Image" />
  </body>
</html>`);
          return;
        }
      }
      
      // If trip doesn't exist or is not public, return fallback default tags
      res.status(200).send(`<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>Ohtli | El viaje empieza aquí</title>
    <meta name="description" content="Diseña tu camino, explora bitácoras y comparte aventuras con tus amigos.">
    <meta property="og:title" content="Ohtli | El viaje empieza aquí">
    <meta property="og:description" content="Diseña tu camino, explora bitácoras y comparte aventuras con tus amigos.">
  </head>
  <body>
    <h1>Ohtli</h1>
  </body>
</html>`);
    } catch (error) {
      console.error('Error serving trip meta tags:', error);
      res.status(500).send('Internal Server Error');
    }
  } else {
    // Human visitor: redirect to the SPA router on root path
    res.redirect(302, `https://${req.hostname}/?tripId=${tripId}&authorId=${authorId}`);
  }
});

const INFRASTRUCTURE_NAME_REGEX = /(\b(s[oó]lo\s+entrada|only\s+entrance|s[oó]lo\s+salida|only\s+exit|no\s+exit|no\s+entry|sin\s+salida|entrada\s+y\s+salida|staff\s+only)\b|^(entrada|salida|acceso|puerta|port[oó]n|reja|barrera|torniquetes?|caseta|vigilancia|taquillas?|estacionamiento|parking|ba[ñn]os?|sanitarios?|wc|cajero|atm|m[oó]dulo\s+de\s+informaci[oó]n|informaci[oó]n|mapa|letrero|and[eé]n)(\b|\s|:|-|\/)|\b(entrada\s+principal|entrada\s+peatonal|entrada\s+vehicular|acceso\s+peatonal|acceso\s+vehicular|acceso\s+principal|puerta\s+\d+|acceso\s+\d+|entrada\s+\d+|gate\s+\d+|main\s+entrance)\b)/i;

const BLOCKED_POI_IDS = new Set(['2005860965', 'osm_2005860965']);
const GENERIC_POI_NAMES = new Set(['', 'lugar', 'lugar sin nombre', 'sin nombre', 'poi', 'unnamed', 'n/a', 'null', 'none']);

async function purgeInvalidPoisInLocalFirestore() {
  const db = admin.firestore();
  const purged = { pois: [], pois_lab: [] };
  for (const colName of ['pois', 'pois_lab']) {
    try {
      const colRef = db.collection(colName);
      for (const blockedId of ['osm_2005860965', '2005860965']) {
        const snap = await colRef.doc(blockedId).get();
        if (snap.exists) {
          await colRef.doc(blockedId).delete();
          purged[colName].push(blockedId);
        }
      }
      const allDocs = await colRef.get();
      for (const doc of allDocs.docs) {
        const data = doc.data() || {};
        const name = String(data.name || '').trim();
        const tags = data.tags || {};
        const isInvalidId = BLOCKED_POI_IDS.has(doc.id) || BLOCKED_POI_IDS.has(String(data.poi_id || '').trim());
        const isInvalidName = name.length < 3 || GENERIC_POI_NAMES.has(name.toLowerCase()) || INFRASTRUCTURE_NAME_REGEX.test(name);
        const hasEntranceOrBarrier = Boolean(tags.entrance || tags.barrier);
        if (isInvalidId || isInvalidName || hasEntranceOrBarrier) {
          await colRef.doc(doc.id).delete();
          if (!purged[colName].includes(doc.id)) {
            purged[colName].push(doc.id);
          }
        }
      }
    } catch (err) {
      console.error(`Error purging ${colName}:`, err);
    }
  }
  return purged;
}

// IP del cliente para los límites por red del motor (#23, #65). Firebase Hosting la pone en
// Fastly-Client-IP; sin Hosting, el primer valor de X-Forwarded-For. El motor solo confía en ella
// si llega con la clave compartida GATEWAY_KEY (secreto en este proyecto y en el del motor) y la
// convierte en un seudónimo de la red /24; nunca la guarda en claro.
function clientIp(req) {
  const fastly = (req.get('Fastly-Client-IP') || '').trim();
  if (fastly) return fastly;
  const xff = (req.get('X-Forwarded-For') || '').split(',')[0].trim();
  return xff || req.ip || '';
}

exports.apiGateway = functions.https.onRequest({ secrets: ['GATEWAY_KEY'] }, async (req, res) => {
  // Configuración de CORS
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS, PUT, DELETE');
  res.set('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-Firebase-AppCheck');

  if (req.method === 'OPTIONS') {
    res.status(204).send('');
    return;
  }

  // Mantenimiento de la app: lo que viene de ohtli.quest solo pasa si es del superusuario. Labs, la
  // API (api.ohtli.quest) y los clientes de servidor no se ven afectados (functions/maintenance.js).
  // /health queda abierto.
  if (!req.path.startsWith('/health') && (await maintenance.blocksAppRequest(admin, req))) {
    res.status(503).set('Retry-After', '300').send({ error: 'maintenance' });
    return;
  }

  // Crawlers de IA y scrapers declarados: fuera (ver functions/anti_scraping.js)
  if (antiScraping.isAiBot(req.get('User-Agent'))) {
    res.status(403).send({ error: 'ai_crawler_blocked' });
    return;
  }

  // Listado de lugares: el catálogo entero solo con App Check; sin él, consultas chicas
  let forwardUrl = req.url;
  const poisList = req.method === 'GET' && antiScraping.isPoisList(req.path);
  if (poisList) {
    const appCheck = await antiScraping.hasAppCheck(admin, req);
    let superUser = false;
    if (req.query.include_vectors && maintenance.bearer(req)) {
      try {
        superUser = maintenance.isSuperToken(await admin.auth().verifyIdToken(maintenance.bearer(req)));
      } catch (_) {}
    }
    const decision = antiScraping.poisPolicy(req.query, { appCheck, superUser });
    if (decision.block) {
      res.status(decision.block.status).send({ error: decision.block.error });
      return;
    }
    const qs = new URLSearchParams(decision.query).toString();
    forwardUrl = req.path + (qs ? `?${qs}` : '');
  }

  // replicate/cleanup también purgan el Firestore local, pero solo después de que el motor
  // aceptó la petición (exige el ID token de un miembro de Ohtli Labs): una petición anónima
  // no debe poder disparar la purga.
  const purgesLocal = req.path.includes('/recolector/cleanup') || req.path.includes('/recolector/replicate');
  let localPurged = null;

  // Como el rewrite en Firebase Hosting incluye /api/... y /v1/..., usamos req.url o req.path directamente
  const targetUrl = ENGINE_URL + forwardUrl;

  try {
    const fetchResponse = await fetch(targetUrl, {
      method: req.method,
      headers: {
        'Content-Type': req.get('Content-Type') || 'application/json',
        'Accept': req.get('Accept') || '*/*',
        // El motor valida el ID token de Firebase (endpoints con sesión y de laboratorio).
        ...(req.get('Authorization') ? { 'Authorization': req.get('Authorization') } : {}),
        ...(process.env.GATEWAY_KEY ? { 'X-Ohtli-Gateway-Key': process.env.GATEWAY_KEY, 'X-Ohtli-Client-IP': clientIp(req) } : {}),
      },
      body: req.method !== 'GET' && req.method !== 'HEAD' ? req.rawBody : undefined
    });

    const data = await fetchResponse.text();
    if (purgesLocal && fetchResponse.ok) {
      localPurged = await purgeInvalidPoisInLocalFirestore();
    }
    
    // Copy some relevant headers back
    res.set('Content-Type', fetchResponse.headers.get('Content-Type') || 'application/json');
    const cacheControl = fetchResponse.headers.get('Cache-Control');
    if (poisList) {
      // Nunca en el CDN: la caché compartida no distingue quién trae App Check y serviría el
      // catálogo completo a cualquiera que pida la misma URL.
      res.set('Cache-Control', 'private, max-age=180');
    } else if (cacheControl) {
      res.set('Cache-Control', cacheControl);
    } else if (req.path.startsWith('/v1/pois') && req.method === 'GET') {
      res.set('Cache-Control', 'public, max-age=180, s-maxage=300');
    }
    if (localPurged && req.path.includes('/recolector/cleanup')) {
      try {
        const parsed = JSON.parse(data);
        parsed.local_firestore_purged = localPurged;
        res.status(fetchResponse.status).send(JSON.stringify(parsed));
        return;
      } catch (_) {}
    }
    res.status(fetchResponse.status).send(data);
  } catch (error) {
    console.error('API Gateway Error:', error);
    res.status(500).send({ error: 'Gateway Error', details: error.toString() });
  }
});

// SSO entre subdominios (ohtli.quest → lab.ohtli.quest). Ver functions/sso.js.
exports.ssoBridge = functions.https.onRequest(require('./sso').makeHandler(admin));

// Directorio de contactos verificados de perfiles públicos. Ver functions/directory.js.
exports.contactDirectory = functions.https.onRequest(require('./directory').makeHandler(admin));

// ---------------------------------------------------------------------------
// Avisos push (FCM): llegan aunque Ohtli esté cerrado. Ver functions/push.js,
// functions/trip_follow.js, lib/services/push_service.dart y web/ohtli_sw.js.
// ---------------------------------------------------------------------------
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { Timestamp } = require('firebase-admin/firestore');
const push = require('./push');
const tripFollow = require('./trip_follow');

// Un aviso con fecha en el futuro (plan sorpresa que se abre después) espera aquí su hora.
const PUSH_QUEUE = 'push_queue';

async function sendNotificationPush(db, uid, notifId, data) {
  const { title, body } = push.describePush(data);
  const payload = push.pushPayload({
    title,
    body,
    url: push.urlForNotification(uid, data),
    tag: `n-${notifId}`,
    kind: String(data.type || ''),
  });
  return push.sendToUser(db, admin.messaging(), uid, payload);
}

// Cada aviso nuevo de la campana (users/{uid}/notifications) se manda también como push.
exports.pushOnNotification = onDocumentCreated(
  { document: 'users/{uid}/notifications/{notifId}', region: 'us-central1', memory: '256MiB', maxInstances: 10 },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    const data = snap.data() || {};
    const { uid, notifId } = event.params;
    if (data.read === true || data.push === false) return;
    const db = admin.firestore();
    const ts = data.timestamp;
    if (ts instanceof Timestamp && ts.toMillis() > Date.now() + 60 * 1000) {
      await db.collection(PUSH_QUEUE).doc(`${uid}_${notifId}`).set({ uid, notifId, sendAt: ts });
      console.log('[push] en espera', uid, notifId, ts.toDate().toISOString());
      return;
    }
    const res = await sendNotificationPush(db, uid, notifId, data);
    console.log('[push] aviso', data.type, uid, notifId, JSON.stringify(res));
  }
);

// «Tus rutas con IA están listas» aunque Ohtli esté cerrado: el motor refleja cada trabajo en
// itinerary_jobs/{jobId}; al pasar a listo o fallido se crea el aviso de la campana (y con él el
// push de arriba). Ver functions/itinerary_alerts.js.
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { FieldValue } = require('firebase-admin/firestore');
const itineraryAlerts = require('./itinerary_alerts');

exports.itineraryJobAlert = onDocumentWritten(
  { document: 'itinerary_jobs/{jobId}', region: 'us-central1', memory: '256MiB', maxInstances: 10 },
  async (event) => {
    const before = event.data && event.data.before && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after && event.data.after.exists ? event.data.after.data() : null;
    const alert = itineraryAlerts.alertForJobChange(event.params.jobId, before, after);
    if (!alert) return;
    const r = await itineraryAlerts.createJobAlert(admin.firestore(), alert, FieldValue.serverTimestamp());
    console.log('[push] rutas con IA', alert.data.type, alert.uid, event.params.jobId, r);
  }
);

// Cada 15 minutos (era cada 5 hasta el 14-dic-2026, para bajar el costo): avisos de «hora de salir»
// del modo viaje y avisos en espera que ya tocan. El de «es hora» tiene 20 min de ventana y siempre
// llega; el de «ya casi» (10 min antes) puede no alcanzar a salir.
exports.pushTick = onSchedule(
  { schedule: 'every 15 minutes', region: 'us-central1', memory: '256MiB', timeoutSeconds: 120, maxInstances: 1, retryCount: 0 },
  async () => {
    const db = admin.firestore();
    const now = new Date();

    const follows = await db.collection('trip_follows').where('enabled', '==', true).limit(500).get();
    for (const doc of follows.docs) {
      try {
        const r = await tripFollow.checkFollow(db, admin.messaging(), doc, now, push);
        if (r !== 'nada que avisar' && r !== 'sin parada abierta') console.log('[push] seguir viaje', doc.id, r);
      } catch (e) {
        console.error('[push] seguir viaje', doc.id, e);
      }
    }

    const due = await db.collection(PUSH_QUEUE).where('sendAt', '<=', Timestamp.fromDate(now)).limit(200).get();
    for (const q of due.docs) {
      const { uid, notifId } = q.data();
      try {
        const n = await db.collection('users').doc(uid).collection('notifications').doc(notifId).get();
        // Si ya la borraron o la leyeron, no se manda.
        if (n.exists && n.get('read') !== true) {
          const res = await sendNotificationPush(db, uid, notifId, n.data());
          console.log('[push] aviso en espera', uid, notifId, JSON.stringify(res));
        }
        await q.ref.delete();
      } catch (e) {
        console.error('[push] aviso en espera', q.id, e);
      }
    }
  }
);

// ---------------------------------------------------------------------------
// "Enviar comentarios": cada comentario nuevo se manda por correo al equipo.
// Ver functions/feedback.js (destinatario en private_config/feedback y extensión Trigger Email).
// ---------------------------------------------------------------------------
const feedback = require('./feedback');

exports.feedbackEmail = onDocumentCreated(
  { document: 'app_feedback/{feedbackId}', region: 'us-central1', memory: '256MiB', maxInstances: 5 },
  async (event) => {
    if (!event.data) return;
    const r = await feedback.handleFeedback(admin.firestore(), event.data, event.params.feedbackId, Date.now(), admin.storage().bucket());
    console.log('[feedback]', event.params.feedbackId, r);
  }
);

// Cada foto donada o reporte de un lugar nuevo también avisa por correo (si su sección lo tiene
// encendido en la bandeja de administración).
exports.placeFeedbackEmail = onDocumentCreated(
  { document: 'place_feedback/{feedbackId}', region: 'us-central1', memory: '256MiB', maxInstances: 5 },
  async (event) => {
    if (!event.data) return;
    const r = await feedback.handlePlaceFeedback(admin.firestore(), event.data, event.params.feedbackId);
    console.log('[feedback] lugar', event.params.feedbackId, r);
  }
);

// Mantenimiento: al empezar (manual o por ventana) se cierran las sesiones de todos menos el
// superusuario, una vez por activación (sessionsRevokedAt). Ver functions/maintenance.js.
// Cada 15 minutos (era cada minuto hasta el 14-dic-2026, para bajar el costo): las sesiones se
// cierran a más tardar 15 minutos después de empezar el mantenimiento.
exports.maintenanceTick = onSchedule(
  { schedule: 'every 15 minutes', region: 'us-central1', memory: '256MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0 },
  async () => {
    const ref = admin.firestore().collection('app_config').doc('maintenance');
    const snap = await ref.get();
    if (!snap.exists) return;
    const data = snap.data();
    const now = Date.now();
    const since = maintenance.activationMs(data, now);
    if (since === null) return;
    const done = data.sessionsRevokedAt && data.sessionsRevokedAt.toMillis ? data.sessionsRevokedAt.toMillis() : 0;
    if (done >= since) return;
    const n = await maintenance.revokeAllSessions(admin);
    await ref.set({ sessionsRevokedAt: Timestamp.fromDate(new Date()) }, { merge: true });
    console.log('[mantenimiento] sesiones cerradas:', n);
  }
);

// Copia del catálogo de Lugares para que la app cargue al instante (antes era el archivo público
// /pois_catalog.json en Hosting: todo el catálogo en una sola descarga para cualquier scraper).
// catalogSnapshot la guarda cada 30 min en Storage (fuera del alcance de las reglas) y poisCatalog
// la entrega solo a la app con App Check. Ver functions/anti_scraping.js.
const CATALOG_OBJECT = 'private/pois_catalog.json.gz';
let catalogCache = { at: 0, gz: null };

exports.catalogSnapshot = onSchedule(
  { schedule: 'every 30 minutes', region: 'us-central1', memory: '512MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0, secrets: ['GATEWAY_KEY'] },
  async () => {
    const res = await fetch(`${ENGINE_URL}/v1/pois`, {
      headers: { Accept: 'application/json', ...(process.env.GATEWAY_KEY ? { 'X-Ohtli-Gateway-Key': process.env.GATEWAY_KEY } : {}) },
      signal: AbortSignal.timeout(240 * 1000),
    });
    if (!res.ok) throw new Error(`catálogo: HTTP ${res.status}`);
    const text = await res.text();
    const data = JSON.parse(text);
    if (!Array.isArray(data.pois) || data.pois.length < 100) throw new Error('catálogo: respuesta incompleta');
    await admin.storage().bucket().file(CATALOG_OBJECT).save(zlib.gzipSync(Buffer.from(text, 'utf8')), {
      contentType: 'application/json',
      metadata: { cacheControl: 'private, no-store' },
      resumable: false,
    });
    console.log('[catálogo] copia guardada:', data.pois.length, 'lugares');
  }
);

exports.poisCatalog = functions.https.onRequest({ memory: '512MiB', maxInstances: 20 }, async (req, res) => {
  res.set('X-Robots-Tag', 'noindex, noai, noimageai');
  if (antiScraping.isAiBot(req.get('User-Agent'))) {
    res.status(403).send({ error: 'ai_crawler_blocked' });
    return;
  }
  if (await maintenance.blocksAppRequest(admin, req)) {
    res.status(503).send({ error: 'maintenance' });
    return;
  }
  if (!(await antiScraping.hasAppCheck(admin, req))) {
    res.status(403).send({ error: 'app_check_required' });
    return;
  }
  try {
    if (!catalogCache.gz || Date.now() - catalogCache.at > 5 * 60 * 1000) {
      const [buf] = await admin.storage().bucket().file(CATALOG_OBJECT).download();
      catalogCache = { at: Date.now(), gz: buf };
    }
  } catch (e) {
    console.error('[catálogo] sin copia:', e.message);
    if (!catalogCache.gz) {
      res.status(404).send({ error: 'catalog_unavailable' });
      return;
    }
  }
  res.set('Content-Type', 'application/json; charset=utf-8');
  res.set('Cache-Control', 'private, max-age=600');
  if (/\bgzip\b/.test(req.get('Accept-Encoding') || '')) {
    res.set('Content-Encoding', 'gzip');
    res.status(200).send(catalogCache.gz);
  } else {
    res.status(200).send(zlib.gunzipSync(catalogCache.gz));
  }
});
