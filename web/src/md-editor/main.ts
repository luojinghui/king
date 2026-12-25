// King Markdown surface: Milkdown Crepe for reading and WYSIWYG editing (spec/v7/04-documents.md).
//
// Two host protocols:
//  * v1 bridge (bridge/PROTOCOL.md): native sends `doc.load` etc. through `window.king.receive`.
//  * legacy v6 (MarkdownEditorView.swift): the page sets `window.__foInit = { markdown, centered, anchor }`
//    and listens on `webkit.messageHandlers.fileone` for { type: 'ready' | 'change' | 'link' }; it calls
//    `__foGetMarkdown`, `__foGetAnchor`, `__foSetCentered`, `__foScrollToHeading`.
import { Crepe } from '@milkdown/crepe';
import { editorViewCtx } from '@milkdown/kit/core';
import { Plugin, PluginKey, TextSelection } from '@milkdown/kit/prose/state';
import { undo, redo, undoDepth, redoDepth } from '@milkdown/kit/prose/history';
import { Decoration, DecorationSet, type EditorView } from '@milkdown/kit/prose/view';
import { $prose } from '@milkdown/kit/utils';
import '@milkdown/crepe/theme/common/prosemirror.css';
import '@milkdown/crepe/theme/common/reset.css';
import '@milkdown/crepe/theme/common/block-edit.css';
import '@milkdown/crepe/theme/common/code-mirror.css';
import '@milkdown/crepe/theme/common/cursor.css';
import '@milkdown/crepe/theme/common/image-block.css';
import '@milkdown/crepe/theme/common/link-tooltip.css';
import '@milkdown/crepe/theme/common/list-item.css';
import '@milkdown/crepe/theme/common/placeholder.css';
import '@milkdown/crepe/theme/common/toolbar.css';
import '@milkdown/crepe/theme/common/table.css';
import '@milkdown/crepe/theme/frame.css';
import '../tokens/base.css';
import './md.css';

import type { DocHeader, OutlineItem, SaveResult, ThemeKey } from '../bridge/schema';
import { kingWindow, type IncomingMessage } from '../bridge/bridge';
import { bootSurface, ensureElement, setZoom } from '../shared/boot';
import { applyTheme, isThemeKey } from '../tokens';
import { DomFinder } from '../shared/find';
import { debounce, throttle } from '../shared/debounce';
import { setUiLang, tr } from '../shared/i18n';

interface Anchor { index: number; offset: number; text: string; y: number }
interface LegacyInit { markdown: string; centered?: boolean; anchor?: Anchor | null }

declare global {
  interface Window {
    __foInit?: LegacyInit;
    __foGetMarkdown?: () => string;
    __foGetAnchor?: () => Anchor | null;
    __foSetCentered?: (on: boolean) => void;
    __foScrollToHeading?: (index: number) => void;
    kingMd?: MdApi;
  }
}

/** Small JS API for dev pages and debugging (`window.kingMd`). */
interface MdApi { load(text: string, editing?: boolean): Promise<void>; text(): string; editing(): boolean }

const legacyInit = window.__foInit;
const legacy = !!legacyInit;
const bridge = bootSurface('md-editor', { legacy });
const legacyPost = (m: unknown) => { try { kingWindow().webkit?.messageHandlers?.fileone?.postMessage(m); } catch { /* not hosted */ } };

// ---------- layout: .king-page > header.docmeta + .cover + #editor ----------
document.body.classList.add('king-md', legacy ? 'legacy' : 'v1');
const editorEl = ensureElement('editor');
const page = document.createElement('div');
page.className = 'king-page';
editorEl.parentElement!.insertBefore(page, editorEl);
const headerEl = document.createElement('div');
headerEl.className = 'docmeta';
headerEl.hidden = true;
const coverEl = document.createElement('div');
coverEl.className = 'cover-hero';
coverEl.hidden = true;
page.append(headerEl, coverEl, editorEl);

// ---------- state ----------
let crepe: Crepe | null = null;
let view: EditorView | null = null;
let loadSeq = 0;
let docId = '';
let rev = '';
let original = '';
/** Serialization of the untouched document: matching it means "no edits" (byte-identical saves). */
let baseline: string | null = null;
let editing = false;
let outlinePos: number[] = [];

const current = (): string => {
  if (!crepe || baseline === null) return original;
  const md = crepe.getMarkdown();
  return md === baseline ? original : md;
};

// ---------- theme / zoom ----------
let themeKey: ThemeKey = 'paper';
const media = window.matchMedia?.('(prefers-color-scheme: dark)');
if (legacy) {
  // v6 hosts follow the system appearance.
  applyTheme('paper', !!media?.matches);
  media?.addEventListener?.('change', (e) => applyTheme('paper', e.matches));
  if (legacyInit!.centered) document.body.classList.add('reader');
} else {
  applyTheme(themeKey, false);
}

