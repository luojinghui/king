// King code surface: CodeMirror 6 for viewing (readOnly) and editing source files
// (spec/v7/04-documents.md §1, 03-projects.md §3). Protocol: bridge/PROTOCOL.md.
import { EditorState, Compartment, type Extension, type Text } from '@codemirror/state';
import {
  EditorView, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter, highlightSpecialChars,
  drawSelection, dropCursor, rectangularSelection,
} from '@codemirror/view';
import { defaultKeymap, history, historyKeymap, indentWithTab, undo, redo, undoDepth, redoDepth, selectAll } from '@codemirror/commands';
import { indentOnInput, bracketMatching, syntaxHighlighting, indentUnit } from '@codemirror/language';
import { search, searchKeymap, openSearchPanel, highlightSelectionMatches } from '@codemirror/search';
import { closeBrackets, closeBracketsKeymap } from '@codemirror/autocomplete';
import '../tokens/base.css';
import './code.css';

import type { SaveResult, ThemeKey } from '../bridge/schema';
import type { IncomingMessage } from '../bridge/bridge';
import { bootSurface, detectLineSeparator, ensureElement, setZoom } from '../shared/boot';
import { applyTheme, isThemeKey } from '../tokens';
import { debounce } from '../shared/debounce';
import { formatJSON, validateJSON, type JsonError } from '../shared/json-format';
import { wantsSplit } from '../shared/html-preview';
import { resolveLanguage, defaultSoftWrap, type LangId } from './lang';
import { languageExtension } from './languages';
import { kingHighlight, kingTheme } from './theme';
import { findField, runFind, clearFind, revealMatch, revealExtensions } from './find';
import { setUiLang, tr } from '../shared/i18n';
import { jsonErrorField, jsonErrorDecorations, setJsonError, formatDraft } from './json';
import { HtmlSplit } from './split';

declare global {
  interface Window { kingCode?: CodeApi }
}
/** Small JS API for dev pages and debugging (`window.kingCode`). */
interface CodeApi { view: () => EditorView; text: () => string; format: () => JsonError | null; language: () => LangId }

const bridge = bootSurface('code-editor');

// ---------- layout ----------
const app = ensureElement('app');
app.classList.add('king-code');
const main = document.createElement('div');
main.className = 'code-main';
const pane = document.createElement('div');
pane.className = 'code-pane';
main.append(pane);
const status = document.createElement('div');
status.className = 'json-status';
status.hidden = true;
app.append(main, status);

// ---------- state ----------
let docId = '';
let rev = '';
let language: LangId = 'text';
let fileReadOnly = true;
let editing = false;
let softWrap: boolean | undefined;
let formatOnView = false;
let baseURL: string | undefined;
let themeKey: ThemeKey = 'paper';
/** Exact text as loaded (or last saved): returned unchanged when the draft has no edits. */
let original = '';
/** Doc the editor was loaded with; `doc.eq(loadedDoc)` means "no edits". */
let loadedDoc: Text | null = null;
/** True when the view shows a formatted rendering of `original` (JSON format-on-view). */
let displayFormatted = false;

const langC = new Compartment();
const readOnlyC = new Compartment();
const wrapC = new Compartment();
const darkC = new Compartment();
const lineSepC = new Compartment();

const draftText = (): string => {
  const st = view.state;
  if (displayFormatted || (loadedDoc && st.doc.eq(loadedDoc))) return original;
  return st.sliceDoc();
};
const isDirty = () => draftText() !== original;

// ---------- emitters ----------
const emitChanged = debounce(() => {
  if (!docId) return;
  const text = draftText();
  bridge.post({ v: 1, type: 'doc.changed', id: docId, text, dirty: text !== original });
}, 300);

const emitUIState = debounce(() => {
  const st = view.state;
  const head = st.selection.main.head;
  const line = st.doc.lineAt(head);
  const err = st.field(jsonErrorField);
  bridge.post({
    v: 1, type: 'ui.state', canUndo: undoDepth(st) > 0, canRedo: redoDepth(st) > 0, selection: [],
    cursor: { line: line.number, col: head - line.from + 1, selections: st.selection.ranges.length },
    dirty: isDirty(), jsonError: err ? { message: err.message, line: err.line, col: err.col } : null,
  });
}, 150);

const validate = debounce(() => {
  if (language !== 'json') return showError(null);
  // While editing, JS object-literal syntax is accepted (converted to JSON on format/save).
  const err = view.state.sliceDoc().trim() ? validateJSON(view.state.sliceDoc(), editing) : null;
  view.dispatch({ effects: setJsonError.of(err) });
  showError(err);
}, 300);

