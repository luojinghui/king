import { describe, expect, it } from 'vitest';
import type { BoardNode, MindTopic } from '../../bridge/schema';
import { addMsg, addPart, colorPart, moveMsg, movePart, nextMsg, parseSeqKey, patchMsg, removeMsg, removePart, renamePart } from '../diagrams/seqEdit';
import { flowTemplate, flowToShapes, GROUP_PAD, mindToShapes } from '../diagrams/shapes';
import { addItem, removeItem, renameItem, todoHeight, todoProgress, toggleItem, TODO } from '../diagrams/todo';
import { boxOf, inside, membersOf } from '../engine/geometry';
import { validate } from '../io/schema';

const q = { parts: ['A', 'B', 'C'], msgs: [[0, 1, 'x'], [1, 2, 'y'], [2, 1, 'z', true]] as [number, number, string, boolean?][] };
let n = 0;
const id = (p: string) => `${p}${n++}`;

describe('sequence edits', () => {
  it('parses selection keys', () => {
    expect(parseSeqKey('p2')).toEqual({ kind: 'p', i: 2 });
    expect(parseSeqKey('m10')).toEqual({ kind: 'm', i: 10 });
    expect(parseSeqKey('x1')).toBeNull();
  });
  it('inserts participants and shifts message indices', () => {
    const r = addPart(q, 'N', 1);
    expect(r.parts).toEqual(['A', 'N', 'B', 'C']);
    expect(r.msgs).toEqual([[0, 2, 'x'], [2, 3, 'y'], [3, 2, 'z', true]]);
  });
  it('removes a participant with its messages', () => {
    const r = removePart(q, 0);
    expect(r.parts).toEqual(['B', 'C']);
    expect(r.msgs).toEqual([[0, 1, 'y'], [1, 0, 'z', true]]);
  });
  it('keeps stored colors parallel to participants', () => {
    const t = { ...q, colors: ['blue', 'green', 'rose'] as const };
    const tc = { ...t, colors: [...t.colors] };
    expect(addPart(tc, 'N', 1, 'teal').colors).toEqual(['blue', 'teal', 'green', 'rose']);
    expect(removePart(tc, 0).colors).toEqual(['green', 'rose']);
    expect(movePart(tc, 0, 1).colors).toEqual(['green', 'blue', 'rose']);
    expect(colorPart(q, 1, 'amber', ['blue', 'green', 'rose']).colors).toEqual(['blue', 'amber', 'rose']);
    expect(addPart(q, 'N').colors).toBeUndefined();
  });
  it('moves participants keeping messages attached', () => {
    const r = movePart(q, 0, 1);
    expect(r.parts).toEqual(['B', 'A', 'C']);
    expect(r.msgs[0]).toEqual([1, 0, 'x']);
    expect(movePart(q, 0, -1)).toBe(q);
  });
  it('renames, patches, reorders and removes messages', () => {
    expect(renamePart(q, 1, 'Srv').parts[1]).toBe('Srv');
    expect(patchMsg(q, 2, { ret: false }).msgs[2]).toEqual([2, 1, 'z']);
    expect(patchMsg(q, 0, { a: 2, t: 'w' }).msgs[0]).toEqual([2, 1, 'w']);
    expect(moveMsg(q, 0, 1).msgs.map((m) => m[2])).toEqual(['y', 'x', 'z']);
    expect(removeMsg(q, 1).msgs.map((m) => m[2])).toEqual(['x', 'z']);
    expect(addMsg(q, [0, 2, 'k'], 1).msgs.map((m) => m[2])).toEqual(['x', 'k', 'y', 'z']);
  });
  it('suggests the next message from the selection', () => {
    expect(nextMsg(q, { kind: 'm', i: 0 })).toEqual({ m: [1, 2, '消息'], at: 1 });
    expect(nextMsg(q, { kind: 'p', i: 2 })).toEqual({ m: [2, 1, '消息'], at: 3 });
    expect(nextMsg(q, null)).toEqual({ m: [0, 1, '消息'], at: 3 });
  });
});

