// King diff surface (spec/v7/12-git.md §3): a read-only CodeMirror view of a whole-file diff.
// The document holds every line of both versions in order (deleted lines included, so ⌘F finds them);
// `kinds` says which lines were added or deleted. Old / new line numbers, word-level highlights,
// 仅看变更 folding, change navigation and an overview strip are drawn on top.
import { EditorState, Compartment, StateEffect, StateField, RangeSetBuilder, type Extension } from '@codemirror/state';
import {
  EditorView, Decoration, WidgetType, gutter, GutterMarker, highlightSpecialChars, drawSelection,
  keymap, type DecorationSet,
} from '@codemirror/view';
import { syntaxHighlighting } from '@codemirror/language';
import { defaultKeymap } from '@codemirror/commands';
import '../tokens/base.css';
import './diff.css';

import type { IncomingMessage } from '../bridge/bridge';
import type { DiffMode, DiffState } from '../bridge/ext';
import { bootSurface, ensureElement, setZoom } from '../shared/boot';
import { applyTheme, isThemeKey } from '../tokens';
import { resolveLanguage, defaultSoftWrap } from '../code-editor/lang';
import { languageExtension } from '../code-editor/languages';
import { kingHighlight, kingTheme } from '../code-editor/theme';
import { findField, runFind, clearFind } from '../code-editor/find';
import { buildModel, wordRanges, foldRanges, type DiffModel, type Chunk } from './model';
import { setUiLang, tr } from '../shared/i18n';

const bridge = bootSurface('diff-view');

const app = ensureElement('app');
app.classList.add('king-diff');
const pane = document.createElement('div');
pane.className = 'diff-pane';
const overview = document.createElement('div');
overview.className = 'diff-overview';
const viewportBox = document.createElement('div');
viewportBox.className = 'vp';
app.append(pane, overview);

// ---------- state ----------
let model: DiffModel = buildModel('');
let mode: DiffMode = 'full';
let current = -1;          // index into model.chunks
let docId = '';

const langC = new Compartment();
const wrapC = new Compartment();
const darkC = new Compartment();

// ---------- line decorations ----------
const addLine = Decoration.line({ class: 'cm-dl cm-dl-add' });
const delLine = Decoration.line({ class: 'cm-dl cm-dl-del' });
const word = Decoration.mark({ class: 'cm-dw' });

function lineDecorations(state: EditorState, lines: string[]): DecorationSet {
  const b = new RangeSetBuilder<Decoration>();
  const words = new Map<number, { from: number; to: number }[]>();
  for (const w of wordRanges(lines, model)) {
    const list = words.get(w.line) ?? [];
    list.push(w);
    words.set(w.line, list);
  }
  for (let l = 1; l <= state.doc.lines; l++) {
    const k = model.kinds[l - 1];
    if (k === ' ' || k === undefined) continue;
    const line = state.doc.line(l);
    b.add(line.from, line.from, k === '+' ? addLine : delLine);
    for (const w of words.get(l) ?? []) b.add(line.from + w.from, line.from + w.to, word);
  }
  return b.finish();
}

// ---------- folding (仅看变更) ----------
const setFolds = StateEffect.define<Chunk[]>();
const unfold = StateEffect.define<number>();   // fold start line

class FoldWidget extends WidgetType {
  constructor(readonly from: number, readonly to: number, readonly oldFrom: number, readonly newFrom: number) { super(); }
  eq(o: FoldWidget) { return o.from === this.from && o.to === this.to; }
  toDOM(view: EditorView) {
    const el = document.createElement('div');
    el.className = 'cm-diff-fold';
    const n = this.to - this.from + 1;
    el.innerHTML = '<svg viewBox="0 0 20 20"><path d="M6 4l4 4 4-4M6 16l4-4 4 4"/></svg>';
    const label = document.createElement('span');
    label.textContent = tr(`Show ${n} unchanged lines`, `展开 ${n} 行未变更`);
    const h = document.createElement('span');
    h.className = 'h';
    h.textContent = `@@ ${this.newFrom}–${this.newFrom + n - 1} @@`;
    el.append(label, h);
    el.onmousedown = (e) => { e.preventDefault(); view.dispatch({ effects: unfold.of(this.from) }); };
    return el;
  }
  ignoreEvent() { return false; }
}

interface FoldState { folds: Chunk[]; decos: DecorationSet }

function foldDecos(doc: EditorState['doc'], folds: Chunk[]): DecorationSet {
  if (!folds.length) return Decoration.none;
  const b = new RangeSetBuilder<Decoration>();
  for (const f of folds) {
    if (f.to > doc.lines) continue;
    b.add(doc.line(f.from).from, doc.line(f.to).to, Decoration.replace({
      widget: new FoldWidget(f.from, f.to, model.oldNo[f.from - 1], model.newNo[f.from - 1]), block: true,
    }));
  }
  return b.finish();
}

