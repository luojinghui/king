// CodeMirror look from tokens (CSS variables set by applyTheme) and the prototype's code view
// (design/v7/index.html .codeedit: SF Mono 13 / 1.75, 56px gutter, accent caret).
import { EditorView } from '@codemirror/view';
import { HighlightStyle } from '@codemirror/language';
import { tags as t } from '@lezer/highlight';

export const kingHighlight = HighlightStyle.define([
  { tag: [t.keyword, t.controlKeyword, t.operatorKeyword, t.modifier, t.definitionKeyword, t.moduleKeyword, t.self, t.bool, t.null, t.atom], color: 'var(--hl-k)' },
  { tag: [t.string, t.special(t.string), t.regexp, t.attributeValue, t.character, t.url], color: 'var(--hl-s)' },
  { tag: [t.number, t.integer, t.float, t.unit, t.color], color: 'var(--hl-n)' },
  { tag: [t.propertyName, t.typeName, t.className, t.tagName, t.attributeName, t.labelName, t.namespace,
    t.function(t.variableName), t.function(t.propertyName), t.definition(t.propertyName)], color: 'var(--hl-b)' },
  { tag: [t.comment, t.lineComment, t.blockComment, t.docComment, t.meta, t.processingInstruction], color: 'var(--hl-c)', fontStyle: 'italic' },
  { tag: t.heading, color: 'var(--hl-b)', fontWeight: '700' },
  { tag: t.strong, fontWeight: '700' },
  { tag: t.emphasis, fontStyle: 'italic' },
  { tag: t.strikethrough, textDecoration: 'line-through' },
  { tag: t.link, color: 'var(--accent)', textDecoration: 'underline' },
  { tag: [t.quote, t.monospace], color: 'var(--text2)' },
  { tag: t.invalid, color: '#d64545' },
]);

const field = {
  background: 'var(--card)', color: 'var(--text)', border: '1px solid var(--line2)', borderRadius: '6px',
  padding: '3px 7px', font: '12px var(--font)', outline: 'none',
};

export const kingTheme = EditorView.theme({
  '&': { height: '100%', color: 'var(--text)', backgroundColor: 'transparent', fontSize: 'calc(13px * var(--zoom, 1))' },
  '&.cm-focused': { outline: 'none' },
  '.cm-scroller': { fontFamily: 'var(--mono)', lineHeight: '1.75', overflow: 'auto' },
  '.cm-content': { padding: '24px 0 120px', caretColor: 'var(--accent)' },
  '.cm-line': { padding: '0 30px 0 4px' },
  '.cm-gutters': { backgroundColor: 'transparent', color: 'var(--text3)', border: 'none', userSelect: 'none' },
  '.cm-lineNumbers .cm-gutterElement': { minWidth: '56px', padding: '0 16px 0 12px', textAlign: 'right' },
  '.cm-activeLine': { backgroundColor: 'var(--hover)' },
  '.cm-activeLineGutter': { backgroundColor: 'transparent', color: 'var(--text2)' },
  '&:not(.cm-focused) .cm-activeLine': { backgroundColor: 'transparent' },
  '.cm-cursor, .cm-dropCursor': { borderLeftColor: 'var(--accent)', borderLeftWidth: '2px' },
  '.cm-selectionBackground': { backgroundColor: 'color-mix(in srgb, var(--accent) 16%, transparent) !important' },
  '&.cm-focused > .cm-scroller > .cm-selectionLayer .cm-selectionBackground': { backgroundColor: 'color-mix(in srgb, var(--accent) 24%, transparent) !important' },
  '.cm-selectionMatch': { backgroundColor: 'color-mix(in srgb, var(--accent) 10%, transparent)' },
  '&.cm-focused .cm-matchingBracket': { backgroundColor: 'var(--sel)', outline: '1px solid var(--selring)', borderRadius: '2px' },
  '&.cm-focused .cm-nonmatchingBracket': { backgroundColor: 'color-mix(in srgb, #d64545 20%, transparent)' },
  // Find (native find bar) — prototype mark.fh / mark.fh.cur.
  // Syntax spans nest inside the match, so the text color must reach them too.
  '.cm-fh': { backgroundColor: 'var(--fh)', borderRadius: '2px' },
  '.cm-fh, .cm-fh *': { color: 'var(--fh-text)' },
  '.cm-fh.cur': { backgroundColor: 'var(--fh-cur)' },
  '.cm-fh.cur, .cm-fh.cur *': { color: 'var(--fh-cur-text)' },
  // Project search reveal: the target line flashes, then fades (find.ts revealMatch).
  '.cm-reveal-line': { animation: 'king-reveal 1.6s ease-out' },
  '@keyframes king-reveal': { from: { backgroundColor: 'color-mix(in srgb, var(--accent) 22%, transparent)' }, to: { backgroundColor: 'transparent' } },
  // Search/replace panel (⌘F / ⌥⌘F inside the editor).
  '.cm-searchMatch': { backgroundColor: 'var(--fh)', outline: 'none' },
  '.cm-searchMatch, .cm-searchMatch *': { color: 'var(--fh-text)' },
  '.cm-searchMatch.cm-searchMatch-selected': { backgroundColor: 'var(--fh-cur)' },
  '.cm-searchMatch.cm-searchMatch-selected, .cm-searchMatch.cm-searchMatch-selected *': { color: 'var(--fh-cur-text)' },
  '.cm-panels': { backgroundColor: 'var(--toolbar)', color: 'var(--text)' },
  '.cm-panels.cm-panels-top': { borderBottom: '1px solid var(--line)' },
  '.cm-panels.cm-panels-bottom': { borderTop: '1px solid var(--line)' },
  '.cm-panel.cm-search': { padding: '8px 36px 8px 12px', display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: '6px', font: '12px var(--font)' },
  '.cm-panel.cm-search br': { flexBasis: '100%', height: 0 },
  '.cm-panel.cm-search label': { display: 'inline-flex', alignItems: 'center', gap: '4px', color: 'var(--text2)', fontSize: '12px', margin: 0 },
  '.cm-panel.cm-search input[type=checkbox]': { accentColor: 'var(--accent)', margin: 0 },
  '.cm-textfield': { ...field, width: '200px', margin: 0 },
  '.cm-textfield:focus': { borderColor: 'var(--accent)', boxShadow: '0 0 0 3px var(--sel)' },
  '.cm-button': {
    backgroundImage: 'none', backgroundColor: 'var(--hover)', color: 'var(--text)', border: '0', borderRadius: '6px',
    padding: '4px 9px', font: '12px var(--font)', margin: 0, cursor: 'pointer',
  },
  '.cm-button:hover': { backgroundColor: 'var(--press)' },
  '.cm-button:active': { backgroundImage: 'none', backgroundColor: 'var(--press)' },
  '.cm-panel.cm-search [name=close]': { color: 'var(--text3)', fontSize: '18px', top: '6px', right: '10px', cursor: 'pointer' },
  '.cm-tooltip': { backgroundColor: 'var(--card)', color: 'var(--text)', border: '1px solid var(--line)', borderRadius: '8px', boxShadow: '0 8px 24px rgba(0,0,0,.14)' },
  // JSON error location.
  '.cm-json-error-line': { backgroundColor: 'color-mix(in srgb, #d64545 9%, transparent)' },
  '.cm-json-error': { textDecoration: 'underline wavy #d64545', textUnderlineOffset: '3px' },
});