describe('to-do list', () => {
  const items = [{ id: 'a', t: 'one' }, { id: 'b', t: 'two', done: true }];
  it('edits items immutably', () => {
    expect(addItem(items, { id: 'c', t: '' }, 'a').map((i) => i.id)).toEqual(['a', 'c', 'b']);
    expect(addItem(items, { id: 'c', t: '' }).map((i) => i.id)).toEqual(['a', 'b', 'c']);
    expect(toggleItem(items, 'b')[1]).toEqual({ id: 'b', t: 'two' });
    expect(toggleItem(items, 'a')[0].done).toBe(true);
    expect(renameItem(items, 'a', 'x')[0].t).toBe('x');
    expect(removeItem(items, 'a')).toHaveLength(1);
    expect(todoProgress(items)).toEqual({ done: 1, total: 2 });
  });
  it('has a box that grows with its rows and validates from files', () => {
    const node = { id: 't', k: 'todo', x: 0, y: 0, title: 'T', items } as BoardNode;
    expect(boxOf(node)).toEqual({ x: 0, y: 0, w: TODO.w, h: todoHeight(2) });
    const { doc } = validate({ format: 'king.board', version: 1, nodes: [{ id: 't', k: 'todo', items: [{ t: 'a', done: 1 }, 'bad'] }], edges: [] });
    expect(doc.nodes[0]).toMatchObject({ k: 'todo', title: '', items: [{ id: 't1', t: 'a', done: true }] });
  });
});

describe('flowcharts as shapes', () => {
  const check = (g: ReturnType<typeof flowTemplate>) => {
    const [frame, ...shapes] = g.nodes;
    expect(frame.k).toBe('frame');
    expect(shapes.every((s) => s.k === 'shape')).toBe(true);
    // every shape is a member of the frame, so moving the frame moves the chart
    expect(membersOf(g.nodes, frame)).toHaveLength(shapes.length);
    shapes.forEach((s) => expect(inside(boxOf(s)!, boxOf(frame)!)).toBe(true));
    const ids = new Set(shapes.map((s) => s.id));
    g.edges.forEach((e) => { expect(ids.has(e.a)).toBe(true); expect(ids.has(e.b)).toBe(true); });
  };
  it('builds the starter template', () => {
    const g = flowTemplate(id, 100, 50);
    check(g);
    expect(g.nodes[0]).toMatchObject({ x: 100, y: 50, title: '流程图' });
    expect(g.nodes.filter((s) => s.k === 'shape' && s.shape === 'diamond')).toHaveLength(1);
    expect(g.edges.map((e) => e.l).filter(Boolean)).toEqual(['是', '否']);
    expect(Math.min(...g.nodes.slice(1).map((s) => s.x))).toBe(100 + GROUP_PAD);
  });
  it('converts legacy flow regions and mind maps', () => {
    check(flowToShapes(id, 0, 0, 'F', {
      nodes: [{ id: 'a', k: 'start', x: 0, y: -2, w: 100, h: 40, t: 'S' }, { id: 'b', k: 'dec', x: 150, y: 0, w: 120, h: 60, t: '?' }],
      edges: [['a', 'r', 'b', 'l', 'go'], ['a', 'r', 'missing', 'l']],
    }));
    const tree: MindTopic = { id: 'r', t: 'root', c: [{ id: 'x', t: 'x', c: [] }, { id: 'y', t: 'y', c: [] }] };
    const g = mindToShapes(id, 0, 0, 'M', tree);
    check(g);
    expect(g.edges).toHaveLength(2);
  });
});

