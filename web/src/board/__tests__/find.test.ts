import { describe, expect, it } from 'vitest';
import type { BoardDocument } from '../../bridge/schema';
import canvas from '../fixtures/canvas.json';
import flow from '../fixtures/flow.json';
import { CARD_MAP } from '../fixtures/cards';
import { matchBoard, wrapIndex } from '../find/find';
import { layers, stats } from '../engine/layers';
import { Controller } from '../engine/controller';

const cards = (k: string) => CARD_MAP[k];
const c = canvas as unknown as BoardDocument, f = flow as unknown as BoardDocument;

describe('find', () => {
  it('matches titles, sticky/text, card names', () => {
    expect(matchBoard(c.nodes, '卡片', cards).hits).toEqual(['i1', 's1', 's2']);
    expect(matchBoard(c.nodes, 'TOKENS', cards).hits).toEqual(['c3']);
    expect(matchBoard(c.nodes, '设计规范', cards).hits).toEqual(['c6']);
    expect(matchBoard(c.nodes, '分支', cards).hits).toEqual(['fA', 'fC', 'fB', 't1']);
    expect(matchBoard(c.nodes, '  ', cards).hits).toEqual([]);
  });
  it('matches mind topics and diagram labels', () => {
    const m = matchBoard(f.nodes, '画板', cards);
    expect(m.hits).toEqual(['m1', 'f1', 'q1']);
    expect([...m.topics]).toEqual(['b', 'b1', 'b2']);
  });
  it('wraps the index and centres the current hit', () => {
    expect(wrapIndex(-1, 3)).toBe(2);
    expect(wrapIndex(5, 0)).toBe(0);
    const ctl = new Controller(false);
    ctl.store.load(structuredClone(c), 'x');
    ctl.store.setCards(CARD_MAP);
    expect(ctl.runFind('分支', 5)).toEqual({ count: 4, index: 1 });
    expect(ctl.store.find.value.hits[1]).toBe('fC');
    ctl.clearFind();
    expect(ctl.store.find.value.hits).toEqual([]);
  });
});

describe('inspector data', () => {
  it('groups layers by frame and counts stats', () => {
    const L = layers(c.nodes, cards);
    expect(L.slice(0, 4).map((l) => [l.label, l.depth])).toEqual([['分支 A · 文库与画廊', 0], ['v7 改造方案.md', 1], ['素材', 1], ['目录是空间， 文档是卡片。', 1]]);
    expect(L.filter((l) => l.depth === 0).map((l) => l.id)).toEqual(['fA', 'fC', 'fB', 't1', 'i1']);
    expect(stats(c.nodes, c.edges)).toEqual({ nodes: 15, edges: 5, groups: 3, refs: 7 });
    expect(stats(f.nodes, f.edges)).toEqual({ nodes: 5, edges: 3, groups: 3, refs: 1 });
  });
});