// ---------- scroll anchors (shared with the v6 preview) ----------
const fingerprint = (text: string | undefined) => (text || '').replace(/\s+/g, '').slice(0, 32);
// Top-level document nodes, not DOM children: ProseMirror also puts widget decorations at the top level.
const topBlocks = (): { el: HTMLElement; text: string }[] => {
  if (!view) return [];
  const out: { el: HTMLElement; text: string }[] = [];
  const v = view;
  v.state.doc.forEach((node, offset) => {
    const dom = v.nodeDOM(offset);
    if (dom && dom.nodeType === 1) out.push({ el: dom as HTMLElement, text: node.textContent });
  });
  return out;
};

function findBlock(a: Anchor): HTMLElement | null {
  const blocks = topBlocks();
  if (!blocks.length || a.index == null) return null;
  const want = (a.text || '').slice(0, 16);
  if (want) {
    for (let d = 0; d < 24; d++) {
      for (const i of d ? [a.index - d, a.index + d] : [a.index]) {
        const b = blocks[i];
        if (b && fingerprint(b.text).includes(want)) return b.el;
      }
    }
  }
  return blocks[Math.min(a.index, blocks.length - 1)]?.el || null;
}

function topAnchor(): Anchor | null {
  const blocks = topBlocks();
  for (let i = 0; i < blocks.length; i++) {
    const r = blocks[i].el.getBoundingClientRect();
    if (r.bottom > 1) return { index: i, offset: Math.max(0, -r.top), text: fingerprint(blocks[i].text), y: window.scrollY };
  }
  return null;
}

function scrollToAnchor(a: Anchor | null | undefined): HTMLElement | null {
  if (!a) return null;
  const el = findBlock(a);
  if (!el) { window.scrollTo(0, a.y || 0); return null; }
  const top = el.getBoundingClientRect().top + window.scrollY;
  window.scrollTo(0, top + Math.min(a.offset || 0, el.offsetHeight));
  return el;
}

/** Caret at the start of the first visible block, without scrolling to it. */
function placeCaret(el: HTMLElement | null) {
  const v = view;
  if (!v) return;
  let pos = 0;
  try {
    const r = (el || v.dom).getBoundingClientRect();
    const hit = v.posAtCoords({ left: r.left + 2, top: Math.max(r.top, 0) + 4 });
    if (hit) pos = hit.pos; else if (el) pos = v.posAtDOM(el, 0);
  } catch { /* layout not ready */ }
  try {
    const sel = TextSelection.near(v.state.doc.resolve(Math.min(pos, v.state.doc.content.size)));
    v.dispatch(v.state.tr.setSelection(sel));
  } catch { /* empty doc */ }
  v.dom.focus({ preventScroll: true });
}

// ---------- outline / ui.state ----------
function outline(): OutlineItem[] {
  const items: OutlineItem[] = [];
  outlinePos = [];
  view?.state.doc.descendants((node, pos) => {
    if (node.type.name === 'heading') {
      const level = Number(node.attrs.level) || 1;
      if (level <= 3) { items.push({ level, text: node.textContent, index: items.length }); outlinePos.push(pos); }
      return false;
    }
    return node.type.name !== 'code_block';
  });
  return items;
}

function headingEl(index: number): HTMLElement | null {
  if (!view) return null;
  if (outlinePos.length === 0) outline();
  const pos = outlinePos[index];
  return pos == null ? null : (view.nodeDOM(pos) as HTMLElement | null);
}

const emitUIState = debounce(() => {
  if (legacy || !view) return;
  bridge.post({
    v: 1, type: 'ui.state', canUndo: undoDepth(view.state) > 0, canRedo: redoDepth(view.state) > 0,
    selection: [], outline: outline(), dirty: current() !== original,
  });
}, 200);

// ---------- find ----------
const finder = new DomFinder(
  () => editorEl.querySelector('.ProseMirror'),
  (el) => !!el.closest('.milkdown-block-handle, .tools, .milkdown-code-block .cm-gutters'),
);
const refreshFind = debounce(() => finder.refresh(), 250);

// ---------- changes ----------
const emitChanged = debounce(() => {
  if (legacy) legacyPost({ type: 'change', markdown: current() });
  else { const text = current(); bridge.post({ v: 1, type: 'doc.changed', id: docId, text, dirty: text !== original }); }
}, legacy ? 150 : 300);

function onMarkdownUpdated() {
  emitChanged();
  emitUIState();
  if (finder.active) refreshFind();
}

