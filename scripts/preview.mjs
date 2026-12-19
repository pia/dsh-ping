// Manual preview: plays the chime and shows sample toasts in one stack.
// Usage: node scripts/preview.mjs [title ...]
// Keeps running until every toast is closed, then exits.
// Clicking 查看 prints the session id this toast would open in the real plugin
// and closes that toast (the ones above it slide down).
import { PopupNotifier } from '../notify.js';

const titles = process.argv.slice(2);
if (titles.length === 0) {
  titles.push('预览 · 对话完成提醒', '预览 · 第二条提醒', '预览 · 第三条提醒');
}

const notifier = new PopupNotifier({
  sound: true,
  onOpen: (sessionId) => {
    console.log(`[preview] 查看 → 请求打开会话 ${sessionId}（在真实 DSH 中会切到该对话，并关闭这条提醒）`);
  },
});

titles.forEach((title, index) => notifier.notify({ title, id: `preview-session-${index + 1}` }));

// Close stdin after a moment; the popup host exits once the last toast is closed.
setTimeout(() => notifier.dispose(), 800);

// Stay alive until the popup host exits (a console parent exiting would take
// its child with it, so the preview waits for the user to close the toasts).
const keepAlive = setInterval(() => {}, 1 << 30);
const child = notifier.child;
if (child) {
  child.once('exit', () => {
    clearInterval(keepAlive);
    process.exit(0);
  });
}
