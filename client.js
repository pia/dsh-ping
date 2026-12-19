/**
 * dsh-ping (Client half): listen for 查看 clicks relayed by the Host over SSE
 * and open the matching conversation in the DeepSeek Harness window.
 *
 * No visual UI is registered; this module only connects the page to the
 * plugin's own host routes.
 */
window.__ModuleLoader__.load({
  id: 'dsh-ping',
  factory() {
    const EVENTS_PATH = '/__dsh-ping/events';
    const RAISE_PATH = '/__dsh-ping/raise';
    const RAISE_METHODS = ['raise', 'restore', 'show', 'focus'];

    async function raiseWindow() {
      try {
        const target = globalThis.dshDesktop?.window;
        const steps = RAISE_METHODS
          .map((method) => [method, target?.[method]])
          .filter(([, fn]) => typeof fn === 'function');
        if (steps.length > 0 && !steps.every(([method]) => method === 'focus')) {
          for (const [, step] of steps) {
            try { await step.call(target); } catch { /* try the remaining steps */ }
          }
          return;
        }
      } catch { /* fall through to the host relaunch */ }

      try { window.focus(); } catch { /* not fatal */ }
      try {
        await fetch(RAISE_PATH, { method: 'POST', keepalive: true });
      } catch { /* navigation below does not depend on the raise */ }
    }

    return {
      inject: ['uiWorkspace'],
      apply(ctx) {
        if (typeof EventSource === 'undefined') return;

        const source = new EventSource(EVENTS_PATH);
        source.addEventListener('session', (event) => {
          let sessionId = '';
          try {
            sessionId = JSON.parse(event.data)?.sessionId ?? '';
          } catch {
            sessionId = '';
          }
          if (!sessionId) return;
          try {
            ctx.uiWorkspace.openSession(sessionId);
          } catch (error) {
            console.warn('[dsh-ping] 无法打开会话：', error);
          }
          void raiseWindow();
        });

        ctx.effect(() => () => {
          try { source.close(); } catch { /* already closed */ }
        });
      },
    };
  },
});
