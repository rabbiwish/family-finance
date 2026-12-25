// Runs web/firebase-messaging-sw.js against a fake browser.
// Run: node --test test/push_worker.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const code = readFileSync(new URL('../web/firebase-messaging-sw.js', import.meta.url), 'utf8');
const APP = 'https://example.test/family-finance/';

function start({ windows = [] } = {}) {
  const on = {}, shown = [], opened = [], stored = {};
  const self = {
    registration: { scope: APP, showNotification: async (title, o) => shown.push({ title, ...o }) },
    clients: {
      matchAll: async () => windows,
      openWindow: async (u) => opened.push(u),
      claim: async () => {},
    },
    skipWaiting() {},
    addEventListener: (type, fn) => (on[type] = fn),
  };
  const caches = { open: async () => ({ put: async (k, r) => (stored[k] = await r.text()) }) };
  vm.runInNewContext(code, { self, caches, Response, Date, JSON, Promise });
  const fire = async (type, event) => {
    let work;
    on[type]({ ...event, waitUntil: (p) => (work = p) });
    await work;
  };
  return { fire, shown, opened, stored };
}
const page = (focus = async () => {}) => {
  const got = [];
  return { got, postMessage: (m) => got.push(m), focus };
};
const push = (payload) => ({ data: { json: () => payload } });

test('one notification per push, and an open app is told', async () => {
  const w = page();
  const sw = start({ windows: [w] });
  await sw.fire('push', push({ notification: { title: 'T', body: 'B' }, data: { category: 'TEST', action_route: '/dues' } }));
  assert.equal(sw.shown.length, 1);
  assert.equal(sw.shown[0].title, 'T');
  assert.equal(sw.shown[0].data.route, '/dues');
  assert.equal(w.got[0].type, 'ff-push');
  assert.equal(w.got[0].category, 'TEST');
});

test('a push without readable data still shows something (iPhone rule)', async () => {
  const sw = start();
  await sw.fire('push', { data: { json: () => { throw new Error('not json'); } } });
  assert.equal(sw.shown.length, 1);
});

const click = (route) => ({ notification: { close() {}, data: { route } } });

test('tap with the app closed stores the route and opens the app', async () => {
  const sw = start();
  await sw.fire('notificationclick', click('/reports?month=2026-11'));
  assert.equal(JSON.parse(sw.stored[APP + '__open_route']).route, '/reports?month=2026-11');
  assert.deepEqual(sw.opened, [APP]);
});

test('tap with the app open focuses it instead of opening another', async () => {
  const w = page();
  const sw = start({ windows: [w] });
  await sw.fire('notificationclick', click('/dues'));
  assert.equal(w.got[0].type, 'ff-open');
  assert.equal(sw.opened.length, 0);
});

test('tap opens the app when the open one cannot be focused', async () => {
  const sw = start({ windows: [page(async () => { throw new Error('no'); })] });
  await sw.fire('notificationclick', click('/dues'));
  assert.deepEqual(sw.opened, [APP]);
});