function showError(err: JsonError | null) {
  status.hidden = !err;
  if (!err) return;
  status.textContent = '';
  const b = document.createElement('b');
  b.textContent = tr('Invalid JSON', '无效 JSON');
  const loc = document.createElement('span');
  loc.className = 'loc';
  loc.textContent = tr(`Line ${err.line}, column ${err.col}`, `第 ${err.line} 行，第 ${err.col} 列`);
  const m = document.createElement('span');
  m.textContent = err.message;
  status.append(b, loc, m);
  status.onclick = () => {
    const pos = Math.min(err.offset, view.state.doc.length);
    view.dispatch({ selection: { anchor: pos }, effects: EditorView.scrollIntoView(pos, { y: 'center' }) });
    view.focus();
  };
}

// ---------- save / format ----------
async function save(): Promise<boolean> {
  if (!editing || !docId) return false;
  emitChanged.cancel();
  const text = draftText();
  try {
    const res = await bridge.request<SaveResult>({ v: 1, type: 'doc.save', id: docId, text, rev });
    if (res?.ok) {
      if (res.rev) rev = res.rev;
      original = text;
      loadedDoc = view.state.doc;
      emitUIState();
      return true;
    }
    if (res?.error) bridge.post({ v: 1, type: 'log', level: 'warn', message: 'doc.save: ' + res.error });
  } catch (e) {
    bridge.post({ v: 1, type: 'log', level: 'error', message: 'doc.save failed: ' + String(e) });
  }
  return false;
}

function format(): JsonError | null {
  if (language !== 'json' || !editing) return null;
  const err = formatDraft(view);
  showError(err);
  return err;
}

function openReplace(v: EditorView): boolean {
  openSearchPanel(v);
  requestAnimationFrame(() => (v.dom.querySelector('.cm-search input[name=replace]') as HTMLInputElement | null)?.focus());
  return true;
}

const kingKeys = keymap.of([
  { key: 'Mod-s', preventDefault: true, run: () => { save(); return true; } },
  { key: 'Shift-Alt-f', preventDefault: true, run: () => { format(); return true; } },
  { key: 'Mod-Alt-f', preventDefault: true, run: openReplace },
]);

// ---------- editor ----------
function extensions(lang: LangId, lineSep: string | undefined): Extension[] {
  return [
    kingKeys,
    lineNumbers(), highlightActiveLineGutter(), highlightSpecialChars(), history(), drawSelection(), dropCursor(),
    EditorState.allowMultipleSelections.of(true),
    // ⌥-click adds a cursor (spec); ⌥⇧-drag makes a rectangular selection.
    EditorView.clickAddsSelectionRange.of((e) => e.altKey && !e.shiftKey),
    rectangularSelection({ eventFilter: (e) => e.altKey && e.shiftKey }),
    indentOnInput(), indentUnit.of('  '), EditorState.tabSize.of(4),
    syntaxHighlighting(kingHighlight), bracketMatching(), closeBrackets(),
    highlightActiveLine(), highlightSelectionMatches(),
    search({ top: true }),
    keymap.of([...closeBracketsKeymap, ...defaultKeymap, ...searchKeymap, ...historyKeymap, indentWithTab]),
    langC.of(languageExtension(lang)),
    readOnlyC.of(readOnlyExt()),
    wrapC.of(wrapExt(lang)),
    darkC.of(EditorView.darkTheme.of(document.documentElement.classList.contains('dark'))),
    lineSepC.of(lineSep ? EditorState.lineSeparator.of(lineSep) : []),
    findField, revealExtensions, jsonErrorField, jsonErrorDecorations,
    kingTheme,
    EditorView.contentAttributes.of({ spellcheck: 'false', autocorrect: 'off', autocapitalize: 'off' }),
    EditorView.updateListener.of((u) => {
      if (u.docChanged) {
        emitChanged();
        if (language === 'json') validate();
        if (split.enabled) split.schedule(u.state.sliceDoc());
      }
      if (u.docChanged || u.selectionSet) emitUIState();
    }),
  ];
}

const readOnlyExt = (): Extension => [EditorState.readOnly.of(!editing), EditorView.editable.of(editing)];
const wrapExt = (lang: LangId): Extension => ((softWrap ?? defaultSoftWrap(lang)) ? EditorView.lineWrapping : []);

