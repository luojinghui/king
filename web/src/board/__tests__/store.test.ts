import { describe, expect, it, vi } from 'vitest';
import type { BoardDocument } from '../../bridge/schema';
import canvas from '../fixtures/canvas.json';
import { BoardStore } from '../engine/store';
import { Controller } from '../engine/controller';
import { membersOf } from '../engine/geometry';

const load = () => { const s = new BoardStore(); s.load(structuredClone(canvas) as unknown as BoardDocument, 'doc'); return s; };

describe('undo / redo', () => {
  it('records a drag (many updates) as one step and restores positions', () => {
    const s = load();
    const onChange = vi.fn();
    s.onChange = onChange;
    s.begin('move');
    s.moveTo(new Map([['s1', { x: 900, y: 60 }]]), 10, 5);
    s.moveTo(new Map([['s1', { x: 900, y: 60 }]]), 40, 20);
    s.end();
    expect(s.get('s1')).toMatchObject({ x: 940, y: 80 });
    expect(s.undoStack.value).toHaveLength(1);
    expect(onChange).toHaveBeenCalledTimes(1);
    s.undo();
    expect(s.get('s1')).toMatchObject({ x: 900, y: 60 });
    expect(s.canUndo.value).toBe(false);
    expect(s.canRedo.value).toBe(true);
    s.redo();
    expect(s.get('s1')).toMatchObject({ x: 940, y: 80 });
  });

  it('frame drag carries fully contained members', () => {
    const s = load();
    const fA = s.get('fA')!;
    const origin = new Map([[fA.id, { x: fA.x, y: fA.y }], ...membersOf(s.peekAll(), fA).map((m) => [m.id, { x: m.x, y: m.y }] as const)]);
    s.tx('move', () => s.moveTo(origin, 100, 0));
    expect(s.get('c1')!.x).toBe(490);
    expect(s.get('s1')!.x).toBe(1000);
    expect(s.get('c3')!.x).toBe(800); // other frame untouched
    s.undo();
    expect(s.get('c1')!.x).toBe(390);
  });

  it('delete removes connected edges; undo restores node, order and edges', () => {
    const s = load();
    const order = s.order.value;
    s.remove(['c3']);
    expect(s.get('c3')).toBeUndefined();
    expect(s.edges.value.map((e) => e.id)).toEqual(['e1', 'e2', 'e3']);
    s.undo();
    expect(s.get('c3')).toBeDefined();
    expect(s.order.value).toEqual(order);
    expect(s.edges.value).toHaveLength(5);
    s.redo();
    expect(s.get('c3')).toBeUndefined();
  });

  it('add then undo removes the node; no-op transactions are dropped', () => {
    const s = load();
    s.add({ id: 'zz', k: 'sticky', x: 0, y: 0, t: 'hi', color: 'blue' });
    expect(s.order.value.at(-1)).toBe('zz');
    s.undo();
    expect(s.get('zz')).toBeUndefined();
    s.tx('noop', () => {});
    expect(s.undoStack.value).toHaveLength(0);
    expect(s.redoStack.value).toHaveLength(1);
  });

  it('new mutation clears redo; read-only blocks mutations', () => {
    const s = load();
    s.remove(['s1']); s.undo();
    s.update('s2', (n) => ({ ...n, x: 1 }));
    expect(s.canRedo.value).toBe(false);
    s.readOnly.value = true;
    s.remove(['s2']);
    expect(s.get('s2')).toBeDefined();
  });
});

