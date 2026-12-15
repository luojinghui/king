import { describe, expect, it } from 'vitest';
import type { BoardDocument } from '../../bridge/schema';
import canvas from '../fixtures/canvas.json';
import flow from '../fixtures/flow.json';
import { boardBounds, boxOf, edgeGeom, inside, membersOf, regionFit, resizeBox } from '../engine/geometry';
import { fitBox, screenToWorld, zoomAt } from '../engine/camera';
import { applyPrefs, boardPrefs, DEFAULT_PREFS } from '../engine/prefs';
import { flowGeom, orthoPath } from '../diagrams/flow';
import { activations, seqGeom, seqRows } from '../diagrams/seq';

const cdoc = canvas as unknown as BoardDocument;
const fdoc = flow as unknown as BoardDocument;
const node = (d: BoardDocument, id: string) => d.nodes.find((n) => n.id === id)!;

describe('edge anchors', () => {
  it('uses horizontal anchors when boxes are side by side', () => {
    const g = edgeGeom({ x: 0, y: 0, w: 100, h: 50 }, { x: 300, y: 10, w: 100, h: 50 });
    expect(g.horizontal).toBe(true);
    expect([g.x1, g.y1, g.x2, g.y2]).toEqual([100, 25, 300, 35]);
    expect(g.d).toBe('M100 25 C 200 25, 200 35, 300 35');
    expect([g.mx, g.my]).toEqual([200, 30]);
  });
  it('uses vertical anchors when stacked and handles reverse direction', () => {
    const g = edgeGeom({ x: 0, y: 300, w: 100, h: 50 }, { x: 20, y: 0, w: 100, h: 50 });
    expect(g.horizontal).toBe(false);
    expect([g.x1, g.y1, g.x2, g.y2]).toEqual([50, 300, 70, 50]);
    expect(g.d).toBe('M50 300 C 50 175, 70 175, 70 50');
  });
  it('keeps a minimum 40 control offset for close boxes', () => {
    const g = edgeGeom({ x: 0, y: 0, w: 100, h: 50 }, { x: 110, y: 0, w: 100, h: 50 });
    expect(g.d).toBe('M100 25 C 140 25, 70 25, 110 25');
  });
});

describe('frame membership', () => {
  it('counts fully contained nodes (matches design tab counts 3 / 2 / 5)', () => {
    const count = (id: string) => membersOf(cdoc.nodes, node(cdoc, id)).length;
    expect(count('fA')).toBe(3);
    expect(count('fC')).toBe(2);
    expect(count('fB')).toBe(5);
  });
  it('excludes partially overlapping and other frames', () => {
    const f = { id: 'f', k: 'frame' as const, x: 0, y: 0, w: 300, h: 300, title: '', color: 'blue' as const };
    const nodes = [f, { id: 's', k: 'sticky' as const, x: 200, y: 0, t: '', color: 'yellow' as const }, { ...f, id: 'g', w: 100, h: 100 }];
    expect(membersOf(nodes, f)).toEqual([]);
    expect(inside({ x: 0, y: 0, w: 10, h: 10 }, { x: 0, y: 0, w: 10, h: 10 })).toBe(true);
  });
});

describe('boxes and camera', () => {
  it('sizes node kinds', () => {
    expect(boxOf(node(cdoc, 'c1'))).toEqual({ x: 390, y: 40, w: 220, h: 256 });
    expect(boxOf(node(cdoc, 'h1'))).toEqual({ x: 390, y: 450, w: 380, h: 280 });
    expect(boxOf(node(cdoc, 't1'))!.h).toBe(64); // 30px × 1.3 line + subtitle
    // Text hugs its content: width ignores the legacy `w`, grows with text and font size.
    const t = (o: object) => boxOf({ id: 't', k: 'text', x: 0, y: 0, t: '标题', w: 400, ...o } as never)!;
    expect(t({}).w).toBeLessThan(100);
    expect(t({ t: '标题文字' }).w).toBeGreaterThan(t({}).w);
    expect(t({ size: 16 }).w).toBeLessThan(t({}).w);
    expect(t({ t: 'a\nb' }).h).toBe(78);
    expect(boxOf({ id: 'u', k: 'future', x: 0, y: 0 } as never)).toBeNull();
    expect(boxOf({ id: 's', k: 'shape', shape: 'ellipse', x: 5, y: 6, w: 150, h: 100, t: '' })).toEqual({ x: 5, y: 6, w: 150, h: 100 });
    const b = boardBounds(cdoc.nodes);
    expect(b).toEqual({ x: 0, y: -34, w: 1780, h: 804 });
  });
  it('fits and zooms around a point', () => {
    const c = fitBox({ x: 0, y: 0, w: 1000, h: 500 }, 1200, 800, 70, 1.1);
    expect(c.z).toBeCloseTo(1200 / 1140);
    const z = zoomAt({ x: 10, y: 20, z: 1 }, 2, 100, 100);
    expect(screenToWorld(z, 100, 100)).toEqual(screenToWorld({ x: 10, y: 20, z: 1 }, 100, 100));
    expect(zoomAt({ x: 0, y: 0, z: 1 }, 9, 0, 0).z).toBe(2);
  });
});

