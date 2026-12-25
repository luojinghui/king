// Board surface entry (Resources/Web/board.js). Mounts on #board, speaks the bridge protocol (src/bridge/schema.ts).
import { render } from 'preact';
import { batch } from '@preact/signals';
import type { FindResult } from '../bridge/schema';
import { refKey } from '../bridge/schema';
import { Board } from './Board';
import { BoardContext, Controller } from './engine/controller';
import { screenToWorld } from './engine/camera';
import { parseBoard, serializeBoard } from './io/schema';
import { listen, log, post, transport, type Incoming } from './port';
import { applyTheme } from './theme';
import { injectStyles } from './styles';
import { installMock } from './mock';
import { applyPrefs } from './engine/prefs';
import { setUiLang } from '../shared/i18n';

export function handle(ctl: Controller, msg: Incoming): unknown {
  const s = ctl.store;
  switch (msg.type) {
    case 'doc.load': {
      if (msg.kind !== 'board') return undefined;
      setUiLang(msg.locale);
      applyTheme(msg.theme, msg.dark);
      let parsed;
      try { parsed = parseBoard(msg.text, /\.kflow$/i.test(msg.fileName) ? 'flow' : 'canvas'); } catch (e) {
        log('error', `board: cannot parse ${msg.fileName}: ${(e as Error).message}`);
        return undefined;
      }
      parsed.warnings.forEach((w) => log('warn', `board: ${w}`));
      ctl.cancelInk?.();
      ctl.flushSave();
      s.readOnly.value = msg.readOnly;
      s.setCards(msg.cards);
      s.load(parsed.doc, msg.id);
      if (!parsed.doc.camera) requestAnimationFrame(() => { if (!ctl.cancelInk && s.docId === msg.id) ctl.fitAll(0.9); });
      return undefined;
    }
    case 'theme.set': applyTheme(msg.theme, msg.dark); return undefined;
    case 'board.prefs': applyPrefs(msg); return undefined;
    case 'find.run': return ctl.runFind(msg.query, msg.index) satisfies FindResult;
    case 'find.clear': ctl.clearFind(); return undefined;
    case 'board.refUpdated': s.card(msg.key).value = msg.card; return undefined;
    case 'board.refMoved': s.card(refKey(msg.to)).value = msg.card; s.rewriteRef(msg.from, msg.to); return undefined;
    case 'board.insertRefs': ctl.insertCards(msg.cards, msg.at ?? 'right'); return undefined;
    case 'board.drop': {
      const r = ctl.canvasEl?.getBoundingClientRect() ?? { left: 0, top: 0 };
      const p = screenToWorld(s.camera.peek(), msg.clientX - r.left, msg.clientY - r.top);
      ctl.insertCards(msg.cards, { x: p.x - 110, y: p.y - 40 });
      return undefined;
    }
    case 'board.command': {
      if (ctl.cancelInk) return undefined;
      // Native forwards ⌘Z / ⇧⌘Z / ⌘A / ⌘⌫ (the menu would otherwise swallow them). While text is being
      // edited they act on the text field instead of the board.
      const el = document.activeElement as HTMLElement | null;
      const typing = !!el && (el.isContentEditable || (el instanceof HTMLInputElement && el.type !== 'range') || el.tagName === 'TEXTAREA');
      if (typing && (msg.command === 'undo' || msg.command === 'redo' || msg.command === 'selectAll')) {
        document.execCommand(msg.command);
        return undefined;
      }
      if (typing && msg.command === 'delete') return undefined;
      switch (msg.command) {
        case 'fitAll': ctl.fitAll(); break;
        case 'zoomIn': ctl.zoomBy(0.1); break;
        case 'zoomOut': ctl.zoomBy(-0.1); break;
        case 'undo': s.undo(); break;
        case 'redo': s.redo(); break;
        case 'delete': ctl.deleteSelection(); break;
        case 'selectAll': ctl.selectAll(); break;
        case 'fitFrame': ctl.fitFrameToContent(); break;
      }
      return undefined;
    }
    case 'doc.requestText': return { text: serializeBoard(s.toDocument()) };
    // ---- board extensions (see model.ts BoardExtIn) ----
    case 'board.select': ctl.select(msg.ids, { fit: msg.fit }); return undefined;
    case 'board.updateNode':
      if (msg.patch.dir && Object.keys(msg.patch).length === 1) s.setMindDir(msg.id, msg.patch.dir);
      else ctl.patchNode(msg.id, msg.patch);
      return undefined;
    case 'board.setTool': ctl.setTool(msg.tool); return undefined;
    case 'board.magnify': {
      if (ctl.cancelInk) return undefined;
      // Native sends web-view coordinates; the canvas may be offset inside the page.
      const r = ctl.canvasEl?.getBoundingClientRect() ?? { left: 0, top: 0 };
      ctl.magnify(msg.scale, msg.x - r.left, msg.y - r.top);
      return undefined;
    }
    case 'board.drawer': {
      // Legacy `query: '.html'` (old 「嵌入网页」) maps to the 网页 filter.
      const web = msg.query === '.html';
      s.drawer.value = { ...s.drawer.peek(), open: msg.open, scope: msg.scope ?? s.drawer.peek().scope, query: web ? '' : msg.query ?? '', ...(web ? { filter: 'web' as const } : {}) };
      return undefined;
    }
    default: return undefined;
  }
}

