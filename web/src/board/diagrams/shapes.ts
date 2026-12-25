// Flowcharts on the infinite canvas are plain shapes + edges inside a frame, so every existing tool
// (in-place text, quick connect, resize, colors, delete) edits them. This module builds such groups:
// the starter template, and conversions from the legacy `flow` region and from mind maps.
import type { Accent, BoardEdge, BoardNode, FlowNode, FlowNodeKind, MindTopic, ShapeKind } from '../../bridge/schema';
import { layoutMind } from './mind';
import { tr } from '../../shared/i18n';

export interface ShapeGroup { nodes: BoardNode[]; edges: BoardEdge[] }
type Id = (p: string) => string;

/** Space between the frame border and its shapes. */
export const GROUP_PAD = 40;

const FLOW_SHAPE: Record<FlowNodeKind, { shape: ShapeKind; color: Accent }> = {
  start: { shape: 'round', color: 'green' },
  end: { shape: 'round', color: 'slate' },
  proc: { shape: 'rect', color: 'blue' },
  dec: { shape: 'diamond', color: 'amber' },
};

interface Spec { key: string; kind: FlowNodeKind; x: number; y: number; w: number; h: number; t: string }

/** Wraps specs (relative coordinates, top-left at 0,0) into a frame at (x, y). */
function group(id: Id, x: number, y: number, title: string, color: Accent, specs: Spec[], links: [string, string, string?][]): ShapeGroup {
  const minX = Math.min(0, ...specs.map((s) => s.x)), minY = Math.min(0, ...specs.map((s) => s.y));
  const W = Math.max(...specs.map((s) => s.x + s.w)) - minX, H = Math.max(...specs.map((s) => s.y + s.h)) - minY;
  const ids = new Map<string, string>();
  const shapes: BoardNode[] = specs.map((s) => {
    const sid = id('s');
    ids.set(s.key, sid);
    const st = FLOW_SHAPE[s.kind];
    return {
      id: sid, k: 'shape', shape: st.shape, color: st.color, t: s.t,
      x: Math.round(x + GROUP_PAD + s.x - minX), y: Math.round(y + GROUP_PAD + s.y - minY), w: Math.round(s.w), h: Math.round(s.h),
    };
  });
  const frame: BoardNode = { id: id('x'), k: 'frame', x: Math.round(x), y: Math.round(y), w: Math.round(W + 2 * GROUP_PAD), h: Math.round(H + 2 * GROUP_PAD), title, color };
  const edges: BoardEdge[] = [];
  for (const [a, b, l] of links) {
    const ia = ids.get(a), ib = ids.get(b);
    if (ia && ib) edges.push({ id: id('e'), a: ia, b: ib, ...(l ? { l } : {}) });
  }
  return { nodes: [frame, ...shapes], edges };
}

/** Starter flowchart: 开始 → 处理 → 判断 →(是) 结束, 判断 →(否) 调整 → back to 处理. */
export function flowTemplate(id: Id, x: number, y: number): ShapeGroup {
  return group(id, x, y, tr('Flowchart', '流程图'), 'rose', [
    { key: 'a', kind: 'start', x: 0, y: 22, w: 120, h: 56, t: tr('Start', '开始') },
    { key: 'b', kind: 'proc', x: 190, y: 18, w: 150, h: 64, t: tr('Step', '处理步骤') },
    { key: 'c', kind: 'dec', x: 410, y: 0, w: 150, h: 100, t: tr('Pass?', '是否通过？') },
    { key: 'd', kind: 'end', x: 630, y: 22, w: 120, h: 56, t: tr('End', '结束') },
    { key: 'e', kind: 'proc', x: 410, y: 180, w: 150, h: 64, t: tr('Adjust', '调整') },
  ], [['a', 'b'], ['b', 'c'], ['c', 'd', tr('Yes', '是')], ['c', 'e', tr('No', '否')], ['e', 'b']]);
}

/** Legacy `flow` region → editable shapes (positions scaled up a little: shapes are larger than flow boxes). */
export function flowToShapes(id: Id, x: number, y: number, title: string, flow: { nodes: FlowNode[]; edges: [string, string, string, string, string?][] }): ShapeGroup {
  const S = 1.25;
  const specs: Spec[] = flow.nodes.map((n) => ({
    key: n.id, kind: n.k, x: n.x * S, y: n.y * S, t: n.t,
    w: Math.max(n.k === 'dec' ? 130 : 110, n.w * 1.1), h: Math.max(n.k === 'dec' ? 90 : 52, n.h * 1.25),
  }));
  return group(id, x, y, title || tr('Flowchart', '流程图'), 'rose', specs, flow.edges.map(([a, , b, , l]) => [a, b, l]));
}

/** Mind map → flowchart shapes, laid out like the right-hand mind layout. */
export function mindToShapes(id: Id, x: number, y: number, title: string, tree: MindTopic): ShapeGroup {
  const L = layoutMind(tree, 'right');
  const keys = new Map<MindTopic, string>();
  const specs: Spec[] = L.items.map((it, i) => {
    keys.set(it.topic, `n${i}`);
    return { key: `n${i}`, kind: it.d === 0 ? 'start' : 'proc', x: it.x * 1.7, y: it.y * 1.9, w: Math.max(110, it.w + 40), h: 52, t: it.topic.t };
  });
  return group(id, x, y, title || tr('Flowchart', '流程图'), 'rose', specs, L.edges.map(([p, c]) => [keys.get(p.topic)!, keys.get(c.topic)!]));
}
