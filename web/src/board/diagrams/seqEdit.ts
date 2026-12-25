// Immutable sequence diagram edits (participants and messages). Messages reference participants by index,
// so participant moves/removals rewrite those indices.
import type { Accent, SeqMsg } from '../../bridge/schema';
import { partX, randomTint, SEQ, seqRows, type SeqData } from './seq';
import { REGION_PAD } from './mind';
import { tr } from '../../shared/i18n';

/** Selected / edited element of a sequence diagram: participant or message index. */
export type SeqPart = { kind: 'p' | 'm'; i: number };
export const seqKey = (p: SeqPart) => `${p.kind}${p.i}`;
export function parseSeqKey(k: string | null | undefined): SeqPart | null {
  const m = /^([pm])(\d+)$/.exec(k ?? '');
  return m ? { kind: m[1] as 'p' | 'm', i: +m[2] } : null;
}

const msg = (a: number, b: number, t: string, ret?: boolean): SeqMsg => (ret ? [a, b, t, true] : [a, b, t]);

/** Inserts a participant; when the diagram stores colors the new one gets `color` (default: random, unlike its neighbours). */
export function addPart(q: SeqData, name: string, at = q.parts.length, color?: Accent): SeqData {
  const i = Math.max(0, Math.min(at, q.parts.length));
  const parts = [...q.parts.slice(0, i), name, ...q.parts.slice(i)];
  const shift = (p: number) => (p >= i ? p + 1 : p);
  const out: SeqData = { parts, msgs: q.msgs.map(([a, b, t, r]) => msg(shift(a), shift(b), t, r)) };
  if (q.colors) {
    const c = color ?? randomTint([q.colors[i - 1], q.colors[i]]);
    out.colors = [...q.colors.slice(0, i), c, ...q.colors.slice(i)];
  }
  return out;
}

/** Removes a participant and every message to or from it. */
export function removePart(q: SeqData, i: number): SeqData {
  if (i < 0 || i >= q.parts.length) return q;
  const shift = (p: number) => (p > i ? p - 1 : p);
  const out: SeqData = {
    parts: q.parts.filter((_, j) => j !== i),
    msgs: q.msgs.filter(([a, b]) => a !== i && b !== i).map(([a, b, t, r]) => msg(shift(a), shift(b), t, r)),
  };
  if (q.colors) out.colors = q.colors.filter((_, j) => j !== i);
  return out;
}

export function renamePart(q: SeqData, i: number, name: string): SeqData {
  if (q.parts[i] === undefined || q.parts[i] === name) return q;
  return { ...q, parts: q.parts.map((p, j) => (j === i ? name : p)) };
}

/** Swaps participant `i` with its neighbour (`d` = -1 left, 1 right). */
export function movePart(q: SeqData, i: number, d: -1 | 1): SeqData {
  const j = i + d;
  if (i < 0 || j < 0 || i >= q.parts.length || j >= q.parts.length) return q;
  const parts = [...q.parts];
  [parts[i], parts[j]] = [parts[j], parts[i]];
  const sw = (p: number) => (p === i ? j : p === j ? i : p);
  const out: SeqData = { parts, msgs: q.msgs.map(([a, b, t, r]) => msg(sw(a), sw(b), t, r)) };
  if (q.colors) { const colors = [...q.colors]; [colors[i], colors[j]] = [colors[j], colors[i]]; out.colors = colors; }
  return out;
}

/** Sets participant `i`'s color (missing entries are filled from `fill` so indices stay aligned). */
export function colorPart(q: SeqData, i: number, color: Accent, fill: Accent[]): SeqData {
  if (q.parts[i] === undefined || q.colors?.[i] === color) return q;
  const colors = q.parts.map((_, j) => (j === i ? color : q.colors?.[j] ?? fill[j]));
  return { ...q, colors };
}

/** Inserts a message at index `at` (default: end). */
export function addMsg(q: SeqData, m: SeqMsg, at = q.msgs.length): SeqData {
  const i = Math.max(0, Math.min(at, q.msgs.length));
  return { ...q, msgs: [...q.msgs.slice(0, i), m, ...q.msgs.slice(i)] };
}

export function removeMsg(q: SeqData, i: number): SeqData {
  if (i < 0 || i >= q.msgs.length) return q;
  return { ...q, msgs: q.msgs.filter((_, j) => j !== i) };
}

export function patchMsg(q: SeqData, i: number, p: Partial<{ a: number; b: number; t: string; ret: boolean }>): SeqData {
  const cur = q.msgs[i];
  if (!cur) return q;
  const [a, b, t, r] = cur;
  const next = msg(p.a ?? a, p.b ?? b, p.t ?? t, p.ret ?? r);
  return { ...q, msgs: q.msgs.map((m, j) => (j === i ? next : m)) };
}

export function moveMsg(q: SeqData, i: number, d: -1 | 1): SeqData {
  const j = i + d;
  if (i < 0 || j < 0 || i >= q.msgs.length || j >= q.msgs.length) return q;
  const msgs = [...q.msgs];
  [msgs[i], msgs[j]] = [msgs[j], msgs[i]];
  return { ...q, msgs };
}

/**
 * Message added by 「+ 消息」: after the selected message (continuing from its target), or from the
 * selected participant to its neighbour, or between the first two participants.
 */
export function nextMsg(q: SeqData, sel: SeqPart | null): { m: SeqMsg; at: number } {
  const n = q.parts.length;
  const other = (p: number) => (n < 2 ? p : p + 1 < n ? p + 1 : p - 1);
  if (sel?.kind === 'm' && q.msgs[sel.i]) {
    const [, b] = q.msgs[sel.i];
    return { m: [b, other(b), tr('Message', '消息')], at: sel.i + 1 };
  }
  const a = sel?.kind === 'p' && sel.i < n ? sel.i : 0;
  return { m: [a, other(a), tr('Message', '消息')], at: q.msgs.length };
}

/** Message index a new message dropped at region-local `y` is inserted at (before the first row below y). */
export function rowIndexAt(q: SeqData, y: number): number {
  const { rows } = seqRows(q);
  const i = rows.findIndex((r) => r.y > y);
  return i < 0 ? q.msgs.length : i;
}

/** Participant whose lifeline is nearest region-local `x` (within half a column), else null. */
export function partAt(q: SeqData, x: number): number | null {
  let best: number | null = null, bd = SEQ.colW / 2;
  q.parts.forEach((_, i) => { const d = Math.abs(partX(i) - x); if (d < bd) { bd = d; best = i; } });
  return best;
}

/** Region-local box of a participant or message row (anchors the selection toolbar). */
export function seqBox(q: SeqData, sel: SeqPart): { x: number; y: number; w: number; h: number } | null {
  if (sel.kind === 'p') return sel.i < q.parts.length ? { x: partX(sel.i) - SEQ.bw / 2, y: REGION_PAD, w: SEQ.bw, h: SEQ.bh } : null;
  const r = seqRows(q).rows[sel.i];
  if (!r) return null;
  const [a, b] = r.m;
  const x1 = Math.min(partX(a), partX(b)), x2 = Math.max(partX(a), partX(b)) + (a === b ? 40 : 0);
  return { x: x1, y: r.y - 22, w: x2 - x1, h: 30 };
}