describe('rewriteRef', () => {
  it('follows a rename without an undo step, also inside history snapshots', () => {
    const s = load();
    const onChange = vi.fn();
    s.onChange = onChange;
    s.tx('move', () => s.setNode({ ...s.get('c1')!, x: 500 } as never));
    const from = { scope: 'library' as const, id: 'L-v7plan', path: '产品设计/2026/v7 改造方案.md' };
    const to = { ...from, path: '产品设计/2026/v7 方案.md' };
    onChange.mockClear();
    s.rewriteRef(from, to);
    expect(s.get('c1')).toMatchObject({ x: 500, ref: to });
    expect(s.undoStack.value).toHaveLength(1);
    expect(onChange).toHaveBeenCalledTimes(1);
    s.undo();
    expect(s.get('c1')).toMatchObject({ x: 390, ref: to });
    onChange.mockClear();
    s.rewriteRef(from, to);   // nothing left to rewrite
    expect(onChange).not.toHaveBeenCalled();
  });

  it('project refs change key: other refs are untouched', () => {
    const s = load();
    s.add({ id: 'p1', k: 'card', x: 0, y: 0, ref: { scope: 'project', project: 'P', path: 'docs/a.md' } });
    s.rewriteRef({ scope: 'project', project: 'P', path: 'docs/a.md' }, { scope: 'project', project: 'P', path: 'docs/b.md' });
    expect(s.get('p1')).toMatchObject({ ref: { path: 'docs/b.md' } });
    expect(s.get('c2')).toMatchObject({ ref: { id: 'L-sucai' } });
  });
});

describe('controller', () => {
  const ctl = () => { const c = new Controller(false); c.store.load(structuredClone(canvas) as unknown as BoardDocument, 'doc'); return c; };
  it('places nodes with tools and links them (undoable)', () => {
    const c = ctl();
    const n = c.place('sticky', { x: 10.4, y: 20.6 })!;
    expect(n).toMatchObject({ k: 'sticky', x: 10, y: 21, color: 'yellow' });
    expect(c.store.selection.value).toEqual([n.id]);
    expect(c.store.tool.value).toBe('select');
    c.link('i1', n.id);
    expect(c.store.edges.value.at(-1)).toMatchObject({ a: 'i1', b: n.id });
    c.store.undo(); c.store.undo();
    expect(c.store.get(n.id)).toBeUndefined();
  });
  it('edits mind maps with Tab / Enter / Backspace semantics', () => {
    const c = new Controller(false);
    c.store.load({ format: 'king.board', version: 1, kind: 'flow', edges: [], nodes: [{ id: 'm', k: 'mind', x: 0, y: 0, dir: 'right', title: 't', tree: { id: 'r', t: 'root', c: [{ id: 'a', t: 'A', c: [] }] } }] });
    c.mindSelect('m', 'a');
    c.mindAdd('child');
    const tree = () => (c.store.get('m') as { tree: { c: { c: { id: string }[] }[] } }).tree;
    const childId = tree().c[0].c[0].id;
    expect(c.store.mindSel.value).toEqual({ region: 'm', topic: childId });
    c.mindAdd('sibling');
    expect(tree().c[0].c).toHaveLength(2);
    c.mindDelete();
    expect(tree().c[0].c).toHaveLength(1);
    expect(c.store.mindSel.value!.topic).toBe('a');
    c.mindSelect('m', 'r');
    c.mindDelete(); // root cannot be deleted
    expect(c.store.get('m')).toBeDefined();
    c.store.undo(); c.store.undo(); c.store.undo();
    expect(tree().c[0].c).toHaveLength(0);
  });
  it('insertCards places refs right of content; html becomes an embed', () => {
    const c = ctl();
    c.insertCards([
      { ref: { scope: 'library', id: 'x', path: 'a.md' }, name: 'a.md', title: 'a', type: 'md', accent: 'blue', pinned: false, modified: '', relTime: '' },
      { ref: { scope: 'library', id: 'y', path: 'b.html' }, name: 'b.html', title: 'b', type: 'html', accent: 'blue', pinned: false, modified: '', relTime: '' },
    ], 'right');
    const added = c.store.selection.value.map((id) => c.store.get(id)!);
    expect(added.map((n) => n.k)).toEqual(['card', 'html']);
    expect(added[0].x).toBe(1780 + 60);
    expect(added[1].x).toBe(1780 + 60 + 220 + 30);
    expect(c.store.card('lib:x').value?.name).toBe('a.md');
  });
});

describe('ui.state for the inspector', () => {
  it('lists unique refs in order and counts members of a selected frame', () => {
    const ctl = new Controller(false);
    ctl.store.load(structuredClone(canvas) as unknown as BoardDocument, 'doc');
    const st = ctl.uiState();
    expect(st.refs.length).toBe(st.stats.refs);
    expect(st.members).toBeNull();
    ctl.select(['fA']);
    const fA = ctl.store.get('fA')!;
    expect(ctl.uiState().members).toBe(membersOf(ctl.store.peekAll(), fA).length);
    expect(ctl.uiState().members).toBeGreaterThan(0);
  });
});

