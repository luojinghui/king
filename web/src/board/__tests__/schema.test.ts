import { describe, expect, it } from 'vitest';
import canvas from '../fixtures/canvas.json';
import flow from '../fixtures/flow.json';
import { migrate, parseBoard, serializeBoard, validate } from '../io/schema';
import { refKey } from '../../bridge/schema';
import { CARD_MAP } from '../fixtures/cards';

describe('board schema', () => {
  it('fixtures validate cleanly and round-trip', () => {
    for (const f of [canvas, flow]) {
      const { doc, warnings } = validate(structuredClone(f) as never);
      expect(warnings).toEqual([]);
      expect(doc.nodes).toHaveLength(f.nodes.length);
      expect(parseBoard(serializeBoard(doc)).doc).toEqual(doc);
    }
  });
  it('every fixture reference has CardData', () => {
    for (const f of [canvas, flow]) for (const n of f.nodes as { ref?: never }[]) if (n.ref) expect(CARD_MAP[refKey(n.ref)]).toBeDefined();
  });
  it('migrates the v0 prototype shape', () => {
    const v0 = { nodes: [{ id: 'a', k: 'idea', x: 0, y: 0, t: 'x' }, { id: 'b', k: 'sticky', x: 1, y: 1, t: 'y', color: 'pink' }], edges: [{ a: 'a', b: 'b', l: '疑问', d: 1 }] };
    const m = migrate(v0 as never);
    expect(m).toMatchObject({ format: 'king.board', version: 1 });
    const { doc } = validate(v0 as never);
    expect(doc.edges).toEqual([{ id: 'e1', a: 'a', b: 'b', l: '疑问', dash: true }]);
  });
  it('preserves unknown node kinds, drops broken nodes and dangling edges', () => {
    const { doc, warnings } = parseBoard(JSON.stringify({
      format: 'king.board', version: 1, kind: 'canvas',
      nodes: [{ id: 'u', k: 'future', x: 1, y: 2, extra: { a: 1 } }, { id: 'c', k: 'card', x: 0, y: 0 }, { id: 's', k: 'sticky', x: 0, y: 0 }, { id: 's', k: 'text', x: 0, y: 0, t: 't' }],
      edges: [{ id: 'e', a: 'u', b: 'zz' }, { a: 'u', b: 's' }],
    }));
    expect(doc.nodes.map((n) => n.id)).toEqual(['u', 's', 's_3']);
    expect(doc.nodes[0]).toEqual({ id: 'u', k: 'future', x: 1, y: 2, extra: { a: 1 } });
    expect(doc.nodes[1]).toMatchObject({ t: '', color: 'yellow' });
    expect(doc.edges).toEqual([{ id: 'e2', a: 'u', b: 's' }]);
    expect(warnings.length).toBe(3);
  });
  it('empty text gives an empty board of the fallback kind', () => {
    expect(parseBoard('', 'flow').doc).toEqual({ format: 'king.board', version: 1, kind: 'flow', nodes: [], edges: [] });
  });
});
