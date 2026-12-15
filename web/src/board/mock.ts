// Dev-only native stand-in (web/dev/board.html): answers files.list / asset.resolve, logs outgoing
// messages and drives doc.load / theme.set from URL params or the dev panel (window.kingDev).
import type { BoardDocument, FileListItem, ThemeKey } from '../bridge/schema';
import { refKey } from '../bridge/schema';
import { win, type Incoming, type Outgoing } from './port';
import canvasDoc from './fixtures/canvas.json';
import flowDoc from './fixtures/flow.json';
import { CARD_MAP, LIBRARY_FILES, PROJECT_FILES, resolveCard } from './fixtures/cards';

export type FixtureName = 'canvas' | 'flow' | 'empty' | 'stress';

export function fixture(name: FixtureName): BoardDocument {
  if (name === 'flow') return flowDoc as unknown as BoardDocument;
  if (name === 'empty') return { format: 'king.board', version: 1, kind: 'canvas', nodes: [], edges: [] };
  if (name === 'stress') return stressDoc();
  return canvasDoc as unknown as BoardDocument;
}

/** 500 nodes incl. 50 cards and 5 html embeds (spec/v7/06-canvas.md §6 performance target). */
export function stressDoc(): BoardDocument {
  const nodes: BoardDocument['nodes'] = [];
  const edges: BoardDocument['edges'] = [];
  const refs = Object.values(CARD_MAP).map((c) => c.ref);
  const html = refs.find((r) => r.path.endsWith('.html'))!;
  const others = refs.filter((r) => r !== html);
  const colors = ['yellow', 'green', 'pink', 'blue', 'violet'] as const;
  for (let i = 0; i < 500; i++) {
    const col = i % 25, row = Math.floor(i / 25);
    const x = col * 420, y = row * 380;
    const id = `n${i}`;
    if (i % 100 === 0) nodes.push({ id, k: 'html', x, y, ref: html });
    else if (i % 10 === 5) nodes.push({ id, k: 'card', x, y, ref: others[i % others.length] });
    else if (i % 7 === 0) nodes.push({ id, k: 'frame', x: x - 20, y: y - 20, w: 400, h: 340, title: `分组 ${i}`, color: 'teal' });
    else nodes.push({ id, k: 'sticky', x, y, t: `便签 ${i}`, color: colors[i % 5] });
    if (i > 0 && i % 3 === 0) edges.push({ id: `e${i}`, a: `n${i - 1}`, b: id, l: i % 9 === 0 ? `连线 ${i}` : undefined });
  }
  return { format: 'king.board', version: 1, kind: 'canvas', nodes, edges: edges.map((e) => (e.l ? e : { id: e.id, a: e.a, b: e.b })) };
}

interface KingDev {
  load(name: FixtureName): void; theme(theme: ThemeKey, dark: boolean): void;
  send(msg: unknown): Promise<unknown>; state: DevState;
}
interface DevState { board: FixtureName; theme: ThemeKey; dark: boolean; sent: Outgoing[] }

export function installMock(onReady?: (send: (m: Incoming) => Promise<unknown>) => void) {
  const q = new URLSearchParams(location.search);
  const state: DevState = {
    board: (q.get('board') as FixtureName) || 'canvas',
    theme: (q.get('theme') as ThemeKey) || 'paper',
    dark: q.get('dark') === '1',
    sent: [],
  };
  const send = (m: Incoming) => win().king!.receive!(m);
  const load = (name: FixtureName) => {
    state.board = name;
    void send({
      v: 1, type: 'doc.load', id: `dev:${name}`, kind: 'board', text: JSON.stringify(fixture(name)), readOnly: false,
      fileName: name === 'flow' ? '路线规划.kflow' : '产品构思.kcanvas', theme: state.theme, dark: state.dark, zoom: 1, rev: '1', cards: CARD_MAP,
    });
  };
  const transport = {
    postMessage(msg: unknown): unknown {
      const m = msg as Outgoing;
      state.sent.push(m);
      if (state.sent.length > 200) state.sent.shift();
      switch (m.type) {
        case 'ready': setTimeout(() => { load(state.board); onReady?.(send); }, 0); return undefined;
        case 'files.list': {
          const src: FileListItem[] = m.scope === 'project' ? PROJECT_FILES : LIBRARY_FILES;
          return Promise.resolve(src);
        }
        case 'files.create': {
          const type = m.kind === 'canvas' ? 'canvas' : m.kind;
          return Promise.resolve({
            ref: { scope: 'library', id: `mock-${Date.now()}`, path: m.name }, name: m.name, title: m.name.replace(/\.[^.]+$/, ''),
            type, accent: 'blue', pinned: false, modified: new Date().toISOString(), relTime: '刚刚',
          });
        }
        case 'asset.resolve': return Promise.resolve(Object.fromEntries(m.refs.map((r) => [refKey(r), resolveCard(r)])));
        case 'board.changed': console.info('[mock] board.changed', m.doc.nodes.length, 'nodes', 'camera', JSON.stringify(m.doc.camera)); return undefined;
        case 'ui.state': (window as unknown as { __ui: unknown }).__ui = m; return undefined;
        case 'log': console[m.level === 'error' ? 'error' : 'info']('[board]', m.message); return undefined;
        default: console.info('[mock]', m.type, m); return undefined;
      }
    },
  };
  const w = win();
  w.king = w.king || {};
  w.king.__transport = transport;
  const dev: KingDev = {
    load, state, send: (m) => send(m as Incoming),
    theme(theme, dark) { state.theme = theme; state.dark = dark; void send({ v: 1, type: 'theme.set', theme, dark }); },
  };
  (window as unknown as { kingDev: KingDev }).kingDev = dev;
}
