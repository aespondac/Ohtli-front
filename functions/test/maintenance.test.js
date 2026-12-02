const test = require('node:test');
const assert = require('node:assert');
const { isActive, blocksRequest, _reset } = require('../maintenance');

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