describe('controller editing ops', async () => {
  const { Controller } = await import('../engine/controller');
  const empty = () => { const c = new Controller(false); c.store.load({ format: 'king.board', version: 1, kind: 'canvas', nodes: [], edges: [] }, 'd'); return c; };

  it('places a flowchart as one undo step and resets the tool', () => {
    const c = empty();
    c.setTool('flow');
    c.place('flow', { x: 0, y: 0 });
    expect(c.store.tool.peek()).toBe('select');
    expect(c.store.peekAll()[0].k).toBe('frame');
    expect(c.store.edges.peek().length).toBe(5);
    c.store.undo();
    expect(c.store.peekAll()).toHaveLength(0);
    expect(c.store.edges.peek()).toHaveLength(0);
  });

  it('converts a legacy flow region, moving board edges onto the frame', () => {
    const c = empty();
    c.store.load({ format: 'king.board', version: 1, kind: 'flow', nodes: [
      { id: 'f', k: 'flow', x: 0, y: 0, title: 'F', flow: { nodes: [{ id: 'a', k: 'start', x: 0, y: 0, w: 100, h: 40, t: 'S' }, { id: 'b', k: 'end', x: 150, y: 0, w: 100, h: 40, t: 'E' }], edges: [['a', 'r', 'b', 'l']] } },
      { id: 't', k: 'text', x: 600, y: 0, t: 'note' },
    ], edges: [{ id: 'e1', a: 't', b: 'f' }] }, 'd');
    c.convertFlow('f');
    const nodes = c.store.peekAll();
    expect(nodes.some((x) => x.k === 'flow')).toBe(false);
    const frame = nodes.find((x) => x.k === 'frame')!;
    expect(c.store.edges.peek().find((e) => e.id === 'e1')).toMatchObject({ a: 't', b: frame.id });
    expect(nodes.filter((x) => x.k === 'shape')).toHaveLength(2);
    c.store.undo();
    expect(c.store.get('f')?.k).toBe('flow');
  });

  it('edits sequence diagrams through the selection', () => {
    const c = empty();
    c.place('seq', { x: 0, y: 0 });
    const sid = c.store.selection.peek()[0];
    c.seqSelect(sid, 'm', 0);
    c.seqAddMsg(sid);
    let n = c.store.get(sid)!;
    expect(n.k === 'seq' && n.seq.msgs.length).toBe(3);
    expect(c.store.editing.peek()).toEqual({ id: sid, topic: 'm1' });
    c.seqRename(sid, 'm1', 'hello');
    c.seqFlip();
    n = c.store.get(sid)!;
    expect(n.k === 'seq' && n.seq.msgs[1]).toEqual([0, 1, 'hello']);
    c.seqSelect(sid, 'p', 0);
    c.deleteSelection();
    n = c.store.get(sid)!;
    expect(n.k === 'seq' && n.seq).toMatchObject({ parts: ['服务端'], msgs: [] });
    expect(n.k === 'seq' && n.seq.colors?.length).toBe(1);
  });

  it('gives participants light tints that follow them and can be changed', () => {
    const c = empty();
    c.place('seq', { x: 0, y: 0 });
    const sid = c.store.selection.peek()[0];
    let n = c.store.get(sid)!;
    if (n.k !== 'seq') throw new Error('not seq');
    const [c0, c1] = n.seq.colors!;
    expect(c0).not.toBe(c1);
    c.seqColor(sid, 0, 'slate');
    c.seqSelect(sid, 'p', 0);
    c.seqMove(1);
    n = c.store.get(sid)!;
    expect(n.k === 'seq' && n.seq.colors).toEqual([c1, 'slate']);
    c.seqAddPart(sid);
    n = c.store.get(sid)!;
    expect(n.k === 'seq' && n.seq.colors?.length).toBe(3);
  });

  it('edits to-do rows: ↩ continues, emptied rows vanish', () => {
    const c = empty();
    c.place('todo', { x: 0, y: 0 });
    const tid = c.store.selection.peek()[0];
    const items = () => { const t = c.store.get(tid)!; return t.k === 'todo' ? t.items : []; };
    const first = items()[0].id;
    c.todoToggle(tid, first);
    expect(items()[0].done).toBe(true);
    c.todoCommit(tid, first, 'renamed', true);
    expect(items()).toHaveLength(3);
    expect(items()[1].t).toBe('');
    const fresh = items()[1].id;
    expect(c.store.editing.peek()).toEqual({ id: tid, topic: fresh });
    c.todoCommit(tid, fresh, '   ');
    expect(items().map((i) => i.t)).toEqual(['renamed', '第二件事']);
  });

  it('marks a shape in the popover only while the shape tool is armed', () => {
    const c = empty();
    expect(c.shapeMenu(0, 0).items.some((i) => typeof i === 'object' && 'check' in i && i.check)).toBe(false);
    c.store.shapeKind.value = 'ellipse';
    c.setTool('shape');
    const on = c.shapeMenu(0, 0).items.filter((i) => typeof i === 'object' && 'check' in i && i.check);
    expect(on).toHaveLength(1);
    c.place('shape', { x: 0, y: 0 });
    expect(c.shapeMenu(0, 0).items.some((i) => typeof i === 'object' && 'check' in i && i.check)).toBe(false);
  });
});

