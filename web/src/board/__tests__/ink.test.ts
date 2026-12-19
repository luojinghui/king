import { describe, expect, it } from 'vitest';
import type { BoardNode, InkNode, InkPoint } from '../../bridge/schema';
import { Controller } from '../engine/controller';
import { boxOf, membersOf } from '../engine/geometry';
import { erases, finishPoints, inkGeometry, inkStyle } from '../engine/ink';
import { dockItems } from '../engine/tools';
import { parseBoard, serializeBoard } from '../io/schema';
import { isKnown } from '../model';

const stroke: InkNode = {
  id: 'p', k: 'ink', x: 20, y: 25, ...inkStyle({}), points: [[0, 0], [50, 0], [50, 50]],
};
const marker: InkNode = { ...stroke, id: 'h', ...inkStyle({ brush: 'marker' }) };
const frame: BoardNode = { k: 'frame', id: 'f', x: 0, y: 0, w: 80, h: 80, title: 'A', color: 'blue' };

describe('ink geometry', () => {
  it('bounds include negative samples, line caps and dots', () => {
    expect(boxOf(stroke)).toEqual({ x: 18, y: 23, w: 54, h: 54 });
    expect(boxOf({ ...marker, points: [[-30, -5]] })).toEqual({ x: -20, y: 10, w: 20, h: 20 });
    expect(inkGeometry([[0, 0]]).d).toBe('M0,0l0 0');
  });
  it('filters jitter and compresses a long straight stroke without losing the corner or ends', () => {
    const points: InkPoint[] = Array.from({ length: 1000 }, (_, i) => [i, i % 2 ? .05 : 0]);
    points.push([1000, 0], [1000, 60]);
    expect(finishPoints(points, 1)).toEqual([[0, 0], [1000, 0], [1000, 60]]);
    expect(finishPoints([[0, 0]], .25)).toEqual([[0, 0]]);
  });
  it('hits fast crossings, round caps and taps, but not empty interiors', () => {
    expect(erases(stroke, { x: 40, y: -50 }, { x: 40, y: 150 }, 5)).toBe(true);
    expect(erases(stroke, { x: 30, y: 45 }, { x: 50, y: 60 }, 10)).toBe(false);
    expect(erases(stroke, { x: 8, y: 25 }, { x: 8, y: 25 }, 10)).toBe(true);
    expect(erases({ ...marker, points: [[0, 0]] }, { x: 1, y: 25 }, { x: 1, y: 25 }, 10)).toBe(true);
    expect(erases(stroke, { x: 8, y: 25 }, { x: 8, y: 25 }, 5)).toBe(false);
  });
});

describe('ink documents', () => {
  it('round trips v1 strokes and other nodes without changing samples or layer order', () => {
    const raw = { format: 'king.board', version: 1, kind: 'canvas', nodes: [frame, marker, stroke], edges: [] };
    const { doc, warnings } = parseBoard(JSON.stringify(raw));
    expect(warnings).toEqual([]);
    expect(JSON.parse(serializeBoard(doc))).toEqual(raw);
  });
  it('repairs partially invalid input and keeps unusable nodes invisible but lossless', () => {
    const bad = { ...stroke, id: 'bad', points: [['oops'], [null, 1]], extra: 'retain' };
    const nodes = [bad, { ...marker, width: -1, opacity: 2, color: 'url(bad)', points: [[0, 0], {}, [1, 2, 3]] }];
    const { doc, warnings } = parseBoard(JSON.stringify({ version: 1, format: 'king.board', nodes }));
    expect(warnings).toHaveLength(2);
    expect(doc.nodes[0]).toEqual(bad);
    expect(isKnown(doc.nodes[0])).toBe(false);
    expect(boxOf(doc.nodes[0])).toBeNull();
    expect(doc.nodes[1]).toEqual({ ...marker, points: [[0, 0]] });
  });
});

describe('ink tools and history', () => {
  it('does not offer drawing tools or accept tool commands on flow or read-only boards', () => {
    const ctl = new Controller(false), s = ctl.store;
    for (const [canvas, ro] of [[true, true], [false, false], [true, false]]) {
      s.kind.value = canvas ? 'canvas' : 'flow';
      s.readOnly.value = ro;
      const enabled = canvas && !ro;
      for (const tool of ['brush', 'eraser'] as const) {
        ctl.setTool(tool);
        expect(s.tool.value === tool).toBe(enabled);
        expect(dockItems(canvas, ro, true).some((i) => i?.tool === tool)).toBe(enabled);
      }
    }
  });
  it('selects from layers, edits only the selected stroke and does not create links', () => {
    const ctl = new Controller(false), s = ctl.store;
    s.add(stroke); s.add(marker);
    ctl.select(['p']); ctl.setTool('brush');
    expect(s.selection.value).toEqual([]);
    ctl.select(['p']);
    expect(s.tool.value).toBe('select');
    ctl.patchNode('p', { width: 6, color: 'red', opacity: .7 });
    expect(s.get('p')).toMatchObject({ width: 6, color: 'red', opacity: .7 });
    expect(ctl.ink.value.pen).toEqual(inkStyle({}));
    expect(ctl.uiState().layers.map((l) => l.label)).toEqual(['钢笔 1', '荧光笔 2']);
    ctl.link('p', 'h');
    ctl.connect('p', 'h');
    ctl.connectNew('p', 'r');
    expect(s.edges.value).toEqual([]);
    s.undo();
    expect(s.get('p')).toEqual(stroke);
  });
  it('moves only fully enclosed ink with the frame and never expands the frame for a crossing stroke', () => {
    const ctl = new Controller(false), s = ctl.store;
    s.add(frame); s.add(stroke); s.add(marker);
    const all = s.peekAll();
    expect(membersOf(all, frame)).toEqual([stroke]);
    ctl.absorbIntoFrames(['h']);
    expect(s.get('f')).toEqual(frame);
    s.tx('move', () => s.moveTo(new Map<string, BoardNode>([['p', stroke], ['f', frame]]), 5, 10));
    expect(s.get('p')).toMatchObject({ x: 25, y: 35 });
    expect((s.get('p') as InkNode).points).toBe(stroke.points);
    s.undo();
    expect(s.peekAll()).toEqual(all);
  });
  it('erases a sweep atomically, ignores empty sweeps, blocks writes and history in read-only mode', () => {
    const ctl = new Controller(false), s = ctl.store;
    s.add(stroke); s.add(frame); s.add(marker);
    s.remove(['p', 'h']); s.remove([]);
    expect(s.peekAll()).toEqual([frame]);
    s.undo();
    expect(s.peekAll()).toEqual([stroke, frame, marker]);
    s.readOnly.value = true;
    ctl.patchNode('p', { color: 'green' }); s.redo(); s.remove(['h']); s.undo();
    expect(s.peekAll()).toEqual([stroke, frame, marker]);
    s.readOnly.value = false;
    s.redo();
    expect(s.peekAll()).toEqual([frame]);
  });
});
