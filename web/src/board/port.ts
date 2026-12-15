// Thin bridge adapter for the board surface (spec/v7/10-architecture.md §6). Talks to
// `webkit.messageHandlers.king` / `window.king.receive` directly; swap for src/bridge/bridge.ts later.
import type { NativeToWeb, WebToNative } from '../bridge/schema';
import type { BoardExtIn, BoardExtOut } from './model';

export type Incoming = NativeToWeb | BoardExtIn | { v: 1; type: 'reply'; reqId: number; ok: boolean; result?: unknown; error?: string };
export type Outgoing = WebToNative | BoardExtOut;
export interface Transport { postMessage(msg: unknown): unknown }
type Handler = (msg: Incoming) => unknown;

export interface KingGlobal { receive?: (msg: Incoming) => Promise<unknown>; __transport?: Transport }
interface BoardWindow { king?: KingGlobal; webkit?: { messageHandlers?: { king?: Transport } } }
/** Typed view of window without redeclaring globals (src/bridge/bridge.ts owns those). */
export const win = () => window as unknown as BoardWindow;

const thenable = (x: unknown): x is PromiseLike<unknown> => !!x && typeof (x as { then?: unknown }).then === 'function';

let handler: Handler | null = null;
let nextReq = 1;
const waiting = new Map<number, (r: { ok: boolean; result?: unknown; error?: string }) => void>();

export function transport(): Transport | null {
  return win().king?.__transport ?? win().webkit?.messageHandlers?.king ?? null;
}

/** Fire-and-forget message to native. */
export function post(msg: Outgoing): void {
  const t = transport();
  if (!t) return;
  try {
    const r = t.postMessage(msg);
    if (thenable(r)) (r as Promise<unknown>).then(undefined, () => {});
  } catch { /* native not attached */ }
}

/** Request with reply (WKScriptMessageHandlerWithReply promise, or `reply` message with reqId). */
export function request<T>(msg: Outgoing, timeoutMs = 15000): Promise<T> {
  const t = transport();
  if (!t) return Promise.reject(new Error('board: no native transport'));
  const reqId = nextReq++;
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => { waiting.delete(reqId); reject(new Error(`board: ${msg.type} timed out`)); }, timeoutMs);
    let r: unknown;
    try { r = t.postMessage({ ...msg, reqId }); } catch (e) { clearTimeout(timer); reject(e); return; }
    if (thenable(r)) { clearTimeout(timer); Promise.resolve(r).then((v) => resolve(v as T), reject); return; }
    waiting.set(reqId, (rep) => { clearTimeout(timer); rep.ok ? resolve(rep.result as T) : reject(new Error(rep.error || 'error')); });
  });
}

/** Install the native -> web entry point. The handler's return value is the reply. */
export function listen(h: Handler): void {
  handler = h;
  const w = win();
  const king: KingGlobal = (w.king = w.king || {});
  king.receive = async (msg: Incoming) => {
    if (msg && msg.type === 'reply') { const w = waiting.get(msg.reqId); waiting.delete(msg.reqId); w?.(msg); return undefined; }
    const r = handler ? handler(msg) : undefined;
    return thenable(r) ? await r : r;
  };
}

export const log = (level: 'info' | 'warn' | 'error', message: string) => post({ v: 1, type: 'log', level, message });
