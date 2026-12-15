import { describe, expect, it } from 'vitest';
import type { MindTopic } from '../../bridge/schema';
import flow from '../fixtures/flow.json';
import { addChild, addSibling, layoutMind, mindEdgePath, mindSize, neighbour, outlineRows, removeTopic, renameTopic, textW, topicSize, toMarkdown } from '../diagrams/mind';
import { ACCENTS } from '../theme';

const tree = (flow.nodes[0] as unknown as { tree: MindTopic }).tree;
const byId = (L: ReturnType<typeof layoutMind>, id: string) => L.items.find((i) => i.topic.id === id)!;

describe('layoutMind right', () => {
  const L = layoutMind(tree, 'right');
  it('sizes topics from text width', () => {
    expect(textW('King v7', 16)).toBeCloseTo(7 * 16 * 0.6);
    expect(topicSize('King v7', 0)).toEqual({ w: Math.round(textW('King v7', 16) + 34), h: 40 });
    expect(topicSize('文库', 1)).toEqual({ w: 64, h: 30 }); // depth-1 minimum width
    expect(topicSize('目录树', 2)).toEqual({ w: 61, h: 28 });
  });
  it('places columns left-aligned per depth with 52 gap', () => {
    const root = byId(L, 'r');
    expect(root.x).toBe(0);
    const d1 = L.items.filter((i) => i.d === 1);
    expect(new Set(d1.map((i) => i.x)).size).toBe(1);
    expect(d1[0].x).toBe(root.w + 52);
    const maxD1 = Math.max(...d1.map((i) => i.w));
    for (const i of L.items.filter((x) => x.d === 2)) expect(i.x).toBe(root.w + 52 + maxD1 + 52);
  });
  it('spaces leaves 42 apart and centres parents over children', () => {
    const leaves = L.items.filter((i) => i.d === 2).map((i) => i.y + i.h / 2).sort((a, b) => a - b);
    for (let k = 1; k < leaves.length; k++) expect(leaves[k] - leaves[k - 1]).toBe(42);
    const a = byId(L, 'a'), a1 = byId(L, 'a1'), a3 = byId(L, 'a3');
    expect(a.y + a.h / 2).toBe((a1.y + a1.h / 2 + a3.y + a3.h / 2) / 2);
    const root = byId(L, 'r'), s = byId(L, 's');
    expect(root.y + root.h / 2).toBe((a.y + a.h / 2 + s.y + s.h / 2) / 2);
  });
  it('normalizes to origin and reports extent', () => {
    expect(Math.min(...L.items.map((i) => i.y))).toBe(0);
    expect(L.H).toBe(Math.max(...L.items.map((i) => i.y + i.h)));
    expect(L.items).toHaveLength(15);
    expect(L.edges).toHaveLength(14);
    expect(mindSize(tree, 'right')).toEqual({ w: L.W + 56, h: L.H + 56 });
  });
  it('colours branches in order and inherits colour', () => {
    expect(byId(L, 'a').color).toBe(ACCENTS.blue);
    expect(byId(L, 'b').color).toBe(ACCENTS.amber);
    expect(byId(L, 'p2').color).toBe(ACCENTS.green);
    expect(byId(L, 's1').color).toBe(ACCENTS.rose);
    expect(byId(L, 'r').color).toBe('var(--text)');
  });
  it('draws edges from parent right-middle to child left-middle', () => {
    const p = byId(L, 'r'), c = byId(L, 'a');
    expect(mindEdgePath(p, c, 'right')).toBe(`M${p.x + p.w + 28} ${p.y + p.h / 2 + 28} C ${p.x + p.w + 54} ${p.y + p.h / 2 + 28}, ${c.x + 2} ${c.y + c.h / 2 + 28}, ${c.x + 28} ${c.y + c.h / 2 + 28}`);
  });
});

describe('layoutMind down', () => {
  const L = layoutMind(tree, 'down');
  it('uses 78 per level', () => {
    for (const i of L.items) expect(i.y).toBe(i.d * 78);
  });
  it('spaces sibling leaves 14 apart and centres parents', () => {
    const leaves = L.items.filter((i) => i.d === 2).sort((a, b) => a.x - b.x);
    for (let k = 1; k < leaves.length; k++) expect(leaves[k].x - (leaves[k - 1].x + leaves[k - 1].w)).toBe(14);
    const p = byId(L, 'p'), p1 = byId(L, 'p1'), p2 = byId(L, 'p2');
    expect(p.x + p.w / 2).toBeCloseTo((p1.x + p1.w / 2 + p2.x + p2.w / 2) / 2);
    expect(Math.min(...L.items.map((i) => i.x))).toBe(0);
  });
});

describe('outline & edits', () => {
  it('outline rows are indented depth-first', () => {
    const rows = outlineRows(tree);
    expect(rows.map((r) => r.topic.id).slice(0, 5)).toEqual(['r', 'a', 'a1', 'a2', 'a3']);
    expect(mindSize(tree, 'outline')).toEqual({ w: 320, h: 15 * 28 + 56 });
  });
  it('adds child / sibling / removes subtree immutably', () => {
    const t1 = addChild(tree, 'a1', { id: 'x', t: '新主题', c: [] });
    expect(t1).not.toBe(tree);
    expect(t1.c[1]).toBe(tree.c[1]); // untouched branches are shared
    expect(t1.c[0].c[0].c[0].id).toBe('x');
    const t2 = addSibling(tree, 'a1', { id: 'y', t: '新主题', c: [] });
    expect(t2.c[0].c.map((c) => c.id)).toEqual(['a1', 'y', 'a2', 'a3']);
    const t3 = addSibling(tree, 'r', { id: 'z', t: '新主题', c: [] });
    expect(t3.c.at(-1)!.id).toBe('z'); // on root: child
    const r = removeTopic(tree, 'b');
    expect(r.select).toBe('r');
    expect(r.tree.c.map((c) => c.id)).toEqual(['a', 'p', 's']);
    expect(removeTopic(tree, 'r')).toEqual({ tree, select: null });
    expect(renameTopic(tree, 'p1', 'X').c[2].c[0].t).toBe('X');
  });
  it('navigates with arrows and exports markdown', () => {
    expect(neighbour(tree, 'a', 'ArrowDown', 'right')).toBe('b');
    expect(neighbour(tree, 'a', 'ArrowRight', 'right')).toBe('a1');
    expect(neighbour(tree, 'a1', 'ArrowLeft', 'right')).toBe('a');
    expect(toMarkdown(tree).split('\n').slice(0, 3)).toEqual(['# King v7', '- 文库', '  - 目录树']);
  });
});