// ---------- title placeholder ----------
/** New documents start with an empty H1: show the default title there until the user types one. */
const titlePlaceholder = $prose(() => new Plugin({
  key: new PluginKey('KING_TITLE_PLACEHOLDER'),
  props: {
    decorations: (state) => {
      const first = state.doc.firstChild;
      if (first?.type.name !== 'heading' || first.attrs.level !== 1 || first.content.size > 0) return null;
      return DecorationSet.create(state.doc, [
        Decoration.node(0, first.nodeSize, { class: 'king-title-placeholder', 'data-title': tr('Untitled', '未命名文档') }),
      ]);
    },
  },
}));

// ---------- mount ----------
async function mount(text: string, anchor?: Anchor | null): Promise<void> {
  const seq = ++loadSeq;
  emitChanged.flush();
  if (crepe) {
    const old = crepe;
    crepe = null; view = null; baseline = null;
    try { await old.destroy(); } catch { /* already gone */ }
  }
  editorEl.innerHTML = '';
  finder.clear();
  original = text;
  baseline = null;
  const c = new Crepe({
    root: editorEl,
    defaultValue: text,
    preserveSource: true,
    features: { [Crepe.Feature.Latex]: false, [Crepe.Feature.AI]: false, [Crepe.Feature.TopBar]: false },
    featureConfigs: { [Crepe.Feature.Placeholder]: { text: legacy ? 'Type / for commands' : tr('Type / to insert', '输入 / 插入内容'), mode: 'doc' } },
  });
  if (!legacy) c.editor.use(titlePlaceholder);
  c.on((l) => l.markdownUpdated(() => { if (c === crepe && baseline !== null) onMarkdownUpdated(); }));
  crepe = c;
  if (anchor) editorEl.style.visibility = 'hidden';
  try {
    await c.create();
  } catch (e) {
    editorEl.style.visibility = '';
    if (!legacy) bridge.post({ v: 1, type: 'log', level: 'error', message: 'md-editor: ' + String(e) });
    return;
  }
  if (seq !== loadSeq) { c.destroy().catch(() => {}); return; }
  c.editor.action((ctx) => { view = ctx.get(editorViewCtx); });
  baseline = c.getMarkdown();
  c.setReadonly(!editing);
  const el = scrollToAnchor(anchor);
  // Code blocks and images settle a frame later; re-apply once before showing the editor.
  await new Promise<void>((r) => requestAnimationFrame(() => r()));
  const settled = scrollToAnchor(anchor) || el;
  editorEl.style.visibility = '';
  if (editing) placeCaret(settled);
  emitUIState();
}

function setEditing(on: boolean) {
  editing = on;
  document.body.classList.toggle('editing', on);
  crepe?.setReadonly(!on);
  if (on) placeCaret(findBlock(topAnchor() ?? { index: 0, offset: 0, text: '', y: 0 }));
  else (document.activeElement as HTMLElement | null)?.blur?.();
}