const view = new EditorView({ parent: pane, state: EditorState.create({ doc: '', extensions: extensions('text', undefined) }) });
const split = new HtmlSplit(main, pane, (href) => bridge.post({ v: 1, type: 'link.open', href }));

/** Text shown in the editor: JSON is pretty-printed while viewing when formatOnView is on and valid. */
function displayText(): { text: string; formatted: boolean } {
  if (!editing && formatOnView && language === 'json') {
    const r = formatJSON(original);
    if (r.ok) return { text: r.text, formatted: r.text !== original };
  }
  return { text: original, formatted: false };
}

function rebuild(keepScroll = false) {
  const { text, formatted } = displayText();
  const top = view.scrollDOM.scrollTop;
  const sep = detectLineSeparator(text);
  view.setState(EditorState.create({ doc: text, extensions: extensions(language, sep) }));
  displayFormatted = formatted;
  loadedDoc = view.state.doc;
  if (keepScroll) view.scrollDOM.scrollTop = top;
  validate.cancel();
  if (language === 'json') {
    const err = text.trim() ? validateJSON(text, editing) : null;
    view.dispatch({ effects: setJsonError.of(err) });
    showError(err);
  } else showError(null);
  split.enable(wantsSplit(language, editing), view.state.sliceDoc(), baseURL);
  emitUIState();
}

function setEditing(on: boolean) {
  const next = on && !fileReadOnly;
  if (next === editing) return;
  editing = next;
  document.body.classList.toggle('editing', editing);
  if (displayFormatted || (formatOnView && language === 'json')) {
    // Switching between the formatted rendering and the raw draft.
    if (!isDirty()) { rebuild(); if (editing) view.focus(); return; }
  }
  view.dispatch({ effects: readOnlyC.reconfigure(readOnlyExt()) });
  split.enable(wantsSplit(language, editing), view.state.sliceDoc(), baseURL);
  if (editing) view.focus();
  emitUIState();
}

// ---------- messages ----------
bridge.onMessage((msg: IncomingMessage) => {
  switch (msg.type) {
    case 'doc.load': {
      if (msg.kind !== 'code') return undefined;
      setUiLang(msg.locale);
      emitChanged.flush(); // previous document's pending draft
      docId = msg.id; rev = msg.rev;
      original = msg.text;
      language = resolveLanguage(msg.language, msg.fileName);
      fileReadOnly = msg.readOnly;
      editing = (msg.editing ?? !msg.readOnly) && !msg.readOnly;
      softWrap = msg.softWrap;
      formatOnView = !!msg.formatOnView;
      baseURL = msg.baseURL;
      document.body.classList.toggle('editing', editing);
      document.body.dataset.language = language;
      if (isThemeKey(msg.theme)) themeKey = msg.theme;
      applyTheme(themeKey, msg.dark);
      setZoom(msg.zoom);
      rebuild();
      view.scrollDOM.scrollTop = 0;
      if (editing && msg.autoFocus) view.focus();
      return true;
    }
    case 'theme.set':
      if (isThemeKey(msg.theme)) themeKey = msg.theme;
      applyTheme(themeKey, msg.dark);
      view.dispatch({ effects: darkC.reconfigure(EditorView.darkTheme.of(msg.dark)) });
      return true;
    case 'zoom.set': setZoom(msg.zoom); view.requestMeasure(); return true;
    case 'mode.set': setEditing(msg.editing); return true;
    case 'find.run': return runFind(view, msg.query, msg.index);
    case 'find.clear': clearFind(view); return true;
    case 'editor.reveal': return revealMatch(view, msg, displayFormatted);
    case 'doc.requestText': emitChanged.flush(); return { text: draftText() };
    case 'editor.options':
      if (msg.softWrap !== undefined) { softWrap = msg.softWrap; view.dispatch({ effects: wrapC.reconfigure(wrapExt(language)) }); }
      if (msg.formatOnView !== undefined && msg.formatOnView !== formatOnView) {
        formatOnView = msg.formatOnView;
        if (!editing && language === 'json') rebuild(true);
      }
      return true;
    case 'editor.command':
      switch (msg.command) {
        case 'format': return format() ?? true;
        case 'undo': undo(view); break;
        case 'redo': redo(view); break;
        case 'find': openSearchPanel(view); break;
        case 'replace': openReplace(view); break;
        case 'selectAll': selectAll(view); break;
        case 'save': return save();
        case 'focus': view.focus(); break;
      }
      return true;
    default: return undefined;
  }
});

window.kingCode = { view: () => view, text: draftText, format, language: () => language };
bridge.post({ v: 1, type: 'ready', surface: 'code-editor' });
