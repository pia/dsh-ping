import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const POPUP_SCRIPT = fileURLToPath(new URL('./popup.ps1', import.meta.url));
const CHIME_FILE = fileURLToPath(new URL('./assets/dingdong.wav', import.meta.url));

/**
 * Whether a committed session event ends a completed turn of a main conversation.
 * Subagent and side sessions stay silent so one user request never fires a storm of toasts.
 */
export function isCompletionEvent(session, event) {
  if (!event || event.type !== 'turn/end') return false;
  if (event.data?.reason?.kind !== 'completed') return false;
  const origin = session?.header?.origin;
  return origin !== 'subagent' && origin !== 'side';
}

/** The conversation title shown on the toast, with a safe fallback. */
export function resolveTitle(ctx, session) {
  let title = '';
  try {
    const service = (typeof ctx.get === 'function' ? ctx.get('sessionTitle') : undefined) ?? ctx.sessionTitle;
    title = service?.get(session)?.title ?? '';
  } catch {
    title = '';
  }
  title = String(title).replace(/\s+/g, ' ').trim();
  return title || '对话已完成';
}

/** One line of the popup host's stdin protocol. */
export function encodePopupLine(title) {
  return JSON.stringify({ title: String(title ?? '') }) + '\n';
}

/**
 * Connection to the long-lived popup host. The first notification starts one
 * PowerShell process; every later notification is a line on its stdin. That
 * single process owns the whole stack, so it can slide the remaining windows
 * down when one of them is closed instead of leaving a gap.
 */
export class PopupNotifier {
  constructor({ sound = true } = {}) {
    this.sound = sound;
    this.child = null;
    this.disposed = false;
  }

  ensureChild() {
    if (this.child && this.child.exitCode === null && !this.child.killed) return this.child;

    const child = spawn('powershell.exe', [
      '-NoLogo', '-NoProfile', '-NonInteractive', '-STA',
      '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
      '-File', POPUP_SCRIPT,
    ], {
      env: {
        ...process.env,
        DSH_PING_CHIME: CHIME_FILE,
        DSH_PING_SOUND: this.sound ? '1' : '0',
      },
      // Observed on Windows: with detached: true the PowerShell/WPF child
      // exits in ~150 ms without showing its window. A normal child stays
      // alive as long as the host keeps its stdin pipe open.
      detached: false,
      stdio: ['pipe', 'ignore', 'ignore'],
      windowsHide: true,
    });

    child.on('error', (error) => {
      if (this.child === child) this.child = null;
      console.warn('[dsh-ping] 弹窗进程启动失败：', error);
    });
    child.on('exit', () => {
      if (this.child === child) this.child = null;
    });
    child.stdin.on('error', () => { /* EPIPE when the popup host is already gone */ });

    // The host process keeps running on its own; the parent must not wait for
    // the popup host to exit after it no longer needs the connection.
    child.unref();

    this.child = child;
    return child;
  }

  notify(title) {
    if (this.disposed) return;
    try {
      this.ensureChild().stdin.write(encodePopupLine(title), 'utf8');
    } catch (error) {
      console.warn('[dsh-ping] 无法发送提醒：', error);
    }
  }

  /** Stop accepting reminders; windows already on screen stay until closed. */
  dispose() {
    this.disposed = true;
    const child = this.child;
    this.child = null;
    if (!child) return;
    try {
      child.stdin.end();
    } catch { /* already closed */ }
  }
}