function setHeader(h: DocHeader | undefined) {
  headerEl.hidden = !h;
  if (h) {
    headerEl.textContent = '';
    const clock = document.createElement('span');
    clock.className = 'clock';
    clock.textContent = '🕒';
    const meta = document.createElement('span');
    meta.textContent = h.meta;
    const flag = document.createElement('span');
    flag.className = 'editing-flag';
    flag.textContent = h.editingLabel || tr('Editing · drafts autosave', '编辑中 · 自动保存草稿');
    headerEl.append(clock, meta, flag);
  }
  coverEl.hidden = !h?.cover;
  if (h?.cover) {
    const c = h.cover.trim();
    coverEl.style.background = /^(#|rgb|hsl|linear-gradient|radial-gradient|conic-gradient)/.test(c) ? c : `center / cover no-repeat url("${c.replace(/"/g, '%22')}")`;
  }
}

function setReadingWidth(px: number | undefined) {
  if (px && px > 200) document.documentElement.style.setProperty('--reading-width', `${px}px`);
}

/** Native UI floating over the bottom of the page (the AI input): the text scrolls under it, and this
 *  much extra room keeps the document's end reachable above it. */
function setBottomInset(px: number | undefined) {
  if (px === undefined || !(px >= 0)) return;
  document.documentElement.style.setProperty('--bottom-inset', `${Math.round(px)}px`);
}

// ---------- save ----------
async function save(): Promise<void> {
  if (legacy || !crepe || !editing) return;
  emitChanged.flush();
  const text = current();
  try {
    const res = await bridge.request<SaveResult>({ v: 1, type: 'doc.save', id: docId, text, rev });
    if (res?.ok) {
      if (res.rev) rev = res.rev;
      original = text;
      baseline = crepe.getMarkdown();
      emitUIState();
    }
  } catch (e) {
    bridge.post({ v: 1, type: 'log', level: 'error', message: 'doc.save failed: ' + String(e) });
  }
}

// ---------- v1 messages ----------
bridge.onMessage((msg: IncomingMessage) => {
  switch (msg.type) {
    case 'doc.load': {
      if (msg.kind !== 'markdown') return undefined;
      setUiLang(msg.locale);
      docId = msg.id; rev = msg.rev;
      if (isThemeKey(msg.theme)) themeKey = msg.theme;
      applyTheme(themeKey, msg.dark);
      setZoom(msg.zoom);
      setReadingWidth(msg.readingWidth);
      setHeader(msg.header);
      editing = (msg.editing ?? !msg.readOnly) && !msg.readOnly;
      document.body.classList.toggle('editing', editing);
      let anchor: Anchor | null = null;
      try { anchor = msg.anchor ? JSON.parse(msg.anchor) : null; } catch { anchor = null; }
      return mount(msg.text, anchor).then(() => true);
    }
    case 'theme.set': if (isThemeKey(msg.theme)) themeKey = msg.theme; applyTheme(themeKey, msg.dark); return true;
    case 'zoom.set': { const a = topAnchor(); setZoom(msg.zoom); if (a && window.scrollY > 0) scrollToAnchor(a); return true; }
    case 'mode.set': setEditing(msg.editing); return true;
    case 'find.run': return finder.run(msg.query, msg.index);
    case 'find.clear': finder.clear(); return true;
    case 'outline.goto': headingEl(msg.index)?.scrollIntoView({ block: 'start', behavior: 'smooth' }); return true;
    case 'doc.requestText': emitChanged.flush(); return { text: current() };
    case 'editor.options':
      setReadingWidth(msg.readingWidth);
      setBottomInset(msg.bottomInset);
      if (msg.centered !== undefined) window.__foSetCentered?.(msg.centered);
      return true;
    case 'editor.command': {
      const v = view;
      switch (msg.command) {
        case 'undo': if (v) undo(v.state, v.dispatch); break;
        case 'redo': if (v) redo(v.state, v.dispatch); break;
        case 'save': return save().then(() => true);
        case 'focus': v?.focus(); break;
        case 'selectAll': if (v) v.dispatch(v.state.tr.setSelection(TextSelection.create(v.state.doc, 0, v.state.doc.content.size))); break;
        default: break;
      }
      return true;
    }
    default: return undefined;
  }
});

// ---------- scroll reporting (v1) ----------
const reportScroll = throttle(() => {
  if (legacy || !view) return;
  const a = topAnchor();
  bridge.post({ v: 1, type: 'scroll', anchor: a ? JSON.stringify(a) : '', y: window.scrollY });
}, 250);
window.addEventListener('scroll', () => reportScroll(), { passive: true });

// ---------- keys & links ----------
document.addEventListener('keydown', (e) => {
  if (legacy) return;
  if (e.metaKey && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 's') { e.preventDefault(); save(); }
}, true);

// Links are edited, not followed. In v1 reading mode a click opens them; while editing, ⌘-click.
document.addEventListener('click', (e) => {
  const a = (e.target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
  if (!a || !editorEl.contains(a)) return;
  e.preventDefault();
  if (legacy) { if (e.metaKey) legacyPost({ type: 'link', href: a.href }); return; }
  if (!editing || e.metaKey) bridge.post({ v: 1, type: 'link.open', href: a.getAttribute('href') || a.href });
}, true);

// ---------- legacy v6 globals ----------
window.__foGetMarkdown = () => current();
window.__foGetAnchor = () => topAnchor();
window.__foSetCentered = (on: boolean) => {
  if (document.body.classList.contains('reader') === !!on) return;
  const a = topAnchor();
  document.body.classList.toggle('reader', !!on);
  if (a && window.scrollY > 0) scrollToAnchor(a);
};
window.__foScrollToHeading = (index: number) => {
  const hs = editorEl.querySelectorAll('.ProseMirror h1, .ProseMirror h2, .ProseMirror h3, .ProseMirror h4, .ProseMirror h5, .ProseMirror h6');
  (hs[index] as HTMLElement | undefined)?.scrollIntoView({ block: 'start' });
};
window.kingMd = {
  load: (text, ed = true) => { editing = ed; document.body.classList.toggle('editing', ed); return mount(text); },
  text: () => current(),
  editing: () => editing,
};

// ---------- start ----------
if (legacy) {
  editing = true; // v6 only hosts this page for editing
  document.body.classList.add('editing');
  mount(legacyInit!.markdown, legacyInit!.anchor).finally(() => legacyPost({ type: 'ready' }));
} else {
  bridge.post({ v: 1, type: 'ready', surface: 'md-editor' });
}
