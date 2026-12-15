// Sequence diagram geometry: participants, lifelines, messages, returns, self-calls, activation bars.
// spec/v7/07-diagram.md §5. Constants from the prototype.
import type { Accent, SeqMsg } from '../../bridge/schema';
import { REGION_PAD } from './mind';

export const SEQ = { colW: 150, bw: 110, bh: 32, y0: 88, step: 40, selfExtra: 16 } as const;
/** `colors[i]` tints participant `i` (kept parallel to `parts`; absent on legacy diagrams). */
export interface SeqData { parts: string[]; msgs: SeqMsg[]; colors?: Accent[] }
export interface SeqRow { m: SeqMsg; y: number; n: number }
export interface Activation { part: number; y: number; h: number }

export const partX = (i: number, P = REGION_PAD) => P + i * SEQ.colW + SEQ.bw / 2;

export function seqRows(q: SeqData): { rows: SeqRow[]; bottom: number } {
  let y: number = SEQ.y0;
  const rows = q.msgs.map((m, i) => { const r = { m, y, n: i + 1 }; y += m[0] === m[1] ? SEQ.step + SEQ.selfExtra : SEQ.step; return r; });
  return { rows, bottom: y + 10 };
}

/**
 * Activation bars: a call a→b opens an activation on b; the matching return b→a closes it.
 * A bar is drawn only when the participant does nested work (at least one message between open and close),
 * which matches the prototype (a leaf that only replies gets no bar).
 */
export function activations(q: SeqData, rows: SeqRow[]): Activation[] {
  const open = new Map<number, number[]>();
  const spans: [number, number, number][] = [];
  q.msgs.forEach(([a, b, , ret], i) => {
    if (a === b) return;
    if (!ret) { (open.get(b) ?? open.set(b, []).get(b)!).push(i); return; }
    const st = open.get(a);
    if (st && st.length) spans.push([a, st.pop()!, i]);
  });
  for (const [p, st] of open) for (const s of st) spans.push([p, s, q.msgs.length - 1]);
  return spans
    .filter(([, s, e]) => e - s >= 2)
    .map(([part, s, e]) => ({ part, y: rows[s].y - 8, h: rows[e].y - rows[s].y + 16 }));
}

export function seqGeom(q: SeqData, P = REGION_PAD) {
  const { rows, bottom } = seqRows(q);
  const w = P * 2 + Math.max(0, q.parts.length - 1) * SEQ.colW + SEQ.bw;
  return { w, h: bottom + P, lifelineEnd: bottom, rows, acts: activations(q, rows) };
}

/** Light participant tints (slate is left for the user to pick explicitly). */
export const SEQ_TINTS: readonly Accent[] = ['blue', 'amber', 'green', 'rose', 'violet', 'teal'];

/** Random tint that differs from the given neighbours. */
export function randomTint(avoid: (Accent | undefined)[] = [], rnd = Math.random): Accent {
  const pool = SEQ_TINTS.filter((c) => !avoid.includes(c));
  const from = pool.length ? pool : SEQ_TINTS;
  return from[Math.floor(rnd() * from.length) % from.length];
}

/** `n` random tints, neighbours always different (a fresh diagram's 「随机一组浅色」). */
export function randomTints(n: number, rnd = Math.random): Accent[] {
  const out: Accent[] = [];
  for (let i = 0; i < n; i++) out.push(randomTint(out.slice(-2), rnd));
  return out;
}

/** Stable tint for a participant without a stored color: hash of the diagram id, then cycles the palette. */
export function fallbackTint(seed: string, i: number): Accent {
  let h = 2166136261;
  for (let j = 0; j < seed.length; j++) h = Math.imul(h ^ seed.charCodeAt(j), 16777619);
  return SEQ_TINTS[((h >>> 0) + i) % SEQ_TINTS.length];
}

export const partTint = (q: SeqData, i: number, seed: string): Accent => q.colors?.[i] ?? fallbackTint(seed, i);

/** Colors array filled to `parts.length` (stored colors kept, gaps get the stable fallback). */
export const fillTints = (q: SeqData, seed: string): Accent[] => q.parts.map((_, i) => partTint(q, i, seed));
