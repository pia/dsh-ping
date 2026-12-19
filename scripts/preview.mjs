// Manual preview: plays the chime and shows sample toasts in one stack.
// Usage: node scripts/preview.mjs [title ...]
// Keeps running until every toast is closed, then exits.
import { PopupNotifier } from '../notify.js';

const titles = process.argv.slice(2);
if (titles.length === 0) {
  titles.push('预览 · 对话完成提醒', '预览 · 第二条提醒', '预览 · 第三条提醒');
}

const notifier = new PopupNotifier({ sound: true });
for (const title of titles) notifier.notify(title);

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
