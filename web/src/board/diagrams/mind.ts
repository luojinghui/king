// Mind map: layout (ported 1:1 from prototype `layoutMind`) and immutable tree edits (spec/v7/07-diagram.md §3).
import type { Accent, MindDir, MindTopic } from '../../bridge/schema';
import { ACCENTS } from '../theme';

export const REGION_PAD = 28;
export const BRANCH_ORDER: Accent[] = ['blue', 'amber', 'green', 'rose', 'violet', 'teal'];
const ROOT_COLOR = 'var(--text)';

/** Approximate text width: CJK = font size, latin = 0.6 em (prototype `textW`). */
export const textW = (t: string, fs: number) => [...t].reduce((a, ch) => a + (ch.charCodeAt(0) > 255 ? fs : fs * 0.6), 0);

export interface MindItem { topic: MindTopic; d: number; x: number; y: number; w: number; h: number; color: string }
export interface MindLayout { items: MindItem[]; edges: [MindItem, MindItem][]; W: number; H: number }

export function topicSize(t: string, d: number) {
  const fs = d === 0 ? 16 : 13;
  const h = d === 0 ? 40 : d === 1 ? 30 : 28;
  const w = Math.max(d === 1 ? 64 : 48, Math.round(textW(t, fs) + (d === 0 ? 34 : 22)));
  return { w, h };
}

const kidsOf = (n: MindTopic) => (n.collapsed ? [] : n.c || []);
const branch = (i: number) => ACCENTS[BRANCH_ORDER[i % BRANCH_ORDER.length]];

export function layoutMind(tree: MindTopic, dir: MindDir): MindLayout {
  const items: MindItem[] = [];
  const maxW: number[] = [];
  const pre = (n: MindTopic, d: number) => { const m = topicSize(n.t, d); maxW[d] = Math.max(maxW[d] || 0, m.w); kidsOf(n).forEach((c) => pre(c, d + 1)); };
  pre(tree, 0);
  if (dir !== 'down') {
    // Right: columns left-aligned per depth, 52 gap; leaves 42 apart; parent centred over its children.
    const colX = [0];
    for (let d = 1; d < maxW.length; d++) colX[d] = colX[d - 1] + maxW[d - 1] + 52;
    let leaf = 0;
    const walk = (n: MindTopic, d: number, color: string | null): number => {
      const m = topicSize(n.t, d);
      const kids = kidsOf(n);
      let cy: number;
      if (kids.length) {
        const ys = kids.map((k, i) => walk(k, d + 1, d === 0 ? branch(i) : color));
        cy = (ys[0] + ys[ys.length - 1]) / 2;
      } else { cy = leaf * 42; leaf++; }
      items.push({ topic: n, d, x: colX[d], y: cy - m.h / 2, w: m.w, h: m.h, color: color || ROOT_COLOR });
      return cy;
    };
    walk(tree, 0, null);
  } else {
    // Down (org chart): 78 per level, 14 between siblings.
    let cur = 0;
    const walk = (n: MindTopic, d: number, color: string | null): number => {
      const m = topicSize(n.t, d);
      const kids = kidsOf(n);
      let cx: number;
      if (kids.length) {
        const xs = kids.map((k, i) => walk(k, d + 1, d === 0 ? branch(i) : color));
        cx = (xs[0] + xs[xs.length - 1]) / 2;
      } else { cx = cur + m.w / 2; cur += m.w + 14; }
      items.push({ topic: n, d, x: cx - m.w / 2, y: d * 78, w: m.w, h: m.h, color: color || ROOT_COLOR });
      return cx;
    };
    walk(tree, 0, null);
  }
  const minX = Math.min(...items.map((i) => i.x)), minY = Math.min(...items.map((i) => i.y));
  items.forEach((i) => { i.x -= minX; i.y -= minY; });
  const W = Math.max(...items.map((i) => i.x + i.w)), H = Math.max(...items.map((i) => i.y + i.h));
  const byT = new Map(items.map((i) => [i.topic, i]));
  const edges: [MindItem, MindItem][] = [];
  items.forEach((p) => kidsOf(p.topic).forEach((c) => edges.push([p, byT.get(c)!])));
  return { items, edges, W, H };
}

/** Bezier from parent to child: right side → left side (right), bottom → top (down). Offsets include region padding. */
export function mindEdgePath(p: MindItem, c: MindItem, dir: MindDir, P = REGION_PAD): string {
  if (dir === 'down') {
    const x1 = p.x + p.w / 2 + P, y1 = p.y + p.h + P, x2 = c.x + c.w / 2 + P, y2 = c.y + P;
    return `M${x1} ${y1} C ${x1} ${y1 + 26}, ${x2} ${y2 - 26}, ${x2} ${y2}`;
  }
  const x1 = p.x + p.w + P, y1 = p.y + p.h / 2 + P, x2 = c.x + P, y2 = c.y + c.h / 2 + P;
  return `M${x1} ${y1} C ${x1 + 26} ${y1}, ${x2 - 26} ${y2}, ${x2} ${y2}`;
}

export interface OutlineRow { topic: MindTopic; d: number; color: string }
export function outlineRows(tree: MindTopic): OutlineRow[] {
  const rows: OutlineRow[] = [];
  const walk = (n: MindTopic, d: number, col: string) => {
    rows.push({ topic: n, d, color: col });
    kidsOf(n).forEach((c, i) => walk(c, d + 1, d === 0 ? branch(i) : col));
  };
  walk(tree, 0, ROOT_COLOR);
  return rows;
}

export function mindSize(tree: MindTopic, dir: MindDir): { w: number; h: number } {
  if (dir === 'outline') return { w: 320, h: outlineRows(tree).length * 28 + 2 * REGION_PAD };
  const L = layoutMind(tree, dir);
  return { w: L.W + 2 * REGION_PAD, h: L.H + 2 * REGION_PAD };
}

