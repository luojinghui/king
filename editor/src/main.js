// Milkdown Crepe editor hosted by King's WKWebView.
// Swift loads milkdown.html with window.__foInit = { markdown, centered } and listens on
// webkit.messageHandlers.fileone for { type: 'ready' | 'change', markdown }.
import { Crepe } from '@milkdown/crepe';
import { editorViewCtx } from '@milkdown/kit/core';
import { TextSelection } from '@milkdown/kit/prose/state';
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
import './host.css';

const post = (m) => { try { window.webkit.messageHandlers.fileone.postMessage(m); } catch (e) {} };

const init = window.__foInit || { markdown: '' };
const original = init.markdown;
if (init.centered) document.body.classList.add('reader');

const crepe = new Crepe({
  root: '#editor',
  defaultValue: original,
  preserveSource: true,
  features: { [Crepe.Feature.Latex]: false, [Crepe.Feature.AI]: false, [Crepe.Feature.TopBar]: false },
  featureConfigs: {
    [Crepe.Feature.Placeholder]: { text: 'Type / for commands', mode: 'doc' },
  },
});

// The serialization of the untouched file. Matching it means "no edits", so Swift receives the
// original text back and the file stays byte-for-byte unchanged.
let baseline = null;
const current = () => {
  const md = crepe.getMarkdown();
  return md === baseline ? original : md;
};

let timer = null;
crepe.on((listener) => {
  listener.markdownUpdated(() => {
    if (baseline === null) return;
    clearTimeout(timer);
    timer = setTimeout(() => post({ type: 'change', markdown: current() }), 150);
  });
});

// --- Scroll position -------------------------------------------------------------------------
// The preview reports the top-level block at the top of its viewport ({ index, offset, text, y });
// the editor's top-level blocks follow the same order, and the text fingerprint finds the block
// when the two differ (raw HTML, images, etc.).
const fingerprint = (text) => (text || '').replace(/\s+/g, '').slice(0, 32);
// The document's top-level nodes, not the DOM children: ProseMirror also puts widget decorations
// (e.g. the cursor plugin's zero-height <div class="ProseMirror-widget">) at the top level, which
// would shift the indices and could be taken for the block at the top of the viewport.
let pmView = null;
const topBlocks = () => {
  if (!pmView) return [];
  const out = [];
  pmView.state.doc.forEach((node, offset) => {
    const dom = pmView.nodeDOM(offset);
    // Node text, not DOM text: block views add UI text such as a code block's language button.
    if (dom && dom.nodeType === 1) out.push({ el: dom, text: node.textContent });
  });
  return out;
};

function findBlock(a) {
  const blocks = topBlocks();
  if (!blocks.length || a.index == null) return null;
  const want = (a.text || '').slice(0, 16);
  if (want) {
    // Nearest block (by index) whose text contains the fingerprint.
    for (let d = 0; d < 24; d++) {
      for (const i of d ? [a.index - d, a.index + d] : [a.index]) {
        const b = blocks[i];
        if (b && fingerprint(b.text).includes(want)) return b.el;
      }
    }
  }
  return blocks[Math.min(a.index, blocks.length - 1)]?.el || null;
}

function topAnchor() {
  const blocks = topBlocks();
  for (let i = 0; i < blocks.length; i++) {
    const r = blocks[i].el.getBoundingClientRect();
    if (r.bottom > 1) return { index: i, offset: Math.max(0, -r.top), text: fingerprint(blocks[i].text), y: window.scrollY };
  }
  return null;
}

function scrollToAnchor(a) {
  if (!a) return null;
  const el = findBlock(a);
  if (!el) { window.scrollTo(0, a.y || 0); return null; }
  const top = el.getBoundingClientRect().top + window.scrollY;
  window.scrollTo(0, top + Math.min(a.offset || 0, el.offsetHeight));
  return el;
}

// Caret at the start of the first visible block, without scrolling to it.
function placeCaret(el) {
  crepe.editor.action((ctx) => {
    const view = ctx.get(editorViewCtx);
    let pos = 0;
    try {
      const r = (el || view.dom).getBoundingClientRect();
      const hit = view.posAtCoords({ left: r.left + 2, top: Math.max(r.top, 0) + 4 });
      if (hit) pos = hit.pos;
      else if (el) pos = view.posAtDOM(el, 0);
    } catch (e) {}
    try {
      const sel = TextSelection.near(view.state.doc.resolve(Math.min(pos, view.state.doc.content.size)));
      view.dispatch(view.state.tr.setSelection(sel));
    } catch (e) {}
    view.dom.focus({ preventScroll: true });
  });
}

const root = document.getElementById('editor');
if (init.anchor) root.style.visibility = 'hidden';

crepe.create().then(() => {
  crepe.editor.action((ctx) => { pmView = ctx.get(editorViewCtx); });
  baseline = crepe.getMarkdown();
  const anchor = init.anchor;
  const el = scrollToAnchor(anchor);
  // Code blocks and images settle a frame later; re-apply once before showing the editor.
  requestAnimationFrame(() => {
    const settled = scrollToAnchor(anchor) || el;
    root.style.visibility = '';
    placeCaret(settled);
    post({ type: 'ready' });
  });
}).catch(() => { root.style.visibility = ''; post({ type: 'ready' }); });

// Swift API.
window.__foGetMarkdown = () => (baseline === null ? original : current());
// The block at the top of the viewport, so the preview reopens at the same place.
window.__foGetAnchor = () => topAnchor();
// Switching the reading column reflows the page: keep the same block at the top.
window.__foSetCentered = (on) => {
  if (document.body.classList.contains('reader') === !!on) return;
  const a = topAnchor();
  document.body.classList.toggle('reader', !!on);
  if (a && window.scrollY > 0) scrollToAnchor(a);
};
window.__foScrollToHeading = (index) => {
  const hs = document.querySelectorAll('.ProseMirror h1, .ProseMirror h2, .ProseMirror h3, .ProseMirror h4, .ProseMirror h5, .ProseMirror h6');
  const el = hs[index];
  if (el) el.scrollIntoView({ block: 'start' });
};

// Links are edited, not followed. ⌘-click opens them through King.
document.addEventListener('click', (e) => {
  const a = e.target.closest && e.target.closest('a[href]');
  if (!a) return;
  e.preventDefault();
  if (e.metaKey) post({ type: 'link', href: a.href });
}, true);
