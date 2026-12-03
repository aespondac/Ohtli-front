const test = require('node:test');
const assert = require('node:assert');
const { isAiBot, poisPolicy, isPoisList, MAX_LIMIT_ANON, MAX_IDS_ANON } = require('../anti_scraping');

test('isAiBot: crawlers de IA sí; buscadores, vistas previas y navegadores no', () => {
  for (const ua of [
    'Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko; compatible; GPTBot/1.2; +https://openai.com/gptbot)',
    'Mozilla/5.0 (compatible; ClaudeBot/1.0; +claudebot@anthropic.com)',
    'CCBot/2.0 (https://commoncrawl.org/faq/)',
    'Mozilla/5.0 (compatible; Bytespider; spider-feedback@bytedance.com)',
    'meta-externalagent/1.1',
    'Scrapy/2.11.0 (+https://scrapy.org)',
    'Mozilla/5.0 (compatible; PerplexityBot/1.0)',
  ]) assert.equal(isAiBot(ua), true, ua);
  for (const ua of [
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131 Safari/537.36',
    'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)',
    'Mozilla/5.0 (compatible; bingbot/2.0)',
    'facebookexternalhit/1.1',
    'WhatsApp/2.23.20.0',
    'Twitterbot/1.0',
    '',
  ]) assert.equal(isAiBot(ua), false, ua);
});

test('isPoisList: solo el listado', () => {
  assert.equal(isPoisList('/v1/pois'), true);
  assert.equal(isPoisList('/api/v1/pois/'), true);
  assert.equal(isPoisList('/v1/pois/abc'), false);
});

test('poisPolicy: catálogo completo solo con App Check', () => {
  assert.deepEqual(poisPolicy({}, { appCheck: false }).block, { status: 403, error: 'app_check_required' });
  assert.deepEqual(poisPolicy({ limit: '1000' }, { appCheck: false }).block.error, 'app_check_required');
  assert.deepEqual(poisPolicy({}, { appCheck: true }).query, {});
});

test('poisPolicy: vectores nunca, salvo el superusuario', () => {
  assert.equal(poisPolicy({ include_vectors: 'true' }, { appCheck: true }).block.error, 'vectors_not_public');
  assert.equal(poisPolicy({ include_vectors: 'false' }, { appCheck: true }).block, undefined);
  assert.ok(poisPolicy({ include_vectors: 'true' }, { appCheck: false, superUser: true }).query);
});

test('poisPolicy: sin App Check se recortan las consultas', () => {
  const ids = Array.from({ length: 40 }, (_, i) => `p${i}`).join(',');
  const r = poisPolicy({ ids, refresh: 'true' }, { appCheck: false }).query;
  assert.equal(r.ids.split(',').length, MAX_IDS_ANON);
  assert.equal(r.limit, String(MAX_LIMIT_ANON));
  assert.equal(r.refresh, undefined);
  assert.equal(poisPolicy({ q: 'museo', limit: '80' }, { appCheck: false }).query.limit, String(MAX_LIMIT_ANON));
  assert.equal(poisPolicy({ near: '19.4,-99.1', limit: '10' }, { appCheck: false }).query.limit, '10');
});
