const test = require('node:test');
const assert = require('node:assert');
const { isActive, blocksRequest, blocksAppRequest, fromApp, _reset } = require('../maintenance');

const ts = (ms) => ({ toMillis: () => ms });

test('isActive: manual, ventana y sin datos', () => {
  const now = 1000;
  assert.equal(isActive(null, now), false);
  assert.equal(isActive({ enabled: true }, now), true);
  assert.equal(isActive({ startAt: ts(2000) }, now), false);
  assert.equal(isActive({ startAt: ts(500) }, now), true);
  assert.equal(isActive({ startAt: ts(500), endAt: ts(900) }, now), false);
  assert.equal(isActive({ startAt: ts(500), endAt: ts(1500) }, now), true);
});

function fakeAdmin(data, decoded) {
  return {
    firestore: () => ({ collection: () => ({ doc: () => ({ get: async () => ({ exists: !!data, data: () => data }) }) }) }),
    auth: () => ({ verifyIdToken: async () => { if (!decoded) throw new Error('x'); return decoded; } }),
  };
}

test('blocksRequest: rechaza a todos menos al superusuario', async () => {
  _reset();
  const on = { enabled: true };
  assert.equal(await blocksRequest(fakeAdmin(on, { email: 'otra@x.com', email_verified: true }), 't'), true);
  assert.equal(await blocksRequest(fakeAdmin(on, null), null), true);
  assert.equal(await blocksRequest(fakeAdmin(on, null), 'malo'), true);
  assert.equal(await blocksRequest(fakeAdmin(on, { email: 'daniesponda120@gmail.com', email_verified: true }), 't'), false);
  _reset();
  assert.equal(await blocksRequest(fakeAdmin({ enabled: false }, null), null), false);
});

function fakeReq(headers) {
  const h = Object.fromEntries(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), v]));
  return { get: (name) => h[name.toLowerCase()] };
}

test('fromApp: solo la app de ohtli.quest; Labs, la API y los servidores no', () => {
  assert.equal(fromApp(fakeReq({ Origin: 'https://ohtli.quest' })), true);
  assert.equal(fromApp(fakeReq({ Origin: 'https://www.ohtli.quest' })), true);
  assert.equal(fromApp(fakeReq({ Origin: 'https://othli-497404.web.app' })), true);
  assert.equal(fromApp(fakeReq({ Origin: 'https://othli-497404--pr-12-abc.web.app' })), true);
  assert.equal(fromApp(fakeReq({ Origin: 'https://labs.ohtli.quest' })), false);
  assert.equal(fromApp(fakeReq({ Origin: 'https://api.ohtli.quest' })), false);
  // El Origin manda aunque haya entrado por el dominio principal
  assert.equal(fromApp(fakeReq({ Origin: 'https://labs.ohtli.quest', 'X-Forwarded-Host': 'ohtli.quest' })), false);
  // Sin Origin (GET del mismo origen): el Referer, y si no, el dominio de Hosting
  assert.equal(fromApp(fakeReq({ Referer: 'https://ohtli.quest/explorar' })), true);
  assert.equal(fromApp(fakeReq({ Referer: 'https://api.ohtli.quest/' })), false);
  assert.equal(fromApp(fakeReq({ 'X-Forwarded-Host': 'ohtli.quest' })), true);
  assert.equal(fromApp(fakeReq({ 'X-Forwarded-Host': 'api.ohtli.quest' })), false);
  // Clientes de servidor (sin Origin, Referer ni Hosting) y valores raros
  assert.equal(fromApp(fakeReq({})), false);
  assert.equal(fromApp(fakeReq({ Origin: 'null' })), false);
  assert.equal(fromApp(fakeReq({ Origin: 'https://ohtli.quest.evil.com' })), false);
});

test('blocksAppRequest: frena la app en mantenimiento, no a Labs ni a la API', async () => {
  const on = { enabled: true };
  const other = { email: 'otra@x.com', email_verified: true };
  _reset();
  assert.equal(await blocksAppRequest(fakeAdmin(on, other), fakeReq({ Origin: 'https://ohtli.quest', Authorization: 'Bearer t' })), true);
  assert.equal(await blocksAppRequest(fakeAdmin(on, null), fakeReq({ Origin: 'https://ohtli.quest' })), true);
  assert.equal(await blocksAppRequest(fakeAdmin(on, other), fakeReq({ Origin: 'https://labs.ohtli.quest', Authorization: 'Bearer t' })), false);
  assert.equal(await blocksAppRequest(fakeAdmin(on, null), fakeReq({ 'X-Forwarded-Host': 'api.ohtli.quest' })), false);
  assert.equal(await blocksAppRequest(fakeAdmin(on, null), fakeReq({})), false);
  assert.equal(await blocksAppRequest(fakeAdmin(on, { email: 'daniesponda120@gmail.com', email_verified: true }),
    fakeReq({ Origin: 'https://ohtli.quest', Authorization: 'Bearer t' })), false);
  _reset();
  assert.equal(await blocksAppRequest(fakeAdmin({ enabled: false }, null), fakeReq({ Origin: 'https://ohtli.quest' })), false);
});
