// Ink lives in world coordinates. Moving a stroke changes only its origin.
import type { InkColor, InkNode, InkPoint, InkStyle } from '../../bridge/schema';
import type { Box, Pt } from '../model';
import { tr } from '../../shared/i18n';

export const PENS = {
  pen: { label: tr('Pen', '钢笔'), widths: [2, 4, 6, 10], color: 'blue', width: 4, opacity: 1 },
  marker: { label: tr('Marker', '荧光笔'), widths: [8, 14, 20, 28], color: 'yellow', width: 20, opacity: .4 },
} as const;

export const INKS: Record<InkColor, [string, string]> = {
  ink: [tr('Ink', '墨色'), 'var(--text)'], blue: [tr('Blue', '蓝色'), '#366bfa'], violet: [tr('Violet', '紫色'), '#9054ed'], green: [tr('Green', '绿色'), '#12a779'],
  red: [tr('Red', '红色'), '#f24f50'], orange: [tr('Orange', '橙色'), '#ff922f'], yellow: [tr('Yellow', '黄色'), '#ffce35'], pink: [tr('Pink', '粉色'), '#ed6baa'],
};
export const inkColors = Object.keys(INKS) as InkColor[];
export function inkStyle(raw: Record<string, unknown>): InkStyle {
  const brush = raw.brush === 'marker' ? 'marker' : 'pen';
  const defaults = PENS[brush];
  const color = inkColors.find((c) => c === raw.color) ?? defaults.color;
  const width = defaults.widths.find((w) => w === raw.width) ?? defaults.width;
  const opacity = typeof raw.opacity === 'number' && raw.opacity >= .1 && raw.opacity <= 1 ? raw.opacity : defaults.opacity;
  return { brush, color, width, opacity };
}

export const isInkPoint = (p: unknown): p is InkPoint =>
  Array.isArray(p) && p.length === 2 && Number.isFinite(p[0]) && Number.isFinite(p[1]);

// Keep bounds and path across camera, selection and origin changes.
const cache = new WeakMap<InkPoint[], { box: Box; d: string }>();
export function inkGeometry(points: InkPoint[]) {
  const prev = cache.get(points);
  if (prev) return prev;
  let [l, t] = points[0], r = l, b = t;
  for (const [x, y] of points) {
    l = Math.min(l, x); t = Math.min(t, y); r = Math.max(r, x); b = Math.max(b, y);
  }
  // SVG round line caps also paint a zero-length segment (a tap).
  const d = 'M' + points.join(' ') + (points.length === 1 ? 'l0 0' : '');
  const geom = { box: { x: l, y: t, w: r - l, h: b - t }, d };
  cache.set(points, geom);
  return geom;
}

export function inkBox(n: InkNode): Box {
  const b = inkGeometry(n.points).box, r = n.width / 2;
  return { x: n.x + b.x - r, y: n.y + b.y - r, w: b.w + n.width, h: b.h + n.width };
}

function distance2([x, y]: InkPoint, [ax, ay]: InkPoint, [bx, by]: InkPoint) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy || 1)));
  return (x - ax - t * dx) ** 2 + (y - ay - t * dy) ** 2;
}

function side(a: InkPoint, b: InkPoint, p: InkPoint) {
  return (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]);
}

/** Swept disk vs polyline, including fast crossings between successive pointer events. */
export function erases(n: InkNode, from: Pt, to: Pt, radius: number): boolean {
  const box = inkBox(n);
  if (Math.max(from.x, to.x) + radius < box.x || Math.min(from.x, to.x) - radius > box.x + box.w ||
      Math.max(from.y, to.y) + radius < box.y || Math.min(from.y, to.y) - radius > box.y + box.h) return false;
  const a: InkPoint = [from.x - n.x, from.y - n.y], b: InkPoint = [to.x - n.x, to.y - n.y];
  const limit = (radius + n.width / 2) ** 2;
  let c = n.points[0];
  for (const d of n.points) {
    if ((side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0) ||
        distance2(d, a, b) <= limit || distance2(a, c, d) <= limit || distance2(b, c, d) <= limit) return true;
    c = d;
  }
  return false;
}

/** Lightly smooth mouse jitter, keeping endpoints and sharp turns. Drop redundant samples
 * with a screen-space error bound (iterative Douglas–Peucker, no recursive stack). */
export function finishPoints(samples: InkPoint[], z: number): InkPoint[] {
  if (samples.length <= 2) return samples;
  const pts = samples.map((p, i): InkPoint => {
    const a = samples[i - 1], b = samples[i + 1];
    if (!a || !b) return p;
    // Avoid shifting corners when the pointer accelerates between samples.
    const dx = p[0] - a[0], dy = p[1] - a[1], ex = b[0] - p[0], ey = b[1] - p[1];
    if (dx * ex + dy * ey <= 0 || Math.hypot(dx - ex, dy - ey) * z > 4) return p;
    return [p[0] + (ex - dx) / 4, p[1] + (ey - dy) / 4];
  });
  const last = pts.length - 1, keep = new Set([0, last]), stack = [[0, last]];
  while (stack.length) {
    const [start, end] = stack.pop()!;
    let far = 0, error = (.45 / z) ** 2;
    for (let i = start + 1; i < end; i++) {
      const d = distance2(pts[i], pts[start], pts[end]);
      if (d > error) { error = d; far = i; }
    }
    if (far) { keep.add(far); stack.push([start, far], [far, end]); }
  }
  return pts.filter((_, i) => keep.has(i)).map(([x, y]) => [+x.toFixed(2), +y.toFixed(2)]);
}
