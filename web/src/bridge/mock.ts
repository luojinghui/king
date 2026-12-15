// In-memory stand-in for the native side, for browser dev pages (web/dev/*.html) and manual testing.
// Installs `webkit.messageHandlers.king` (returns Promises like WKScriptMessageHandlerWithReply) and
// exposes `window.kingMock` to drive the surface: `kingMock.send({ v:1, type:'doc.load', ... })`.
import type { CardData, FileListItem, FileRef, FileType, WebToNative } from './schema';
import { refKey } from './schema';
import { kingWindow, type IncomingMessage } from './bridge';

export interface KingMock {
  /** Every message the page posted, oldest first. */
  log: WebToNative[];
  /** Deliver a native -> web message; resolves with the page's reply. */
  send(msg: IncomingMessage): Promise<unknown>;
  /** Observe posted messages of a type ('*' for all). */
  on(type: string, cb: (msg: WebToNative) => void): () => void;
  /** Saved texts by doc id (from `doc.save`). */
  saved: Record<string, string>;
  /** Make the next `doc.save` fail with this error. */
  failNextSave?: string;
  quiet: boolean;
}


const FILES: [string, FileType][] = [
  ['产品设计/2026/路线规划.md', 'md'], ['产品设计/2026/架构说明.pdf', 'pdf'], ['产品设计/调研/竞品.md', 'md'],
  ['读书笔记/慢思考.md', 'md'], ['素材/hero.png', 'png'], ['xy-web/src/pages/index.html', 'html'],
  ['xy-web/package.json', 'json'], ['xy-web/styles/main.css', 'css'], ['路线规划.kflow', 'flow'],
];

const typeOf = (p: string): FileType => FILES.find(([q]) => q === p)?.[1] ?? 'other';
const fakeCard = (ref: FileRef): CardData => {
  const name = ref.path.split('/').pop() || ref.path;
  return {
    ref, name, title: name.replace(/\.[^.]+$/, ''), type: typeOf(ref.path), accent: 'blue', pinned: false,
    modified: new Date().toISOString(), relTime: '刚刚', excerpt: 'Mock excerpt for ' + name,
  };
};

export function installMockBridge(): KingMock {
  const w = kingWindow();
  if (w.kingMock) return w.kingMock as KingMock;
  const listeners = new Map<string, Set<(m: WebToNative) => void>>();
  let rev = 1;
  const mock: KingMock = {
    log: [], saved: {}, quiet: false,
    send: (msg) => {
      if (!mock.quiet) console.debug('[king mock] native → web', msg.type, msg);
      const k = kingWindow().king;
      return k?.receive ? k.receive(msg) : Promise.reject(new Error('window.king not installed'));
    },
    on(type, cb) {
      if (!listeners.has(type)) listeners.set(type, new Set());
      listeners.get(type)!.add(cb);
      return () => listeners.get(type)!.delete(cb);
    },
  };
  const reply = (msg: WebToNative): unknown => {
    switch (msg.type) {
      case 'doc.save': {
        if (mock.failNextSave) { const error = mock.failNextSave; mock.failNextSave = undefined; return { ok: false, error }; }
        mock.saved[msg.id] = msg.text;
        return { ok: true, rev: String(++rev) };
      }
      case 'files.list': {
        const q = msg.query.toLowerCase();
        return FILES.filter(([p]) => p.toLowerCase().includes(q)).map(([p, type]): FileListItem => ({
          ref: msg.scope === 'library' ? { scope: 'library', id: 'id-' + p, path: p } : { scope: 'project', project: 'xy-web', path: p },
          name: p.split('/').pop()!, type, accent: 'blue', group: p.split('/').slice(0, -1).join(' / ') || '文库',
        }));
      }
      case 'asset.resolve':
        return Object.fromEntries(msg.refs.map((r) => [refKey(r), fakeCard(r)]));
      default:
        return undefined;
    }
  };
  const handler = {
    postMessage(raw: unknown) {
      const msg = raw as WebToNative;
      mock.log.push(msg);
      if (!mock.quiet) console.debug('[king mock] web → native', msg.type, msg);
      for (const k of [msg.type, '*']) listeners.get(k)?.forEach((cb) => cb(msg));
      return Promise.resolve(reply(msg));
    },
  };
  w.webkit = w.webkit || {};
  w.webkit.messageHandlers = { ...(w.webkit.messageHandlers || {}), king: handler };
  w.kingMock = mock;
  return mock;
}
