'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const a = require('../itinerary_alerts');

// Los mismos casos que prueba la app (test/itinerary_job_alert_test.dart).
const fixture = fs.readFileSync(path.join(__dirname, '../../test/fixtures/itinerary_job_cases.dart'), 'utf8');
const cases = JSON.parse(fixture.slice(fixture.indexOf("r'''") + 4, fixture.lastIndexOf("'''")));

for (const c of cases) {
  test(`caso compartido: ${c.name}`, () => {
    const r = a.alertForJobChange(c.jobId, c.before, c.after);
    assert.deepEqual(r && { uid: r.uid, notifId: r.notifId, type: r.data.type, message: r.data.message }, c.expected);
  });
}

test('plan en grupo también si el id viene dentro de la petición', () => {
  const after = { user_id: 'ana', status: 'completed', result: { options: [{}] }, request: { group_trip_id: 'g1' } };
  assert.equal(a.alertForJobChange('j', null, after), null);
});

test('crea el aviso una sola vez: si la app ya lo creó, no falla', async () => {
  const writes = [];
  let exists = false;
  const db = { collection: () => ({ doc: () => ({ collection: () => ({ doc: (id) => ({
    create: async (data) => {
      if (exists) { const e = new Error('ALREADY_EXISTS'); e.code = 6; throw e; }
      exists = true; writes.push({ id, data });
    },
  }) }) }) }) };
  const alert = a.alertForJobChange('j1', null, { user_id: 'ana', status: 'completed', result: { options: [{}, {}] } });
  assert.equal(await a.createJobAlert(db, alert, 'ahora'), 'creado');
  assert.equal(await a.createJobAlert(db, alert, 'ahora'), 'ya existía');
  assert.equal(writes.length, 1);
  assert.deepEqual(writes[0], { id: 'itinerary_j1', data: { type: 'itinerary_ready', job_id: 'j1', message: '¡Listo! Tienes 2 rutas con IA para elegir.', read: false, timestamp: 'ahora' } });
});

test('otros errores al crear sí se reportan', async () => {
  const db = { collection: () => ({ doc: () => ({ collection: () => ({ doc: () => ({ create: async () => { const e = new Error('x'); e.code = 7; throw e; } }) }) }) }) };
  const alert = a.alertForJobChange('j1', null, { user_id: 'ana', status: 'failed' });
  await assert.rejects(a.createJobAlert(db, alert, 'ahora'));
});
