// Native find bar inside CodeMirror: yellow matches, orange current match, selected and scrolled to 1/3.
// Project search (`editor.reveal`) reuses the same highlights with the search's Aa / ab / .* options.
import { EditorSelection, StateEffect, StateField, type EditorState, type Range, type Text } from '@codemirror/state';
import { Decoration, EditorView, type DecorationSet } from '@codemirror/view';
import { SearchQuery, setSearchQuery } from '@codemirror/search';
import type { FindResult, RevealRequest } from '../bridge/schema';
import { wrapIndex } from '../shared/find';

interface FindOptions { caseSensitive: boolean; wholeWord: boolean; regexp: boolean }
interface Match { from: number; to: number }
interface FindState { query: string; opts: FindOptions; index: number; matches: Match[] }
const plain: FindOptions = { caseSensitive: false, wholeWord: false, regexp: false };
const setFind = StateEffect.define<{ query: string; opts?: FindOptions; index: number; at?: Match } | null>();
const empty: FindState = { query: '', opts: plain, index: 0, matches: [] };

function searchQuery(query: string, opts: FindOptions): SearchQuery {
  // `literal` keeps backslashes as typed (no \n / \t unescaping) for non-regex searches.
  return new SearchQuery({ search: query, ...opts, literal: !opts.regexp });
}

function matchesIn(state: EditorState | Text, query: string, opts: FindOptions = plain): Match[] {
  const out: Match[] = [];
  if (!query) return out;
  const q = searchQuery(query, opts);
  if (!q.valid) return out;
  const cur = q.getCursor(state);
  for (let r = cur.next(); !r.done; r = cur.next()) {
    if (r.value.to > r.value.from) out.push({ from: r.value.from, to: r.value.to });
    if (out.length >= 20000) break;
  }
  return out;
}

const hit = Decoration.mark({ class: 'cm-fh' });
const curHit = Decoration.mark({ class: 'cm-fh cur' });

export const findField = StateField.define<FindState>({
  create: () => empty,
  update(v, tr) {
    for (const e of tr.effects) {
      if (e.is(setFind)) {
        if (!e.value) return empty;
        const opts = e.value.opts ?? plain;
        let matches = matchesIn(tr.state, e.value.query, opts);
        let index = wrapIndex(e.value.index, matches.length);
        const at = e.value.at;
        if (at) {
          // The revealed match is current even when CodeMirror's regex dialect disagrees with the search.
          index = matches.findIndex((m) => m.from === at.from);
          if (index < 0) {
            matches = [...matches, at].sort((a, b) => a.from - b.from);
            index = matches.findIndex((m) => m.from === at.from);
          }
        }
        return { query: e.value.query, opts, index, matches };
      }
    }
    if (tr.docChanged && v.query) {
      const matches = matchesIn(tr.state, v.query, v.opts);
      return { ...v, matches, index: wrapIndex(v.index, matches.length) };
    }
    return v;
  },
  provide: (f) => EditorView.decorations.from(f, (v): DecorationSet => {
    const ranges: Range<Decoration>[] = v.matches.map((m, i) => (i === v.index ? curHit : hit).range(m.from, m.to));
    return Decoration.set(ranges, true);
  }),
});

export function runFind(view: EditorView, query: string, index: number): FindResult {
  const matches = matchesIn(view.state, query);
  const i = wrapIndex(index, matches.length);
  const m = matches[i];
  view.dispatch({
    effects: [
      setFind.of({ query, index: i }),
      setSearchQuery.of(new SearchQuery({ search: query })),
      ...(m ? [EditorView.scrollIntoView(m.from, { y: 'start', yMargin: Math.round(view.dom.clientHeight / 3) })] : []),
    ],
    ...(m ? { selection: EditorSelection.single(m.from, m.to) } : {}),
  });
  return { count: matches.length, index: i };
}

export function clearFind(view: EditorView): void {
  view.dispatch({ effects: [setFind.of(null), flashLine.of(null)] });
}

// ---------- project search reveal ----------

const flashLine = StateEffect.define<number | null>();
const flashDeco = Decoration.line({ class: 'cm-reveal-line' });
const flashField = StateField.define<DecorationSet>({
  create: () => Decoration.none,
  update(v, tr) {
    for (const e of tr.effects) {
      if (e.is(flashLine)) return e.value === null ? Decoration.none : Decoration.set([flashDeco.range(e.value)]);
    }
    return tr.docChanged ? Decoration.none : v;
  },
  provide: (f) => EditorView.decorations.from(f),
});
export const revealExtensions = [flashField];
let flashTimer: ReturnType<typeof setTimeout> | undefined;

/** Locates the match: exact line/column when the text there agrees, else the n-th occurrence. */
function locate(doc: Text, r: RevealRequest, approximate: boolean): Match | null {
  if (!approximate && r.line >= 1 && r.line <= doc.lines) {
    const from = doc.line(r.line).from + r.column;
    const to = Math.min(from + r.length, doc.length);
    if (from <= doc.length && doc.sliceString(from, to).toLowerCase() === r.text.toLowerCase()) return { from, to };
  }
  const all = matchesIn(doc, r.text);
  return all.length ? all[wrapIndex(r.occurrence, all.length)] : null;
}

/** Selects the match, centers it, highlights every match of the search and flashes its line. */
export function revealMatch(view: EditorView, r: RevealRequest, approximate: boolean): FindResult {
  const at = locate(view.state.doc, r, approximate);
  if (!at) return { count: 0, index: 0 };
  const opts: FindOptions = { caseSensitive: r.caseSensitive, wholeWord: r.wholeWord, regexp: r.regex };
  const lineStart = view.state.doc.lineAt(at.from).from;
  view.dispatch({
    selection: EditorSelection.single(at.from, at.to),
    effects: [
      setFind.of({ query: r.query, opts, index: 0, at }),
      setSearchQuery.of(searchQuery(r.query, opts)),
      flashLine.of(lineStart),
      EditorView.scrollIntoView(at.from, { y: 'center' }),
    ],
  });
  if (flashTimer) clearTimeout(flashTimer);
  flashTimer = setTimeout(() => view.dispatch({ effects: flashLine.of(null) }), 1600);
  const st = view.state.field(findField);
  return { count: st.matches.length, index: st.index };
}
