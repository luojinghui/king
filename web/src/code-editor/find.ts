// Native find bar inside CodeMirror: yellow matches, orange current match, selected and scrolled to 1/3.
import { EditorSelection, StateEffect, StateField, type Range } from '@codemirror/state';
import { Decoration, EditorView, type DecorationSet } from '@codemirror/view';
import { SearchCursor, SearchQuery, setSearchQuery } from '@codemirror/search';
import type { FindResult } from '../bridge/schema';
import { wrapIndex } from '../shared/find';

interface FindState { query: string; index: number; matches: { from: number; to: number }[] }
const setFind = StateEffect.define<{ query: string; index: number } | null>();
const empty: FindState = { query: '', index: 0, matches: [] };

function matchesIn(doc: EditorView['state']['doc'], query: string) {
  const out: { from: number; to: number }[] = [];
  if (!query) return out;
  const cur = new SearchCursor(doc, query, 0, doc.length, (s) => s.toLowerCase());
  for (let r = cur.next(); !r.done; r = cur.next()) out.push({ from: cur.value.from, to: cur.value.to });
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
        const matches = matchesIn(tr.state.doc, e.value.query);
        return { query: e.value.query, index: wrapIndex(e.value.index, matches.length), matches };
      }
    }
    if (tr.docChanged && v.query) {
      const matches = matchesIn(tr.state.doc, v.query);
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
  const matches = matchesIn(view.state.doc, query);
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
  view.dispatch({ effects: setFind.of(null) });
}
