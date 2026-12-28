import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const POPUP_SCRIPT = fileURLToPath(new URL('./popup.ps1', import.meta.url));
const CHIME_FILE = fileURLToPath(new URL('./assets/chime.wav', import.meta.url));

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

/** Normalize a project directory for case-insensitive Windows path comparison. */
export function normalizeProjectPath(value) {
  return String(value ?? '')
    .trim()
    .replace(/\\/g, '/')
    .replace(/\/+$/, '')
    .toLowerCase();
}

/**
 * Identity of the project that owns a session. A session can run many turns,
 * and one project can have several conversations; both share the same cwd.
 * Sessions without a working directory fall back to their conversation id.
 */
export function projectKey(session) {
  const cwd = normalizeProjectPath(session?.header?.cwd);
  if (cwd) return cwd;
  const id = String(session?.id ?? '').trim();
  return id ? `session:${id}` : '';
}

/** Whether a completed session is the one currently on screen and focused. */
export function isSessionBeingViewed(viewingSessionId, session) {
  const viewing = String(viewingSessionId ?? '').trim();
  return viewing !== '' && viewing === String(session?.id ?? '').trim();
}

/**
 * Parse the client's viewing update. Returns null for malformed input; an
 * empty sessionId is valid and means the renderer no longer shows a session.
 */
export function parseViewingRequest(body) {
  try {
    const payload = JSON.parse(String(body ?? ''));
    if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return null;
    if (typeof payload.sessionId !== 'string') return null;
    const sessionId = payload.sessionId.trim();
    if (sessionId.length > 512) return null;
    return { sessionId };
  } catch {
    return null;
  }
}

/**
 * One line of the popup host's stdin protocol.
 * Accepts a bare title or an object `{ title, id, project }` where `id` is the
 * session id and `project` is the dedupe key for the owning project.
 */
export function encodePopupLine(input) {
  const payload = typeof input === 'string'
    ? { title: input }
    : {
        title: String(input?.title ?? ''),
        ...(input?.id ? { id: String(input.id) } : {}),
        ...(input?.project ? { project: String(input.project) } : {}),
      };
  return JSON.stringify(payload) + '\n';
}

/** One line telling the popup host to dismiss reminders for a viewed session. */
export function encodeDismissLine(sessionId) {
  const id = String(sessionId ?? '').trim();
  return id ? JSON.stringify({ action: 'dismiss', sessionId: id }) + '\n' : '';
}

/**
 * Connection to the long-lived popup host. The first notification starts one
 * PowerShell process; every later notification is a line on its stdin. That
 * single process owns the whole stack, so it can slide the remaining windows
 * down when one of them is closed instead of leaving a gap.
 *
 * The host writes `{"action":"open","sessionId":"..."}` on stdout when the
 * user clicks 查看; `onOpen` receives that session id.
 */
export class PopupNotifier {
  constructor({ sound = true, onOpen } = {}) {
    this.sound = sound;
    this.onOpen = typeof onOpen === 'function' ? onOpen : null;
    this.child = null;
    this.disposed = false;
    this._outBuffer = '';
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
        DSH_PING_APP_PATH: process.execPath,
      },
      // Observed on Windows: with detached: true the PowerShell/WPF child
      // exits in ~150 ms without showing its window. A normal child stays
      // alive as long as the host keeps its stdin pipe open.
      detached: false,
      stdio: ['pipe', 'pipe', 'ignore'],
      windowsHide: true,
    });

    child.stdout.setEncoding('utf8');
    child.stdout.on('data', (chunk) => {
      this._outBuffer += chunk;
      let newline;
      while ((newline = this._outBuffer.indexOf('\n')) !== -1) {
        const line = this._outBuffer.slice(0, newline).trim();
        this._outBuffer = this._outBuffer.slice(newline + 1);
        if (line) this._handleOutput(line);
      }
    });

    child.on('error', (error) => {
      if (this.child === child) this.child = null;
      console.warn('[dsh-ping] 弹窗进程启动失败：', error);
    });
    child.on('exit', () => {
      if (this.child === child) {
        this.child = null;
        this._outBuffer = '';
      }
    });
    child.stdin.on('error', () => { /* EPIPE when the popup host is already gone */ });

    // The host process keeps running on its own; the parent must not wait for
    // the popup host to exit after it no longer needs the connection.
    child.unref();

    this.child = child;
    return child;
  }

  _handleOutput(line) {
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      return;
    }
    if (message?.action === 'open' && typeof message.sessionId === 'string' && message.sessionId) {
      try {
        this.onOpen?.(message.sessionId);
      } catch (error) {
        console.warn('[dsh-ping] 打开会话失败：', error);
      }
    }
  }

  notify(input) {
    if (this.disposed) return;
    try {
      this.ensureChild().stdin.write(encodePopupLine(input), 'utf8');
    } catch (error) {
      console.warn('[dsh-ping] 无法发送提醒：', error);
    }
  }

  /** Dismiss visible or queued reminders for a session the user entered. */
  dismiss(sessionId) {
    if (this.disposed) return;
    const line = encodeDismissLine(sessionId);
    const child = this.child;
    if (!line || !child || child.exitCode !== null || child.killed) return;
    try {
      child.stdin.write(line, 'utf8');
    } catch { /* popup host already gone */ }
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
