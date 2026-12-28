import assert from 'node:assert/strict';

const requests = [];
const opened = [];
const windowListeners = new Map();
const documentListeners = new Map();
let documentFocused = true;
let selectionListener = null;
let selectionValue = {};
let source = null;

class FakeEventSource {
  constructor(url) {
    this.url = url;
    this.listeners = new Map();
    this.closed = false;
    source = this;
  }
  addEventListener(type, listener) {
    this.listeners.set(type, listener);
  }
  close() {
    this.closed = true;
  }
}

function addListener(bucket, type, listener) {
  if (!bucket.has(type)) bucket.set(type, new Set());
  bucket.get(type).add(listener);
}

function removeListener(bucket, type, listener) {
  bucket.get(type)?.delete(listener);
}

function fire(bucket, type) {
  for (const listener of bucket.get(type) ?? []) listener();
}

globalThis.window = {
  __ModuleLoader__: {
    load(definition) {
      globalThis.__dshPingDefinition = definition;
    },
  },
  addEventListener: (type, listener) => addListener(windowListeners, type, listener),
  removeEventListener: (type, listener) => removeListener(windowListeners, type, listener),
  focus() {},
};

globalThis.document = {
  visibilityState: 'visible',
  hasFocus: () => documentFocused,
  addEventListener: (type, listener) => addListener(documentListeners, type, listener),
  removeEventListener: (type, listener) => removeListener(documentListeners, type, listener),
};

globalThis.EventSource = FakeEventSource;
globalThis.fetch = async (url, init = {}) => {
  requests.push({ url, method: init.method, body: init.body ? JSON.parse(init.body) : null });
  return { ok: true };
};

await import('../client.js');
const definition = globalThis.__dshPingDefinition;
assert.ok(definition, 'client definition was captured');

const disposers = [];
const ctx = {
  uiWorkspace: {
    selection: {
      getSnapshot: () => selectionValue,
      subscribe(listener) {
        selectionListener = listener;
        return () => { selectionListener = null; };
      },
    },
    openSession(sessionId) {
      opened.push(sessionId);
    },
  },
  effect(factory) {
    const dispose = factory();
    if (typeof dispose === 'function') disposers.push(dispose);
  },
};

definition.factory().apply(ctx);
await Promise.resolve();

const lastViewing = () => requests.filter((r) => r.url === '/__dsh-ping/viewing').at(-1);
const viewingCount = () => requests.filter((r) => r.url === '/__dsh-ping/viewing').length;

assert.equal(source?.url, '/__dsh-ping/events');
assert.deepEqual(lastViewing().body, { sessionId: '' });
let count = viewingCount();

selectionValue = { sessionId: 'sess-1' };
selectionListener?.();
await Promise.resolve();
assert.equal(lastViewing().method, 'POST');
assert.deepEqual(lastViewing().body, { sessionId: 'sess-1' });

count = viewingCount();
selectionListener?.();
await Promise.resolve();
assert.equal(viewingCount(), count, 'unchanged selection is not reported twice');

selectionValue = { sessionId: 'sess-2' };
selectionListener?.();
await Promise.resolve();
assert.deepEqual(lastViewing().body, { sessionId: 'sess-2' });

documentFocused = false;
fire(windowListeners, 'blur');
await Promise.resolve();
assert.deepEqual(lastViewing().body, { sessionId: '' });

documentFocused = true;
fire(windowListeners, 'focus');
await Promise.resolve();
assert.deepEqual(lastViewing().body, { sessionId: 'sess-2' });

globalThis.document.visibilityState = 'hidden';
fire(documentListeners, 'visibilitychange');
await Promise.resolve();
assert.deepEqual(lastViewing().body, { sessionId: '' });

globalThis.document.visibilityState = 'visible';
fire(documentListeners, 'visibilitychange');
await Promise.resolve();
assert.deepEqual(lastViewing().body, { sessionId: 'sess-2' });

source.listeners.get('session')({ data: JSON.stringify({ sessionId: 'sess-3' }) });
await Promise.resolve();
await Promise.resolve();
assert.deepEqual(opened, ['sess-3']);
assert.ok(requests.some((r) => r.url === '/__dsh-ping/raise' && r.method === 'POST'));

for (const dispose of disposers) dispose();
assert.equal(source.closed, true);
assert.equal(selectionListener, null);
assert.equal(windowListeners.get('focus')?.size ?? 0, 0);
assert.equal(documentListeners.get('visibilitychange')?.size ?? 0, 0);

console.log('client logic ok');
