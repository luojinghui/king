// Board file validation & migration (spec/v7/09-data.md §4). Unknown node kinds are preserved untouched.
import type { Accent, BoardDocument, BoardEdge, BoardNode, Camera } from '../../bridge/schema';
import { inkStyle, isInkPoint } from '../engine/ink';
import { isKnown } from '../model';
import { fallbackTint } from '../diagrams/seq';

const ACCENT_SET = new Set<Accent>(['blue', 'amber', 'green', 'rose', 'violet', 'teal', 'slate']);

export const CURRENT_VERSION = 1;
export interface ParseResult { doc: BoardDocument; warnings: string[] }

type Raw = Record<string, unknown>;
const isObj = (x: unknown): x is Raw => !!x && typeof x === 'object' && !Array.isArray(x);
const num = (x: unknown, d = 0) => (typeof x === 'number' && Number.isFinite(x) ? x : d);

/** Migrations indexed by source version: migrations[v] upgrades v → v+1. */
const migrations: Record<number, (d: Raw, warn: (s: string) => void) => Raw> = {
  // v0: prototype in-memory shape {nodes, edges:[{a,b,l,d}]} without header/ids.
  0: (d) => ({
    ...d,
    format: 'king.board',
    version: 1,
    kind: d.kind === 'flow' ? 'flow' : 'canvas',
    edges: (Array.isArray(d.edges) ? d.edges : []).map((e: Raw, i: number) => {
      const { d: dash, ...rest } = e;
      return { id: (e.id as string) || `e${i + 1}`, ...rest, ...(dash ? { dash: true } : {}) };
    }),
  }),
};

export function migrate(input: Raw, warn: (s: string) => void = () => {}): Raw {
  let d = input;
  let v = typeof d.version === 'number' ? d.version : d.format === 'king.board' ? 1 : 0;
  if (v > CURRENT_VERSION) warn(`board version ${v} is newer than supported ${CURRENT_VERSION}; reading best-effort`);
  while (v < CURRENT_VERSION) {
    const m = migrations[v];
    if (!m) throw new Error(`no migration from board version ${v}`);
    d = m(d, warn);
    v += 1;
  }
  return d;
}

function normalizeNode(n: unknown, i: number, warn: (s: string) => void, seen: Set<string>): BoardNode | null {
  if (!isObj(n) || typeof n.k !== 'string') { warn(`node #${i} dropped: not an object with k`); return null; }
  let id = typeof n.id === 'string' && n.id ? n.id : `n${i + 1}`;
  if (seen.has(id)) { const nid = `${id}_${i}`; warn(`duplicate node id ${id} → ${nid}`); id = nid; }
  seen.add(id);
  const out = { ...n, id, x: num(n.x), y: num(n.y) } as Raw;
  if (out.k === 'ink') {
    const samples = Array.isArray(n.points) ? n.points : [];
    const points = samples.filter(isInkPoint);
    if (!points.length) {
      warn(`node ${id}: no usable ink points; kept but not rendered`);
      return out as unknown as BoardNode;
    }
    if (points.length !== samples.length) warn(`node ${id}: invalid ink samples skipped`);
    return { ...out, id, k: 'ink', x: num(n.x), y: num(n.y), ...inkStyle(n), points };
  }
  if (!isKnown(out as { k: string })) return out as unknown as BoardNode; // preserved verbatim, not rendered
  switch (out.k) {
    case 'frame': out.w = num(out.w, 440); out.h = num(out.h, 300); out.title = String(out.title ?? ''); out.color = out.color || 'slate'; break;
    case 'idea': out.t = String(out.t ?? ''); break;
    case 'text':
      out.t = String(out.t ?? '');
      if (out.size !== undefined) { const v = Number(out.size); if (Number.isFinite(v)) out.size = Math.min(200, Math.max(8, Math.round(v))); else delete out.size; }
      if (out.bold !== undefined && typeof out.bold !== 'boolean') delete out.bold;
      if (out.color !== undefined && typeof out.color !== 'string') delete out.color;
      break;
    case 'sticky': out.t = String(out.t ?? ''); out.color = out.color || 'yellow'; break;
    case 'shape':
      out.t = String(out.t ?? '');
      out.shape = ['rect', 'round', 'ellipse', 'diamond'].includes(out.shape as string) ? out.shape : 'rect';
      out.w = num(out.w, 160); out.h = num(out.h, 90);
      break;
    case 'card': case 'html': if (!isObj(out.ref)) { warn(`node ${id} dropped: missing ref`); return null; } break;
    case 'mind':
      if (!isObj(out.tree)) { warn(`node ${id} dropped: missing tree`); return null; }
      out.dir = out.dir === 'down' || out.dir === 'outline' ? out.dir : 'right'; out.title = String(out.title ?? '');
      break;
    case 'flow':
      if (!isObj(out.flow)) { warn(`node ${id} dropped: missing flow`); return null; }
      out.flow = { nodes: Array.isArray((out.flow as Raw).nodes) ? (out.flow as Raw).nodes : [], edges: Array.isArray((out.flow as Raw).edges) ? (out.flow as Raw).edges : [] };
      out.title = String(out.title ?? '');
      break;
    case 'todo': {
      out.title = String(out.title ?? '');
      const items = Array.isArray(out.items) ? out.items : [];
      out.items = items.filter(isObj).map((it, j) => ({ id: typeof it.id === 'string' && it.id ? it.id : `t${j + 1}`, t: String(it.t ?? ''), ...(it.done ? { done: true } : {}) }));
      break;
    }
    case 'seq':
      if (!isObj(out.seq)) { warn(`node ${id} dropped: missing seq`); return null; }
    {
      const q = out.seq as Raw;
      const parts = Array.isArray(q.parts) ? q.parts : [];
      // Participant tints: kept parallel to parts; legacy diagrams get a stable set from the node id.
      const stored = Array.isArray(q.colors) ? q.colors : [];
      const colors = parts.map((_, i) => (ACCENT_SET.has(stored[i] as Accent) ? stored[i] as Accent : fallbackTint(id, i)));
      out.seq = { parts, msgs: Array.isArray(q.msgs) ? q.msgs : [], colors };
      out.title = String(out.title ?? '');
      break;
    }
  }
  return out as unknown as BoardNode;
}

