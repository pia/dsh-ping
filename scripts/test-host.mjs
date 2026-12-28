import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { apply, PING_EVENTS_PATH, PING_RAISE_PATH, PING_VIEWING_PATH } from '../index.js';
import { PopupNotifier } from '../notify.js';

const notified = [];
const dismissed = [];
let disposed = 0;
const originalNotify = PopupNotifier.prototype.notify;
const originalDismiss = PopupNotifier.prototype.dismiss;
const originalDispose = PopupNotifier.prototype.dispose;

PopupNotifier.prototype.notify = function (input) { notified.push(input); };
PopupNotifier.prototype.dismiss = function (sessionId) { dismissed.push(sessionId); };
PopupNotifier.prototype.dispose = function () { disposed += 1; };

const eventHandlers = new Map();
const routes = new Map();
const rootDisposers = [];
const webDisposers = [];

const ctx = {
  on(type, handler) {
    eventHandlers.set(type, handler);
    return () => {};
  },
  effect(factory) {
    const dispose = factory();
    if (typeof dispose === 'function') rootDisposers.push(dispose);
  },
  get(name) {
    return name === 'sessionTitle' ? { get: () => ({ title: '会话标题' }) } : undefined;
  },
  inject(deps, callback) {
    assert.ok(deps.includes('webServer'));
    callback({
      webServer: {
        register(route) {
          routes.set(route.path, route.handler);
          return () => { routes.delete(route.path); };
        },
      },
      effect(factory) {
        const dispose = factory();
        if (typeof dispose === 'function') webDisposers.push(dispose);
      },
    });
  },
};

function callRoute(handler, { method = 'POST', body = '' } = {}) {
  const req = new EventEmitter();
  req.method = method;
  req.setEncoding = () => {};
  return new Promise((resolve, reject) => {
    const res = {
      status: 0,
      headers: null,
      body: '',
      writeHead(status, headers) {
        this.status = status;
        this.headers = headers ?? null;
        return this;
      },
      end(chunk = '') {
        this.body += chunk;
        resolve(this);
        return this;
      },
    };
    try {
      handler(req, res);
      queueMicrotask(() => {
        if (body) req.emit('data', body);
        req.emit('end');
      });
    } catch (error) {
      reject(error);
    }
  });
}

const completed = { type: 'turn/end', data: { reason: { kind: 'completed' } } };
const session = (id, cwd = 'C:\\Work\\Demo') => ({ id, header: { cwd } });

try {
  apply(ctx, { sound: false });
  assert.ok(routes.has(PING_EVENTS_PATH));
  assert.ok(routes.has(PING_RAISE_PATH));
  assert.ok(routes.has(PING_VIEWING_PATH));
  const turn = eventHandlers.get('session/event');
  const viewing = routes.get(PING_VIEWING_PATH);

  let res = await callRoute(viewing, { method: 'GET' });
  assert.equal(res.status, 405);

  res = await callRoute(viewing, { body: '{' });
  assert.equal(res.status, 400);
  assert.equal(dismissed.length, 0);

  res = await callRoute(viewing, { body: JSON.stringify({ sessionId: 'sess-1' }) });
  assert.equal(res.status, 200);
  assert.deepEqual(JSON.parse(res.body), { ok: true });
  assert.deepEqual(dismissed, ['sess-1']);

  // The conversation being viewed completes: no reminder.
  turn(session('sess-1'), completed);
  assert.equal(notified.length, 0);

  // A different conversation completes: still reminds, with dedupe metadata.
  turn(session('sess-2'), completed);
  assert.equal(notified.length, 1);
  assert.deepEqual(notified[0], { id: 'sess-2', title: '会话标题', project: 'c:/work/demo' });

  // Losing focus clears the viewed session; sess-1 can remind again.
  res = await callRoute(viewing, { body: JSON.stringify({ sessionId: '' }) });
  assert.equal(res.status, 200);
  assert.equal(dismissed.length, 1);
  turn(session('sess-1'), completed);
  assert.equal(notified.length, 2);
  assert.equal(notified[1].id, 'sess-1');

  // Entering sess-2 again dismisses it and suppresses its in-flight completion.
  res = await callRoute(viewing, { body: JSON.stringify({ sessionId: 'sess-2' }) });
  assert.equal(res.status, 200);
  assert.deepEqual(dismissed, ['sess-1', 'sess-2']);
  turn(session('sess-2'), completed);
  assert.equal(notified.length, 2);

  // Oversized bodies are rejected without changing viewing state.
  res = await callRoute(viewing, { body: 'x'.repeat(5000) });
  assert.equal(res.status, 413);

  for (const dispose of rootDisposers) dispose();
  for (const dispose of webDisposers) dispose();
  assert.equal(disposed, 1);
  console.log('host logic ok');
} finally {
  PopupNotifier.prototype.notify = originalNotify;
  PopupNotifier.prototype.dismiss = originalDismiss;
  PopupNotifier.prototype.dispose = originalDispose;
}
