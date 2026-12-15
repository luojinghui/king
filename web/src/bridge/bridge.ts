// Bridge runtime shared by all web surfaces. See PROTOCOL.md.
//
// web -> native: `webkit.messageHandlers.king.postMessage(msg)`. Under WKScriptMessageHandlerWithReply
// that call returns a Promise with the native reply. If the transport does not return a thenable
// (plain WKScriptMessageHandler, tests), `request` falls back to id correlation: the message carries
// `reqId` and native answers later with `window.king.receive({ v:1, type:'reply', reqId, ok, result | error })`.
//
// native -> web: `window.king.receive(msg)`; the return value (or Promise) is the reply for request-style
// messages (`find.run`, `doc.requestText`).
import { BRIDGE_VERSION, type NativeToWeb, type WebToNative } from './schema';
import type { EditorNativeToWeb, ReplyMessage } from './ext';

export interface Transport { postMessage(msg: unknown): unknown }
export type IncomingMessage = NativeToWeb | EditorNativeToWeb;
/** Return a value (or Promise) to reply to a request-style message, `undefined` to pass. */
export type MessageHandler = (msg: IncomingMessage) => unknown;

export interface BridgeOptions { timeoutMs?: number }

export interface Bridge {
  post(msg: WebToNative): void;
  request<T>(msg: WebToNative): Promise<T>;
  onMessage(handler: MessageHandler): () => void;
  receive(msg: IncomingMessage | ReplyMessage): Promise<unknown>;
  /** Number of id-correlated requests still waiting (for tests/diagnostics). */
  pending(): number;
}

const isThenable = (x: unknown): x is PromiseLike<unknown> =>
  !!x && (typeof x === 'object' || typeof x === 'function') && typeof (x as { then?: unknown }).then === 'function';

export function createBridge(getTransport: () => Transport | null | undefined, opts: BridgeOptions = {}): Bridge {
  const timeoutMs = opts.timeoutMs ?? 30_000;
  const handlers: MessageHandler[] = [];
  const queue: { msg: IncomingMessage; resolve: (v: unknown) => void; reject: (e: unknown) => void }[] = [];
  const waiting = new Map<number, { resolve: (v: unknown) => void; reject: (e: unknown) => void; timer: ReturnType<typeof setTimeout> }>();
  let nextId = 1;

  const send = (msg: unknown): unknown => {
    const t = getTransport();
    if (!t) return undefined;
    try { return t.postMessage(msg); } catch (e) { return Promise.reject(e); }
  };

  async function dispatch(msg: IncomingMessage): Promise<unknown> {
    for (const h of handlers.slice()) {
      const r = h(msg);
      const v = isThenable(r) ? await r : r;
      if (v !== undefined) return v;
    }
    return undefined;
  }

  return {
    post(msg) {
      const r = send(msg);
      // Swallow transport rejections for fire-and-forget posts.
      if (isThenable(r)) (r as Promise<unknown>).then(undefined, () => {});
    },
    request<T>(msg: WebToNative): Promise<T> {
      const reqId = nextId++;
      return new Promise<T>((resolve, reject) => {
        const timer = setTimeout(() => {
          waiting.delete(reqId);
          reject(new Error(`bridge: ${msg.type} timed out`));
        }, timeoutMs);
        waiting.set(reqId, { resolve: resolve as (v: unknown) => void, reject, timer });
        const r = send({ ...msg, reqId });
        if (r === undefined && !getTransport()) {
          clearTimeout(timer); waiting.delete(reqId);
          reject(new Error('bridge: no native transport'));
        } else if (isThenable(r)) {
          // Native replied through WKScriptMessageHandlerWithReply.
          clearTimeout(timer); waiting.delete(reqId);
          Promise.resolve(r).then(resolve as (v: unknown) => void, reject);
        }
        // Otherwise wait for a `reply` message carrying reqId.
      });
    },
    onMessage(handler) {
      handlers.push(handler);
      if (handlers.length === 1 && queue.length) {
        for (const q of queue.splice(0)) dispatch(q.msg).then(q.resolve, q.reject);
      }
      return () => { const i = handlers.indexOf(handler); if (i >= 0) handlers.splice(i, 1); };
    },
    receive(msg) {
      if (!msg || typeof msg !== 'object') return Promise.resolve(undefined);
      if (msg.type === 'reply') {
        const w = waiting.get(msg.reqId);
        if (w) {
          clearTimeout(w.timer); waiting.delete(msg.reqId);
          if (msg.ok) w.resolve(msg.result); else w.reject(new Error(msg.error || 'bridge: request failed'));
        }
        return Promise.resolve(undefined);
      }
      if (!handlers.length) {
        // Surface not wired yet: hold the message (and its reply) until a handler registers.
        return new Promise((resolve, reject) => queue.push({ msg, resolve, reject }));
      }
      return dispatch(msg);
    },
    pending: () => waiting.size,
  };
}

// ---------- page singleton ----------

/** Page globals used by the bridge. Accessed through a cast (not `declare global`) so surfaces with
 *  their own Window augmentations (board/port.ts) can share one TypeScript program. */
export interface KingWindowGlobals {
  king?: { version?: number; surface?: string; receive?: (msg: IncomingMessage | ReplyMessage) => Promise<unknown> };
  webkit?: { messageHandlers?: Record<string, Transport | undefined> };
  kingMock?: unknown;
}
export const kingWindow = (): KingWindowGlobals => window as unknown as KingWindowGlobals;

const nativeTransport = (): Transport | null =>
  (typeof window !== 'undefined' && kingWindow().webkit?.messageHandlers?.king) || null;

let singleton: Bridge | null = null;
export function bridge(): Bridge {
  if (!singleton) singleton = createBridge(nativeTransport);
  return singleton;
}

/** Installs `window.king.receive`. Call once per page before posting `ready`. */
export function installBridge(surface: string): Bridge {
  const b = bridge();
  kingWindow().king = { version: BRIDGE_VERSION, surface, receive: (msg) => b.receive(msg) };
  return b;
}

export const hasNativeBridge = (): boolean => !!nativeTransport();
export const post = (msg: WebToNative): void => bridge().post(msg);
export const request = <T>(msg: WebToNative): Promise<T> => bridge().request<T>(msg);
export const onMessage = (h: MessageHandler): (() => void) => bridge().onMessage(h);
export const log = (level: 'info' | 'warn' | 'error', message: string): void =>
  post({ v: 1, type: 'log', level, message });