describe('frame auto-size', () => {
  const setup = () => {
    const ctl = new Controller(false);
    ctl.store.load({ format: 'king.board', version: 1, kind: 'canvas', edges: [], nodes: [
      { id: 'f', k: 'frame', x: 0, y: 0, w: 400, h: 300, title: 'F', color: 'teal' },
      { id: 's', k: 'sticky', x: 300, y: 100, t: '', color: 'yellow' },   // 190 wide: sticks out right
      { id: 'far', k: 'sticky', x: 900, y: 0, t: '', color: 'yellow' },
    ] }, 'doc');
    return ctl;
  };

  it('grows a frame to take in a node whose center is inside; one undo reverts both', () => {
    const ctl = setup(), s = ctl.store;
    s.tx('move', () => { s.setNode({ ...s.get('s')!, x: 250 } as never); ctl.absorbIntoFrames(['s', 'far']); });
    expect(s.get('f')).toMatchObject({ x: 0, y: 0, w: 250 + 190 + 24, h: 300 });
    expect(membersOf(s.peekAll(), s.get('f')!).map((n) => n.id)).toEqual(['s']);
    s.undo();
    expect(s.get('f')).toMatchObject({ w: 400 });
    expect(s.get('s')).toMatchObject({ x: 300 });
  });

  it('fit to content hugs members with padding', () => {
    const ctl = setup(), s = ctl.store;
    s.tx('move', () => s.setNode({ ...s.get('s')!, x: 100 } as never));
    ctl.select(['f']);
    ctl.fitFrameToContent();
    expect(s.get('f')).toMatchObject({ x: 76, y: 76, w: 190 + 48, h: 150 + 48 });
  });
});

describe('shapes and quick connect', () => {
  const ctlWith = () => { const c = new Controller(false); c.store.load(structuredClone(canvas) as unknown as BoardDocument, 'doc'); return c; };

  it('places a shape centered on the click and starts editing its text', () => {
    const c = ctlWith();
    c.store.shapeKind.value = 'diamond';
    const n = c.place('shape', { x: 500, y: 400 })!;
    expect(n).toMatchObject({ k: 'shape', shape: 'diamond', w: 150, h: 110, x: 425, y: 345 });
    expect(c.store.editing.value).toEqual({ id: n.id });
    c.patchNode(n.id, { t: '判断' });
    expect(c.store.get(n.id)).toMatchObject({ t: '判断' });
  });

  it('connectNew adds a linked shape of the same kind in one undo step', () => {
    const c = ctlWith();
    const a = c.place('shape', { x: 0, y: 0 }, 'ellipse')!;
    const edges0 = c.store.edges.value.length, nodes0 = c.store.order.value.length;
    c.connectNew(a.id, 'r');
    const b = c.store.get(c.store.selection.value[0])!;
    expect(b).toMatchObject({ k: 'shape', shape: 'ellipse' });
    expect(b.x).toBeGreaterThan(a.x);
    expect(c.store.edges.value.at(-1)).toMatchObject({ a: a.id, b: b.id });
    c.store.undo();
    expect(c.store.order.value.length).toBe(nodes0);
    expect(c.store.edges.value.length).toBe(edges0);
  });

  it('connect links two existing nodes once', () => {
    const c = ctlWith();
    const a = c.place('shape', { x: 0, y: 0 })!, b = c.place('shape', { x: 400, y: 0 })!;
    c.connect(a.id, b.id);
    c.connect(a.id, b.id);
    expect(c.store.edges.value.filter((e) => e.a === a.id && e.b === b.id)).toHaveLength(1);
  });

  it('magnify zooms around the pinch point and smart zoom toggles 100%', () => {
    const c = ctlWith();
    c.store.camera.value = { x: 0, y: 0, z: 0.5 };
    c.magnify(2, 100, 100);
    expect(c.store.camera.value).toEqual({ x: -100, y: -100, z: 1 });
    c.store.camera.value = { x: 0, y: 0, z: 0.5 };
    c.magnify(null, 0, 0);
    expect(c.store.camera.value.z).toBe(1);
  });
});