export function validate(raw: Raw): ParseResult {
  const warnings: string[] = [];
  const warn = (s: string) => warnings.push(s);
  const d = migrate(raw, warn);
  if (d.format !== 'king.board') warn(`unexpected format ${String(d.format)}`);
  const seen = new Set<string>();
  const nodes = (Array.isArray(d.nodes) ? d.nodes : []).map((n, i) => normalizeNode(n, i, warn, seen)).filter((n): n is BoardNode => !!n);
  const ids = new Set(nodes.map((n) => n.id));
  const eseen = new Set<string>();
  const edges: BoardEdge[] = [];
  (Array.isArray(d.edges) ? d.edges : []).forEach((e: unknown, i: number) => {
    if (!isObj(e) || typeof e.a !== 'string' || typeof e.b !== 'string') { warn(`edge #${i} dropped: malformed`); return; }
    if (!ids.has(e.a) || !ids.has(e.b)) { warn(`edge #${i} dropped: dangling ${e.a}→${e.b}`); return; }
    let id = typeof e.id === 'string' && e.id ? e.id : `e${i + 1}`;
    while (eseen.has(id)) id += '_';
    eseen.add(id);
    const edge: BoardEdge = { id, a: e.a, b: e.b };
    if (typeof e.l === 'string' && e.l) edge.l = e.l;
    if (e.dash) edge.dash = true;
    edges.push(edge);
  });
  const cam = isObj(d.camera) ? { x: num(d.camera.x), y: num(d.camera.y), z: num(d.camera.z, 1) } as Camera : undefined;
  const doc: BoardDocument = { format: 'king.board', version: 1, kind: d.kind === 'flow' ? 'flow' : 'canvas', nodes, edges };
  if (cam) doc.camera = cam;
  return { doc, warnings };
}

export function parseBoard(text: string, fallbackKind: 'canvas' | 'flow' = 'canvas'): ParseResult {
  if (!text || !text.trim()) return { doc: { format: 'king.board', version: 1, kind: fallbackKind, nodes: [], edges: [] }, warnings: [] };
  const raw = JSON.parse(text) as unknown;
  if (!isObj(raw)) throw new Error('board: root is not an object');
  if (raw.kind === undefined) raw.kind = fallbackKind;
  return validate(raw);
}

export const serializeBoard = (doc: BoardDocument) => JSON.stringify(doc, null, 2) + '\n';
