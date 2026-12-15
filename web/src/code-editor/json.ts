// JSON support: error location field (line tint + squiggle + status bar) and the format command.
import { StateEffect, StateField, type Range } from '@codemirror/state';
import { Decoration, EditorView } from '@codemirror/view';
import { formatJSON, type JsonError } from '../shared/json-format';

export const setJsonError = StateEffect.define<JsonError | null>();

export const jsonErrorField = StateField.define<JsonError | null>({
  create: () => null,
  update(v, tr) {
    for (const e of tr.effects) if (e.is(setJsonError)) return e.value;
    return tr.docChanged ? v && { ...v, offset: tr.changes.mapPos(v.offset) } : v;
  },
});

/** Line + character decorations for an error in a view (computed against the live doc). */
export const jsonErrorDecorations = EditorView.decorations.compute([jsonErrorField], (state) => {
  const err = state.field(jsonErrorField);
  if (!err) return Decoration.none;
  const pos = Math.min(err.offset, state.doc.length);
  const line = state.doc.lineAt(pos);
  const out: Range<Decoration>[] = [Decoration.line({ class: 'cm-json-error-line' }).range(line.from)];
  const end = Math.min(pos + 1, line.to);
  if (end > pos) out.push(Decoration.mark({ class: 'cm-json-error' }).range(pos, end));
  return Decoration.set(out, true);
});

/** Formats the draft in one undoable transaction. Returns the error when the JSON is invalid. */
export function formatDraft(view: EditorView, indent = 2): JsonError | null {
  const src = view.state.sliceDoc();
  const res = formatJSON(src, indent, true);
  if (!res.ok) {
    const pos = Math.min(res.error.offset, view.state.doc.length);
    view.dispatch({ effects: [setJsonError.of(res.error), EditorView.scrollIntoView(pos, { y: 'center' })], selection: { anchor: pos } });
    return res.error;
  }
  if (res.text !== src) {
    view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: res.text }, userEvent: 'format', effects: setJsonError.of(null) });
  } else view.dispatch({ effects: setJsonError.of(null) });
  return null;
}
