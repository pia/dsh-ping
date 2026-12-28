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
    const VIEWING_PATH = '/__dsh-ping/viewing';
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

    async function reportViewing(sessionId) {
      try {
        await fetch(VIEWING_PATH, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ sessionId: sessionId || '' }),
          keepalive: true,
        });
      } catch { /* the reminder popup is best-effort */ }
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

        // The workspace service keeps the selected conversation in its
        // persisted selection store. Read it at runtime because the public
        // UiWorkspace interface only exposes navigation actions.
        const selection = ctx.uiWorkspace?.selection;
        const doc = globalThis.document;
        const win = globalThis.window;
        let focused = doc?.visibilityState !== 'hidden'
          && (typeof doc?.hasFocus !== 'function' || doc.hasFocus());
        let lastReported = undefined;

        const readSelected = () => {
          try {
            const snapshot = selection?.getSnapshot?.();
            return typeof snapshot === 'string'
              ? snapshot
              : String(snapshot?.sessionId ?? '');
          } catch {
            return '';
          }
        };

        const report = () => {
          const sessionId = focused ? readSelected() : '';
          if (sessionId === lastReported) return;
          lastReported = sessionId;
          void reportViewing(sessionId);
        };

        let stopSelection = null;
        if (selection && typeof selection.getSnapshot === 'function' && typeof selection.subscribe === 'function') {
          try {
            const stop = selection.subscribe(report);
            if (typeof stop === 'function') stopSelection = stop;
          } catch { /* fall back to focus/visibility updates only */ }
        }

        const onFocus = () => {
          focused = doc?.visibilityState !== 'hidden'
            && (typeof doc?.hasFocus !== 'function' || doc.hasFocus());
          report();
        };
        const onBlur = () => { focused = false; report(); };
        const onVisibility = () => {
          focused = doc?.visibilityState !== 'hidden'
            && (typeof doc?.hasFocus !== 'function' || doc.hasFocus());
          report();
        };

        if (win && typeof win.addEventListener === 'function') {
          win.addEventListener('focus', onFocus);
          win.addEventListener('blur', onBlur);
        }
        if (doc && typeof doc.addEventListener === 'function') {
          doc.addEventListener('visibilitychange', onVisibility);
        }
        report();

        ctx.effect(() => () => {
          try { source.close(); } catch { /* already closed */ }
          try { stopSelection?.(); } catch { /* already gone */ }
          if (win && typeof win.removeEventListener === 'function') {
            win.removeEventListener('focus', onFocus);
            win.removeEventListener('blur', onBlur);
          }
          if (doc && typeof doc.removeEventListener === 'function') {
            doc.removeEventListener('visibilitychange', onVisibility);
          }
        });
      },
    };
  },
});