const foldField = StateField.define<FoldState>({
  create: () => ({ folds: [], decos: Decoration.none }),
  update(v, tr) {
    let folds = v.folds;
    for (const e of tr.effects) {
      if (e.is(setFolds)) folds = e.value;
      if (e.is(unfold)) folds = folds.filter((f) => f.from !== e.value);
    }
    return folds === v.folds ? v : { folds, decos: foldDecos(tr.state.doc, folds) };
  },
  provide: (f) => EditorView.decorations.from(f, (v) => v.decos),
});

// ---------- gutters ----------
class NumMarker extends GutterMarker {
  constructor(readonly text: string, readonly cls: string) { super(); }
  eq(o: NumMarker) { return o.text === this.text && o.cls === this.cls; }
  toDOM() { const s = document.createElement('span'); s.textContent = this.text; if (this.cls) s.className = this.cls; return s; }
}
const setCurrent = StateEffect.define<number>();
const curChanged = (u: { transactions: readonly { effects: readonly StateEffect<unknown>[] }[] }) =>
  u.transactions.some((t) => t.effects.some((e) => e.is(setCurrent) || e.is(setFolds)));

function lineClass(n: number): string {
  const k = model.kinds[n - 1];
  const ch = model.chunks[current];
  const cur = ch && n === ch.from ? ' cur' : '';
  return (k === '+' ? 'add' : k === '-' ? 'del' : '') + cur;
}

const numberGutter = (which: 'old' | 'new') => gutter({
  class: `cm-diff-num cm-diff-${which}`,
  lineMarker(view, line) {
    const n = view.state.doc.lineAt(line.from).number;
    const v = (which === 'old' ? model.oldNo : model.newNo)[n - 1];
    return new NumMarker(v ? String(v) : '', v ? lineClass(n) : '');
  },
  lineMarkerChange: curChanged,
  initialSpacer: () => new NumMarker('9999', ''),
});

const signGutter = gutter({
  class: 'cm-diff-sign',
  lineMarker(view, line) {
    const n = view.state.doc.lineAt(line.from).number;
    const k = model.kinds[n - 1];
    return new NumMarker(k === '+' ? '+' : k === '-' ? '−' : '', lineClass(n));
  },
  lineMarkerChange: curChanged,
  initialSpacer: () => new NumMarker('+', ''),
});

const diffTheme = EditorView.theme({
  '.cm-content': { padding: '10px 0 120px' },
  '.cm-line': { padding: '0 40px 0 6px' },
  '.cm-gutters': { backgroundColor: 'var(--win)' },
  '.cm-diff-num .cm-gutterElement': { minWidth: '44px', padding: '0 8px 0 4px', textAlign: 'right', fontSize: '0.9em' },
  '.cm-diff-sign .cm-gutterElement': { width: '18px', textAlign: 'center', padding: 0 },
});

// ---------- editor ----------
let lineDecoField: StateField<DecorationSet>;

function extensions(lang: ReturnType<typeof resolveLanguage>, lines: string[], dark: boolean): Extension[] {
  lineDecoField = StateField.define<DecorationSet>({
    create: (st) => lineDecorations(st, lines),
    update: (v) => v,
    provide: (f) => EditorView.decorations.from(f),
  });
  return [
    numberGutter('old'), numberGutter('new'), signGutter,
    highlightSpecialChars(), drawSelection(),
    EditorState.readOnly.of(true), EditorView.editable.of(false),
    syntaxHighlighting(kingHighlight),
    keymap.of(defaultKeymap),
    langC.of(languageExtension(lang)),
    wrapC.of(defaultSoftWrap(lang) ? EditorView.lineWrapping : []),
    darkC.of(EditorView.darkTheme.of(dark)),
    lineDecoField, foldField, findField,
    kingTheme, diffTheme,
    EditorView.contentAttributes.of({ spellcheck: 'false' }),
    EditorView.updateListener.of((u) => { if (u.geometryChanged || u.viewportChanged) drawViewport(); }),
  ];
}

const view = new EditorView({ parent: pane, state: EditorState.create({ doc: '' }) });
view.scrollDOM.addEventListener('scroll', () => { drawViewport(); trackCurrent(); }, { passive: true });

// ---------- overview strip ----------
function drawOverview() {
  overview.textContent = '';
  const total = Math.max(1, model.kinds.length);
  let i = 0;
  while (i < model.kinds.length) {
    const k = model.kinds[i];
    if (k === ' ') { i++; continue; }
    let j = i;
    while (j < model.kinds.length && model.kinds[j] === k) j++;
    const m = document.createElement('i');
    m.className = k === '+' ? 'a' : 'd';
    m.style.top = `${(i / total) * 100}%`;
    m.style.height = `${((j - i) / total) * 100}%`;
    overview.append(m);
    i = j;
  }
  overview.append(viewportBox);
  overview.hidden = !model.chunks.length;
  drawViewport();
}

