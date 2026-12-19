import { spawn } from 'node:child_process';
import { isCompletionEvent, PopupNotifier, resolveTitle } from './notify.js';

/** SSE endpoint the client half subscribes to. */
export const PING_EVENTS_PATH = '/__dsh-ping/events';
/** POST endpoint that asks the host to restore/show/focus the desktop window. */
export const PING_RAISE_PATH = '/__dsh-ping/raise';

/**
 * Raise the desktop window by re-launching the application binary. The desktop
 * shell's single-instance lock turns that launch into restore → show → focus
 * on the running app. Mirrors the approach used by dsh-session-notification.
 */
function raiseDesktopWindow() {
  if (process.env.ELECTRON_RUN_AS_NODE === undefined || process.env.DSH_DESKTOP_DEV_APP === '1') return;
  const env = { ...process.env };
  delete env.ELECTRON_RUN_AS_NODE;
  try {
    spawn(process.execPath, [], { env, detached: true, stdio: 'ignore' }).unref();
  } catch (error) {
    console.warn('[dsh-ping] 无法唤回 DSH 窗口：', error);
  }
}

/**
 * dsh-ping (Host half): watch committed session events for a completed
 * top-level turn, send the conversation title + session id to the popup host,
 * and relay 查看 clicks to the connected page over SSE.
 * The title service is looked up at call time (ctx.get), so no static inject
 * wrapper fiber is created around this plugin.
 */
export function apply(ctx, config = {}) {
  /** Open SSE responses of connected DSH pages. */
  const subscribers = new Set();

  const openSession = (sessionId) => {
    const frame = `event: session\ndata: ${JSON.stringify({ sessionId })}\n\n`;
    for (const res of subscribers) {
      try {
        res.write(frame);
      } catch {
        subscribers.delete(res);
      }
    }
  };

  const notifier = new PopupNotifier({
    sound: config?.sound !== false,
    onOpen: openSession,
  });

  ctx.effect(() => () => notifier.dispose());

  ctx.inject(['webServer'], (webCtx) => {
    const webServer = webCtx.webServer;
    if (!webServer) return;

    const disposeEvents = webServer.register({
      kind: 'exact',
      path: PING_EVENTS_PATH,
      handler: (req, res) => {
        if (req.method !== 'GET') { res.writeHead(405).end(); return; }
        res.writeHead(200, {
          'content-type': 'text/event-stream; charset=utf-8',
          'cache-control': 'no-cache, no-transform',
          'connection': 'keep-alive',
          'x-accel-buffering': 'no',
        });
        try { res.write('retry: 3000\n\n'); } catch { /* client vanished */ }
        subscribers.add(res);
        let closed = false;
        const cleanup = () => {
          if (closed) return;
          closed = true;
          subscribers.delete(res);
        };
        req.on('close', cleanup);
        req.on('error', cleanup);
        res.on('close', cleanup);
        res.on('error', cleanup);
      },
    });

    const disposeRaise = webServer.register({
      kind: 'exact',
      path: PING_RAISE_PATH,
      handler: (req, res) => {
        if (req.method !== 'POST') { res.writeHead(405).end(); return; }
        raiseDesktopWindow();
        res.writeHead(200, { 'content-type': 'application/json' }).end('{"ok":true}');
      },
    });

    webCtx.effect(() => () => {
      try { disposeEvents?.(); } catch { /* already gone */ }
      try { disposeRaise?.(); } catch { /* already gone */ }
      for (const res of subscribers) {
        try { res.end(); } catch { /* already gone */ }
      }
      subscribers.clear();
    }, 'dsh-ping: routes');
  });

  ctx.on('session/event', (session, event) => {
    if (!isCompletionEvent(session, event)) return;
    notifier.notify({
      id: String(session.id ?? ''),
      title: resolveTitle(ctx, session),
    });
  });
}
