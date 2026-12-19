// Node boxes, frame membership, bounds and edge geometry (pure).
import type { BoardNode, EdgeStyle } from '../../bridge/schema';
import type { Box, RegionNode } from '../model';
import { inkBox } from './ink';
import { isKnown } from '../model';
import { mindSize } from '../diagrams/mind';
import { flowGeom } from '../diagrams/flow';
import { seqGeom } from '../diagrams/seq';
import { TODO, todoHeight } from '../diagrams/todo';
import { textBox } from '../nodes/textStyle';

export const BOX: Record<'card' | 'sticky' | 'idea' | 'html', [number, number]> = {
  card: [220, 256], sticky: [190, 150], idea: [240, 96], html: [380, 280],
};
/** Height reserved above frames/regions for their tab (fit & bounds). */
export const TAB_H = 34;

const sizeCache = new WeakMap<object, { w: number; h: number }>();
/** Auto-layout size of a diagram region (cached per immutable node object). */
export function regionSize(n: RegionNode): { w: number; h: number } {
  const hit = sizeCache.get(n);
  if (hit) return hit;
  const s = n.k === 'mind' ? mindSize(n.tree, n.dir) : n.k === 'flow' ? flowGeom(n.flow) : seqGeom(n.seq);
  const r = { w: s.w, h: s.h };
  sizeCache.set(n, r);
  return r;
}

/** Placement of a region's auto-laid-out content inside its (possibly user-resized) box: uniform scale + centring offset. */
export function regionFit(n: RegionNode): { s: number; ox: number; oy: number; cw: number; ch: number; w: number; h: number } {
  const { w: cw, h: ch } = regionSize(n);
  if (!n.w || !n.h) return { s: 1, ox: 0, oy: 0, cw, ch, w: cw, h: ch };
  const s = Math.min(n.w / cw, n.h / ch);
  return { s, ox: (n.w - cw * s) / 2, oy: (n.h - ch * s) / 2, cw, ch, w: n.w, h: n.h };
}

export function boxOf(n: BoardNode): Box | null {
  if (!isKnown(n)) return null;
  switch (n.k) {
    case 'ink': return inkBox(n);
    case 'frame': return { x: n.x, y: n.y, w: n.w, h: n.h };
    case 'text': return { x: n.x, y: n.y, ...textBox(n) };
    case 'card': return { x: n.x, y: n.y, w: n.w || BOX.card[0], h: n.h || BOX.card[1] };
    case 'html': return { x: n.x, y: n.y, w: n.w || BOX.html[0], h: n.h || BOX.html[1] };
    case 'sticky': return { x: n.x, y: n.y, w: n.w || BOX.sticky[0], h: n.h || BOX.sticky[1] };
    case 'idea': return { x: n.x, y: n.y, w: BOX.idea[0], h: BOX.idea[1] };
    case 'shape': return { x: n.x, y: n.y, w: n.w, h: n.h };
    case 'todo': return { x: n.x, y: n.y, w: n.w || TODO.w, h: todoHeight(n.items.length) };
    case 'mind': case 'flow': case 'seq': { const f = regionFit(n); return { x: n.x, y: n.y, w: f.w, h: f.h }; }
  }
  return null;
}

export const inside = (a: Box, b: Box) => a.x >= b.x && a.y >= b.y && a.x + a.w <= b.x + b.w && a.y + a.h <= b.y + b.h;
export const intersects = (a: Box, b: Box) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

// ---------- resizing (spec/v7/06-canvas.md §1.4 调整尺寸) ----------

export type Corner = 'nw' | 'ne' | 'sw' | 'se';
type Resizable = 'frame' | 'html' | 'sticky' | 'card' | 'shape' | 'todo' | 'mind' | 'flow' | 'seq';
/** Minimum (and for to-dos maximum) sizes; to-dos resize in width only (their height follows the item count).
 *  Diagram regions scale their content to fit the resized box (`regionFit`). */
export const RESIZE: Record<Resizable, { min: [number, number]; max?: [number, number]; widthOnly?: boolean }> = {
  frame: { min: [160, 100] },
  html: { min: [240, 160] },
  sticky: { min: [120, 90] },
  card: { min: [160, 140] },
  shape: { min: [48, 32] },
  todo: { min: [TODO.minW, 0], max: [TODO.maxW, 0], widthOnly: true },
  mind: { min: [120, 80] },
  flow: { min: [120, 80] },
  seq: { min: [120, 80] },
};
export const isResizable = (n: BoardNode | undefined): n is BoardNode & { k: Resizable } =>
  !!n && n.k in RESIZE;

/** New box when dragging `corner` of `start` by (dx, dy) world units; the opposite corner stays put. */
export function resizeBox(kind: Resizable, start: Box, corner: Corner, dx: number, dy: number): Box {
  const r = RESIZE[kind];
  const west = corner === 'nw' || corner === 'sw', north = corner === 'nw' || corner === 'ne';
  const clampW = (w: number) => Math.min(r.max?.[0] ?? Infinity, Math.max(r.min[0], w));
  const clampH = (h: number) => Math.max(r.min[1], h);
  const w = Math.round(clampW(start.w + (west ? -dx : dx)));
  const h = r.widthOnly ? start.h : Math.round(clampH(start.h + (north ? -dy : dy)));
  return { x: west ? start.x + start.w - w : start.x, y: north && !r.widthOnly ? start.y + start.h - h : start.y, w, h };
}

