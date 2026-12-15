// Legacy `flow` region geometry (read-only rendering; new flowcharts are shapes, see shapes.ts). spec/v7/07-diagram.md §4.
import type { FlowEdge, FlowNode, Side } from '../../bridge/schema';
import { REGION_PAD } from './mind';

export interface FlowData { nodes: FlowNode[]; edges: FlowEdge[] }
export interface FlowEdgeGeom { d: string; label?: string; lx: number; ly: number }

export function sidePoint(n: FlowNode, s: Side, P = REGION_PAD): [number, number] {
  const p: Record<Side, [number, number]> = {
    r: [n.x + n.w, n.y + n.h / 2], l: [n.x, n.y + n.h / 2], t: [n.x + n.w / 2, n.y], b: [n.x + n.w / 2, n.y + n.h],
  };
  return [p[s][0] + P, p[s][1] + P];
}

const horiz = (s: Side) => s === 'l' || s === 'r';

/** Orthogonal route between two anchors (prototype rules). */
export function orthoPath(x1: number, y1: number, as: Side, x2: number, y2: number, bs: Side): string {
  if (horiz(as) && horiz(bs)) { const mx = (x1 + x2) / 2; return `M${x1} ${y1} H${mx} V${y2} H${x2}`; }
  if (!horiz(as) && horiz(bs)) return `M${x1} ${y1} V${y2} H${x2}`;
  if (horiz(as) && !horiz(bs)) return `M${x1} ${y1} H${x2} V${y2}`;
  const my = (y1 + y2) / 2;
  return `M${x1} ${y1} V${my} H${x2} V${y2}`;
}

export function flowGeom(f: FlowData, P = REGION_PAD) {
  const N = new Map(f.nodes.map((n) => [n.id, n]));
  const W = f.nodes.length ? Math.max(...f.nodes.map((n) => n.x + n.w)) : 120;
  const H = f.nodes.length ? Math.max(...f.nodes.map((n) => n.y + n.h)) : 60;
  // Nodes may sit at negative coordinates (e.g. new flow placed at y=-2); shift so everything is inside the padding.
  const minX = f.nodes.length ? Math.min(0, ...f.nodes.map((n) => n.x)) : 0;
  const minY = f.nodes.length ? Math.min(0, ...f.nodes.map((n) => n.y)) : 0;
  const ox = P - minX, oy = P - minY;
  const edges: FlowEdgeGeom[] = [];
  for (const [a, as, b, bs, label] of f.edges) {
    const na = N.get(a), nb = N.get(b);
    if (!na || !nb) continue;
    const [x1, y1] = sidePoint(na, as, 0), [x2, y2] = sidePoint(nb, bs, 0);
    const d = orthoPath(x1 + ox, y1 + oy, as, x2 + ox, y2 + oy, bs);
    edges.push({ d, label, lx: x1 + ox + 8, ly: as === 't' ? y1 + oy - 10 : y1 + oy + 18 });
  }
  return { w: W - minX + 2 * P, h: H - minY + 2 * P, ox, oy, edges };
}