// ---------- immutable edits ----------
let seq = 0;
export const topicId = () => `t${Date.now().toString(36)}${(seq++).toString(36)}`;
export const topic = (t: string, c: MindTopic[] = []): MindTopic => ({ id: topicId(), t, c });

export function findTopic(tree: MindTopic, id: string, parent: MindTopic | null = null): { n: MindTopic; parent: MindTopic | null } | null {
  if (tree.id === id) return { n: tree, parent };
  for (const c of tree.c || []) { const r = findTopic(c, id, tree); if (r) return r; }
  return null;
}

/** Return a new tree with `fn` applied to topic `id` (path-copying). */
export function mapTopic(tree: MindTopic, id: string, fn: (n: MindTopic) => MindTopic): MindTopic {
  if (tree.id === id) return fn(tree);
  const c = tree.c || [];
  let changed = false;
  const next = c.map((k) => { const r = mapTopic(k, id, fn); if (r !== k) changed = true; return r; });
  return changed ? { ...tree, c: next } : tree;
}

export const addChild = (tree: MindTopic, id: string, t: MindTopic) => mapTopic(tree, id, (n) => ({ ...n, collapsed: false, c: [...(n.c || []), t] }));

/** Sibling after `id`; on the root, adds a child instead (spec §3.3 ↩). */
export function addSibling(tree: MindTopic, id: string, t: MindTopic): MindTopic {
  const f = findTopic(tree, id);
  if (!f) return tree;
  if (!f.parent) return addChild(tree, id, t);
  return mapTopic(tree, f.parent.id, (p) => { const c = [...(p.c || [])]; c.splice(c.indexOf(f.n) + 1, 0, t); return { ...p, c }; });
}

/** Remove a topic and its subtree (root cannot be removed). Returns new tree and parent id to select. */
export function removeTopic(tree: MindTopic, id: string): { tree: MindTopic; select: string | null } {
  const f = findTopic(tree, id);
  if (!f || !f.parent) return { tree, select: null };
  return { tree: mapTopic(tree, f.parent.id, (p) => ({ ...p, c: (p.c || []).filter((x) => x.id !== id) })), select: f.parent.id };
}

export const renameTopic = (tree: MindTopic, id: string, t: string) => mapTopic(tree, id, (n) => ({ ...n, t }));

/** Arrow-key navigation target (extension): ← parent, → first child, ↑/↓ previous/next sibling. */
export function neighbour(tree: MindTopic, id: string, key: 'ArrowLeft' | 'ArrowRight' | 'ArrowUp' | 'ArrowDown', dir: MindDir): string | null {
  const f = findTopic(tree, id);
  if (!f) return null;
  const down = dir === 'down';
  const toParent = down ? 'ArrowUp' : 'ArrowLeft', toChild = down ? 'ArrowDown' : 'ArrowRight';
  if (key === toParent) return f.parent?.id ?? null;
  if (key === toChild) return f.n.c?.[0]?.id ?? null;
  if (!f.parent) return null;
  const sib = f.parent.c, i = sib.indexOf(f.n);
  const prev = down ? key === 'ArrowLeft' : key === 'ArrowUp';
  return sib[prev ? i - 1 : i + 1]?.id ?? null;
}

export function toMarkdown(tree: MindTopic): string {
  const out: string[] = [`# ${tree.t}`];
  const walk = (n: MindTopic, d: number) => { out.push(`${'  '.repeat(d)}- ${n.t}`); (n.c || []).forEach((c) => walk(c, d + 1)); };
  (tree.c || []).forEach((c) => walk(c, 0));
  return out.join('\n') + '\n';
}

export function countTopics(tree: MindTopic): number { return 1 + (tree.c || []).reduce((a, c) => a + countTopics(c), 0); }

/** True when `id` is `anc` or lies in its subtree. */
export function isWithin(tree: MindTopic, anc: string, id: string): boolean {
  const f = findTopic(tree, anc);
  return !!f && !!findTopic(f.n, id);
}

/**
 * Moves topic `id` (with its subtree) under `parent`, at `index` (default: last). No-op for the root,
 * or when `parent` is inside the moved subtree.
 */
export function moveTopic(tree: MindTopic, id: string, parent: string, index?: number): MindTopic {
  const f = findTopic(tree, id);
  if (!f || !f.parent || isWithin(tree, id, parent)) return tree;
  if (f.parent.id === parent && index === undefined) return tree;
  const without = mapTopic(tree, f.parent.id, (p) => ({ ...p, c: (p.c || []).filter((x) => x.id !== id) }));
  return mapTopic(without, parent, (p) => {
    const c = [...(p.c || [])];
    c.splice(index === undefined ? c.length : Math.max(0, Math.min(index, c.length)), 0, f.n);
    return { ...p, collapsed: false, c };
  });
}

export const toggleCollapse = (tree: MindTopic, id: string) =>
  mapTopic(tree, id, (n) => (n.c?.length ? (n.collapsed ? { id: n.id, t: n.t, c: n.c } : { ...n, collapsed: true }) : n));

/** Topic box in region-local coordinates (including padding), for anchoring chrome. */
export function topicBox(tree: MindTopic, dir: MindDir, id: string): { x: number; y: number; w: number; h: number } | null {
  if (dir === 'outline') {
    const i = outlineRows(tree).findIndex((r) => r.topic.id === id);
    return i < 0 ? null : { x: REGION_PAD, y: REGION_PAD + i * 28, w: 260, h: 28 };
  }
  const it = layoutMind(tree, dir).items.find((x) => x.topic.id === id);
  return it ? { x: it.x + REGION_PAD, y: it.y + REGION_PAD, w: it.w, h: it.h } : null;
}