// ---------- frame auto-size ----------

/** Space kept between a frame's edge and contents it grew or shrank to fit. */
export const FRAME_PAD = 24;
const area = (b: Box) => b.w * b.h;

/** `f` grown just enough to contain `b` fully, with padding on the sides `b` stuck out of. */
export function growToContain(f: Box, b: Box, pad = FRAME_PAD): Box {
  const x0 = Math.min(f.x, b.x - pad), y0 = Math.min(f.y, b.y - pad);
  const x1 = Math.max(f.x + f.w, b.x + b.w + pad), y1 = Math.max(f.y + f.h, b.y + b.h + pad);
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}

/** The frame a node dropped at its position belongs in: the smallest frame containing its center. */
export function hostFrame(nodes: readonly BoardNode[], n: BoardNode): BoardNode | undefined {
  const b = boxOf(n);
  if (!b || n.k === 'frame') return undefined;
  const cx = b.x + b.w / 2, cy = b.y + b.h / 2;
  let best: BoardNode | undefined, bestArea = Infinity;
  for (const f of nodes) {
    if (f.k !== 'frame') continue;
    const fb = boxOf(f)!;
    if (cx >= fb.x && cx <= fb.x + fb.w && cy >= fb.y && cy <= fb.y + fb.h && area(fb) < bestArea) { best = f; bestArea = area(fb); }
  }
  return best;
}

/** Frame box hugging its members with padding (null when it has none). */
export function fitFrameBox(nodes: readonly BoardNode[], frame: BoardNode, pad = FRAME_PAD): Box | null {
  const b = boundsOf(membersOf(nodes, frame).map(boxOf).filter((x): x is Box => !!x));
  return b && { x: b.x - pad, y: b.y - pad, w: b.w + 2 * pad, h: b.h + 2 * pad };
}

/** Members of a frame: non-frame nodes fully inside it (spec/v7/06-canvas.md §2). */
export function membersOf(nodes: readonly BoardNode[], frame: BoardNode): BoardNode[] {
  const fb = boxOf(frame);
  if (!fb) return [];
  return nodes.filter((n) => n !== frame && n.k !== 'frame' && isKnown(n) && (() => { const b = boxOf(n); return !!b && inside(b, fb); })());
}

export function boundsOf(boxes: Box[]): Box | null {
  if (!boxes.length) return null;
  const x = Math.min(...boxes.map((b) => b.x)), y = Math.min(...boxes.map((b) => b.y));
  return { x, y, w: Math.max(...boxes.map((b) => b.x + b.w)) - x, h: Math.max(...boxes.map((b) => b.y + b.h)) - y };
}

/** Content bounds including tab space on top (prototype `boardBBox`). */
export function boardBounds(nodes: readonly BoardNode[]): Box {
  const b = boundsOf(nodes.map(boxOf).filter((x): x is Box => !!x));
  if (!b) return { x: 0, y: 0, w: 800, h: 500 };
  return { x: b.x, y: b.y - TAB_H, w: b.w, h: b.h + TAB_H };
}

export interface EdgeGeom { d: string; mx: number; my: number; x1: number; y1: number; x2: number; y2: number; horizontal: boolean }

/** Edge between two boxes; picks horizontal or vertical side anchors from relative position (spec §1.5).
 * `style` (Settings › 画板 › 连线样式): bezier curve, orthogonal elbow, or straight segment. */
export function edgeGeom(a: Box, b: Box, style: EdgeStyle = 'curve'): EdgeGeom {
  const ac = { x: a.x + a.w / 2, y: a.y + a.h / 2 }, bc = { x: b.x + b.w / 2, y: b.y + b.h / 2 };
  const dx = bc.x - ac.x, dy = bc.y - ac.y;
  if (Math.abs(dx) / (a.w + b.w) >= Math.abs(dy) / (a.h + b.h)) {
    const s = Math.sign(dx) || 1;
    const x1 = s > 0 ? a.x + a.w : a.x, x2 = s > 0 ? b.x : b.x + b.w;
    const y1 = ac.y, y2 = bc.y, mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
    const k = Math.max(40, Math.abs(x2 - x1) / 2) * s;
    const d = style === 'straight' ? `M${x1} ${y1} L${x2} ${y2}`
      : style === 'elbow' ? `M${x1} ${y1} H${mx} V${y2} H${x2}`
      : `M${x1} ${y1} C ${x1 + k} ${y1}, ${x2 - k} ${y2}, ${x2} ${y2}`;
    return { d, mx, my, x1, y1, x2, y2, horizontal: true };
  }
  const s = Math.sign(dy) || 1;
  const y1 = s > 0 ? a.y + a.h : a.y, y2 = s > 0 ? b.y : b.y + b.h;
  const x1 = ac.x, x2 = bc.x, mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
  const k = Math.max(40, Math.abs(y2 - y1) / 2) * s;
  const d = style === 'straight' ? `M${x1} ${y1} L${x2} ${y2}`
    : style === 'elbow' ? `M${x1} ${y1} V${my} H${x2} V${y2}`
    : `M${x1} ${y1} C ${x1} ${y1 + k}, ${x2} ${y2 - k}, ${x2} ${y2}`;
  return { d, mx, my, x1, y1, x2, y2, horizontal: false };
}