function drawViewport() {
  const s = view.scrollDOM;
  if (s.scrollHeight <= 0) return;
  viewportBox.style.top = `${(s.scrollTop / s.scrollHeight) * 100}%`;
  viewportBox.style.height = `${Math.min(100, (s.clientHeight / s.scrollHeight) * 100)}%`;
}

overview.addEventListener('mousedown', (e) => {
  const r = overview.getBoundingClientRect();
  const frac = Math.min(1, Math.max(0, (e.clientY - r.top) / r.height));
  const line = Math.max(1, Math.min(view.state.doc.lines, Math.round(frac * view.state.doc.lines)));
  view.dispatch({ effects: EditorView.scrollIntoView(view.state.doc.line(line).from, { y: 'center' }) });
  e.preventDefault();
});

// ---------- navigation ----------
function postState(extra: Partial<DiffState> = {}): DiffState {
  const st: DiffState = { index: current >= 0 ? current + 1 : 0, total: model.chunks.length, ...extra };
  bridge.post({ v: 1, type: 'diff.state', index: st.index, total: st.total });
  return st;
}

function setCur(i: number, scroll: boolean) {
  current = i;
  view.dispatch({ effects: setCurrent.of(i) });
  const ch = model.chunks[i];
  if (scroll && ch) {
    const pos = view.state.doc.line(ch.from).from;
    view.dispatch({ effects: EditorView.scrollIntoView(pos, { y: 'start', yMargin: Math.round(view.dom.clientHeight / 4) }) });
  }
  postState();
}

function step(dir: 1 | -1): DiffState {
  const n = model.chunks.length;
  if (!n) return postState();
  const next = current + dir;
  if (next >= n) return postState({ atEnd: true });
  if (next < 0) return postState({ atStart: true });
  setCur(next, true);
  return { index: current + 1, total: n };
}

/** Scrolling by hand moves "current" to the first change in the upper part of the viewport. */
let tracking = true;
function trackCurrent() {
  if (!tracking || !model.chunks.length) return;
  const top = view.lineBlockAtHeight(view.scrollDOM.scrollTop + view.dom.clientHeight / 4);
  const line = view.state.doc.lineAt(top.from).number;
  let i = model.chunks.findIndex((c) => c.to >= line);
  if (i < 0) i = model.chunks.length - 1;
  if (i !== current) { current = i; view.dispatch({ effects: setCurrent.of(i) }); postState(); }
}

function applyMode(next: DiffMode) {
  mode = next;
  view.dispatch({ effects: setFolds.of(mode === 'changes' ? foldRanges(model) : []) });
  requestAnimationFrame(drawViewport);
}

// ---------- messages ----------
bridge.onMessage((msg: IncomingMessage) => {
  switch (msg.type) {
    case 'diff.load': {
      setUiLang(msg.locale);
      const top = view.scrollDOM.scrollTop;
      const sameDoc = msg.keepScroll && msg.id === docId;
      docId = msg.id;
      model = buildModel(msg.kinds);
      const lines = msg.text.split('\n');
      const lang = resolveLanguage(msg.language, msg.fileName);
      if (isThemeKey(msg.theme)) applyTheme(msg.theme, msg.dark);
      setZoom(msg.zoom);
      view.setState(EditorState.create({ doc: msg.text, extensions: extensions(lang, lines, msg.dark) }));
      mode = msg.mode;
      if (mode === 'changes') view.dispatch({ effects: setFolds.of(foldRanges(model)) });
      drawOverview();
      tracking = false;
      if (sameDoc) {
        view.scrollDOM.scrollTop = top;
        current = Math.min(Math.max(current, 0), model.chunks.length - 1);
        view.dispatch({ effects: setCurrent.of(current) });
        postState();
      } else {
        view.scrollDOM.scrollTop = 0;
        current = -1;
        if (model.chunks.length) setCur(0, model.chunks[0].from > 12); else postState();
      }
      requestAnimationFrame(() => { tracking = true; drawViewport(); });
      return true;
    }
    case 'diff.setMode': applyMode(msg.mode); return true;
    case 'diff.step': {
      tracking = false;
      const r = step(msg.dir);
      setTimeout(() => { tracking = true; }, 250);
      return r;
    }
    case 'theme.set':
      if (isThemeKey(msg.theme)) applyTheme(msg.theme, msg.dark);
      view.dispatch({ effects: darkC.reconfigure(EditorView.darkTheme.of(msg.dark)) });
      return true;
    case 'zoom.set': setZoom(msg.zoom); view.requestMeasure(); return true;
    case 'find.run': return runFind(view, msg.query, msg.index);
    case 'find.clear': clearFind(view); return true;
    default: return undefined;
  }
});

declare global { interface Window { kingDiff?: { view: () => EditorView; state: () => DiffState } } }
window.kingDiff = { view: () => view, state: () => ({ index: current + 1, total: model.chunks.length }) };
bridge.post({ v: 1, type: 'ready', surface: 'diff-view' });
