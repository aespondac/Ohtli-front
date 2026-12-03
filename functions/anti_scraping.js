'use strict';
// Protección contra extracción masiva (crawlers de IA y scrapers). Tres piezas:
//  1. isAiBot: rastreadores de IA y frameworks de scraping declarados por su User-Agent → 403.
//     No toca buscadores (Googlebot, Bingbot) ni las vistas previas de enlaces (WhatsApp,
//     facebookexternalhit, Twitterbot…).
//  2. App Check: la app web manda X-Firebase-AppCheck (reCAPTCHA v3). Las descargas grandes del
//     catálogo solo se sirven con un token válido; un script sin navegador real no lo consigue.
//  3. poisPolicy: qué se permite en GET /v1/pois sin App Check (consultas chicas, nunca el
//     catálogo entero ni los vectores de embeddings).

const AI_BOTS = [
  'GPTBot', 'ChatGPT-User', 'OAI-SearchBot', 'ClaudeBot', 'Claude-Web', 'Claude-User', 'Claude-SearchBot',
  'anthropic-ai', 'CCBot', 'Google-Extended', 'GoogleOther', 'Google-CloudVertexBot', 'PerplexityBot',
  'Perplexity-User', 'Bytespider', 'TikTokSpider', 'Amazonbot', 'Applebot-Extended', 'meta-externalagent',
  'meta-externalfetcher', 'FacebookBot', 'cohere-ai', 'cohere-training-data-crawler', 'Diffbot',
  'ImagesiftBot', 'Omgilibot', 'Omgili', 'YouBot', 'DuckAssistBot', 'AI2Bot', 'Ai2Bot-Dolma', 'PetalBot',
  'Timpibot', 'PanguBot', 'Kangaroo Bot', 'Sidetrade', 'VelenPublicWebCrawler', 'Webzio-Extended',
  'ICC-Crawler', 'iaskspider', 'ISSCyberRiskCrawler', 'MistralAI-User', 'Brightbot', 'img2dataset',
  'Crawl4AI', 'Firecrawl', 'Scrapy', 'news-please', 'DataForSeoBot', 'magpie-crawler', 'Bravebot',
  'QualifiedBot', 'SemrushBot-OCOB', 'Andibot', 'LinerBot', 'Devin', 'Spider/2.0', 'colly',
];
const AI_BOT_RE = new RegExp(AI_BOTS.map((b) => b.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')).join('|'), 'i');

function isAiBot(userAgent) {
  return AI_BOT_RE.test(String(userAgent || ''));
}

/** Token de App Check válido en X-Firebase-AppCheck (false si falta o no verifica). */
async function hasAppCheck(admin, req) {
  const token = req.get('X-Firebase-AppCheck');
  if (!token) return false;
  try {
    await admin.appCheck().verifyToken(token);
    return true;
  } catch (_) {
    return false;
  }
}

// Sin App Check: cuántos lugares puede pedir una sola consulta
const MAX_LIMIT_ANON = 50;
const MAX_IDS_ANON = 20;

/**
 * Decide qué hacer con GET /v1/pois (el listado; /v1/pois/{id} no pasa por aquí).
 * Devuelve { block: {status, error} } o { query } con la consulta ya recortada.
 */
function poisPolicy(query, { appCheck, superUser }) {
  const q = { ...query };
  const truthy = (v) => v !== undefined && !['false', '0', ''].includes(String(v).toLowerCase());
  if (truthy(q.include_vectors) && !superUser) {
    return { block: { status: 403, error: 'vectors_not_public' } };
  }
  if (appCheck || superUser) return { query: q };
  const ids = q.ids ? String(q.ids).split(',').filter(Boolean) : [];
  const narrowed = ids.length > 0 || (q.q && String(q.q).trim()) || q.near;
  if (!narrowed) return { block: { status: 403, error: 'app_check_required' } };
  if (ids.length > MAX_IDS_ANON) q.ids = ids.slice(0, MAX_IDS_ANON).join(',');
  const lim = parseInt(q.limit, 10);
  q.limit = String(Number.isFinite(lim) && lim > 0 ? Math.min(lim, MAX_LIMIT_ANON) : MAX_LIMIT_ANON);
  delete q.refresh; // recargar el catálogo del motor no es para clientes anónimos
  return { query: q };
}

function isPoisList(path) {
  return /^\/(api\/)?v1\/pois\/?$/.test(path);
}

module.exports = { isAiBot, hasAppCheck, poisPolicy, isPoisList, AI_BOTS, MAX_LIMIT_ANON, MAX_IDS_ANON };