export function boot() {
  injectStyles();
  applyTheme('paper', matchMedia?.('(prefers-color-scheme: dark)').matches ?? false);
  let root = document.getElementById('board');
  if (!root) { root = document.createElement('div'); root.id = 'board'; document.body.appendChild(root); }
  const ctl = new Controller();
  listen((m) => handle(ctl, m));
  const dev = !transport();
  if (dev) installMock(() => applyDevParams(ctl));
  render(<BoardContext.Provider value={ctl}><Board /></BoardContext.Provider>, root);
  addEventListener('pagehide', () => { ctl.cancelInk?.(); ctl.flushSave(); });
  post({ v: 1, type: 'ready', surface: 'board' });
  (window as unknown as { __board: Controller }).__board = ctl;
}

/**
 * Dev-page scene params: drawer=library|project, drawerFilter=web, sel=<id>, topic=<id>, seq=p0|m1 (with sel),
 * tray=1|0, add=flow@x,y;todo@x,y, convert=<flow id>, shapemenu=1, find=<q>, empty-card states.
 */
function applyDevParams(ctl: Controller) {
  const q = new URLSearchParams(location.search);
  requestAnimationFrame(() => requestAnimationFrame(() => {
    const s = ctl.store;
    batch(() => {
      const dr = q.get('drawer');
      if (dr) s.drawer.value = { open: true, scope: dr === 'project' ? 'project' : 'library', query: '' };
      const sel = q.get('sel');
      if (sel) ctl.select(sel.split(','));
      const topic = q.get('topic');
      if (sel && topic) ctl.mindSelect(sel, topic);
      const tray = q.get('tray');
      if (tray) ctl.toggleDiagramTray(tray === '1');
      const df = q.get('drawerFilter');
      if (df) s.drawer.value = { ...s.drawer.peek(), filter: df as 'web' };
      for (const spec of (q.get('add') ?? '').split(';').filter(Boolean)) {
        const [tool, at = '0,0'] = spec.split('@');
        const [x, y] = at.split(',').map(Number);
        ctl.place(tool as 'flow', { x, y });
      }
      const conv = q.get('convert');
      if (conv) ctl.convertFlow(conv);
      const seq = q.get('seq');
      if (sel && seq) ctl.seqSelect(sel, seq[0] as 'p' | 'm', +seq.slice(1));
      for (const state of ['missing', 'trashed'] as const) {
        for (const id of (q.get(state) ?? '').split(',').filter(Boolean)) {
          const n = s.get(id);
          if (n?.k !== 'card' && n?.k !== 'html') continue;
          const sig = s.card(refKey(n.ref));
          if (sig.peek()) sig.value = { ...sig.peek()!, missing: state };
        }
      }
    });
    const f = q.get('find');
    if (f) ctl.runFind(f, 0);
    const z = q.get('fit');
    if (z) ctl.fitAll(+z);
    if (q.get('shapemenu')) setTimeout(() => (document.querySelector('[data-tool="shape"]') as HTMLElement | null)?.click(), 300);
  }));
}

boot();