describe('mind topic moves', async () => {
  const { moveTopic, toggleCollapse, isWithin, topicBox } = await import('../diagrams/mind');
  const tree: MindTopic = { id: 'r', t: 'R', c: [{ id: 'a', t: 'A', c: [{ id: 'a1', t: 'A1', c: [] }] }, { id: 'b', t: 'B', c: [] }] };
  it('re-parents a subtree and refuses cycles / the root', () => {
    const t = moveTopic(tree, 'a', 'b');
    expect(t.c.map((x) => x.id)).toEqual(['b']);
    expect(t.c[0].c[0].c[0].id).toBe('a1');
    expect(moveTopic(tree, 'a', 'a1')).toBe(tree);
    expect(moveTopic(tree, 'r', 'b')).toBe(tree);
    expect(isWithin(tree, 'a', 'a1')).toBe(true);
  });
  it('folds branches and anchors topic boxes', () => {
    const f = toggleCollapse(tree, 'a');
    expect(f.c[0].collapsed).toBe(true);
    expect(toggleCollapse(f, 'a').c[0].collapsed).toBeUndefined();
    expect(toggleCollapse(tree, 'b')).toBe(tree); // leaves don't fold
    expect(topicBox(tree, 'right', 'a1')).toMatchObject({ w: expect.any(Number), h: 28 });
  });
});

describe('sequence hit testing', async () => {
  const { rowIndexAt, partAt, seqBox } = await import('../diagrams/seqEdit');
  const { partX, seqRows } = await import('../diagrams/seq');
  it('maps drop points to rows and lifelines', () => {
    const rows = seqRows(q).rows;
    expect(rowIndexAt(q, 0)).toBe(0);
    expect(rowIndexAt(q, rows[0].y + 5)).toBe(1);
    expect(rowIndexAt(q, 9999)).toBe(3);
    expect(partAt(q, partX(1) + 20)).toBe(1);
    expect(partAt(q, partX(2) + 200)).toBeNull();
    expect(seqBox(q, { kind: 'm', i: 9 })).toBeNull();
  });
});

describe('selection-level ops', async () => {
  const { Controller } = await import('../engine/controller');
  const board = () => {
    const c = new Controller(false);
    c.store.load({ format: 'king.board', version: 1, kind: 'canvas', nodes: [
      { id: 'a', k: 'shape', shape: 'rect', x: 0, y: 0, w: 100, h: 60, t: 'A' },
      { id: 'b', k: 'shape', shape: 'rect', x: 300, y: 0, w: 100, h: 60, t: 'B' },
    ], edges: [{ id: 'e', a: 'a', b: 'b' }] }, 'd');
    return c;
  };
  it('groups a multi-selection into a frame and deletes it in one undoable step', () => {
    const c = board();
    c.select(['a', 'b']);
    c.groupSelection();
    const f = c.store.peekAll().find((n) => n.k === 'frame')!;
    expect(membersOf(c.store.peekAll(), f)).toHaveLength(2);
    c.select(['a', 'b']);
    c.deleteSelection();
    expect(c.store.peekAll().map((n) => n.k)).toEqual(['frame']);
    expect(c.store.edges.peek()).toHaveLength(0);
    c.store.undo();
    expect(c.store.peekAll()).toHaveLength(3);
    expect(c.store.edges.peek()).toHaveLength(1);
  });
  it('edits edges: label, dash, direction', () => {
    const c = board();
    c.edgeLabel('e', ' yes ');
    c.edgeToggleDash('e');
    c.edgeFlip('e');
    expect(c.store.edges.peek()[0]).toEqual({ id: 'e', a: 'b', b: 'a', l: 'yes', dash: true });
    c.edgeLabel('e', '');
    c.edgeToggleDash('e');
    expect(c.store.edges.peek()[0]).toEqual({ id: 'e', a: 'b', b: 'a' });
  });
  it('typing starts editing the selection with the typed key', () => {
    const c = board();
    expect(c.editSelection('x')).toBe(false);
    c.select(['a']);
    expect(c.editSelection('x')).toBe(true);
    expect(c.store.editing.peek()).toEqual({ id: 'a', seed: 'x' });
  });
  it('draws a sequence message at a height', () => {
    const c = board();
    c.place('seq', { x: 0, y: 0 });
    const id = c.store.selection.peek()[0];
    c.seqInsertMsgAt(id, 1, 1, 0);
    const n = c.store.get(id)!;
    expect(n.k === 'seq' && n.seq.msgs[0]).toEqual([1, 1, '消息']);
    expect(c.store.seqSel.peek()).toMatchObject({ kind: 'm', i: 0 });
  });
});