describe('flow & sequence geometry', () => {
  const f = node(fdoc, 'f1') as Extract<BoardDocument['nodes'][number], { k: 'flow' }>;
  it('routes orthogonal edges', () => {
    expect(orthoPath(0, 0, 'r', 100, 50, 'l')).toBe('M0 0 H50 V50 H100');
    expect(orthoPath(0, 0, 't', 100, -50, 'l')).toBe('M0 0 V-50 H100');
    expect(orthoPath(0, 0, 't', 0, -50, 'b')).toBe('M0 0 V-25 H0 V-50');
    const g = flowGeom(f.flow);
    expect([g.w, g.h]).toEqual([670 + 56, 164 + 56]);
    expect(g.edges[1].label).toBe('文库');
    expect(g.edges[1].ly).toBe(52 + 28 - 10);
  });
  it('numbers messages, extends self-calls and computes activations', () => {
    const q = (node(fdoc, 'q1') as Extract<BoardDocument['nodes'][number], { k: 'seq' }>).seq;
    const { rows } = seqRows(q);
    expect(rows.map((r) => r.y)).toEqual([88, 128, 168, 208, 248, 288, 344]);
    const acts = activations(q, rows);
    expect(acts).toEqual([{ part: 2, y: 120, h: 136 }, { part: 1, y: 80, h: 272 }]);
    const g = seqGeom(q);
    expect(g.w).toBe(56 + 3 * 150 + 110);
  });
});

describe('resizeBox', () => {
  const start = { x: 100, y: 100, w: 400, h: 300 };
  it('keeps the opposite corner fixed', () => {
    expect(resizeBox('frame', start, 'se', 50, 20)).toEqual({ x: 100, y: 100, w: 450, h: 320 });
    expect(resizeBox('frame', start, 'nw', 50, 20)).toEqual({ x: 150, y: 120, w: 350, h: 280 });
    expect(resizeBox('frame', start, 'ne', -30, -10)).toEqual({ x: 100, y: 90, w: 370, h: 310 });
  });
  it('clamps to the minimum size without moving the anchor', () => {
    expect(resizeBox('sticky', start, 'nw', 1000, 1000)).toEqual({ x: 380, y: 310, w: 120, h: 90 });
  });
  it('cards and diagram regions resize freely in both directions', () => {
    const card = { x: 0, y: 0, w: 220, h: 256 };
    expect(resizeBox('card', card, 'se', 80, 80)).toEqual({ x: 0, y: 0, w: 300, h: 336 });
    expect(resizeBox('card', card, 'nw', 1000, 1000)).toEqual({ x: 60, y: 116, w: 160, h: 140 });
    expect(resizeBox('seq', { x: 0, y: 0, w: 400, h: 300 }, 'sw', -100, 50)).toEqual({ x: -100, y: 0, w: 500, h: 350 });
  });
  it('to-dos still change width only', () => {
    const todo = { x: 0, y: 0, w: 260, h: 200 };
    expect(resizeBox('todo', todo, 'se', 20, 80).h).toBe(200);
  });
});

describe('regionFit', () => {
  it('scales diagram content uniformly into a resized box, centred', () => {
    const seq = { id: 's', k: 'seq', x: 0, y: 0, title: '', seq: { parts: ['A', 'B'], msgs: [] } } as const;
    const auto = regionFit(seq as never);
    expect(auto.s).toBe(1);
    const f = regionFit({ ...seq, w: auto.w * 2, h: auto.h * 3 } as never);
    expect(f.s).toBeCloseTo(2);
    expect(f.ox).toBeCloseTo(0);
    expect(f.oy).toBeCloseTo(auto.h * 0.5);
  });
});

describe('edge styles (Settings › 画板 › 连线样式)', () => {
  const a = { x: 0, y: 0, w: 100, h: 50 }, b = { x: 300, y: 60, w: 100, h: 50 };
  it('curve / elbow / straight share anchors and midpoint', () => {
    const c = edgeGeom(a, b), e = edgeGeom(a, b, 'elbow'), s = edgeGeom(a, b, 'straight');
    expect(c.d).toContain(' C ');
    expect(e.d).toBe('M100 25 H200 V85 H300');
    expect(s.d).toBe('M100 25 L300 85');
    for (const g of [e, s]) expect([g.x1, g.y1, g.x2, g.y2, g.mx, g.my]).toEqual([c.x1, c.y1, c.x2, c.y2, c.mx, c.my]);
  });
  it('vertical elbow routes through the vertical midpoint', () => {
    expect(edgeGeom(a, { x: 0, y: 300, w: 100, h: 50 }, 'elbow').d).toBe('M50 50 V175 H50 V300');
  });
  it('prefs ignore unknown values', () => {
    applyPrefs({ grid: 'lines', edge: 'bogus' as never, mindDir: 'down' });
    expect(boardPrefs.peek()).toEqual({ grid: 'lines', edge: 'curve', mindDir: 'down' });
    boardPrefs.value = DEFAULT_PREFS;
  });
});
