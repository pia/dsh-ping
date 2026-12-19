import { isCompletionEvent, PopupNotifier, resolveTitle } from './notify.js';

/**
 * dsh-ping (Host half): watch committed session events for a completed
 * top-level turn and send the conversation title to the popup host.
 * The title service is looked up at call time (ctx.get), so no static inject
 * wrapper fiber is created around this plugin.
 */
export function apply(ctx, config = {}) {
  const notifier = new PopupNotifier({ sound: config?.sound !== false });

  ctx.effect(() => () => notifier.dispose());

  ctx.on('session/event', (session, event) => {
    if (!isCompletionEvent(session, event)) return;
    notifier.notify(resolveTitle(ctx, session));
  });
}
