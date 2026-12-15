// Free text node body: rich view (headings, lists, to-dos, inline marks) and an in-place rich editor.
// Editing: ↩ new line (continues lists; ↩ on an empty item ends the list), ⌘↩ / esc / clicking away commits.
// Typing `# ` `1. ` `- ` `[] ` at the start of a line converts it. ⌘B ⌘I ⌘⇧X ⌘⇧H ⌘E toggle marks.
// The selection bar drives the active editor through `richActive`.
import { signal } from '@preact/signals';
import { useLayoutEffect, useRef } from 'preact/hooks';
import { type BlockType, domToMd, type InlineTag, toggleTodoLine, toHtml } from './richMarkdown';

export interface RichState { block: BlockType | null; marks: Record<InlineTag, boolean>; range: boolean }
export interface RichApi { id: string; setBlock(t: BlockType): void; toggle(tag: InlineTag): void }

const NO_MARKS: Record<InlineTag, boolean> = { b: false, i: false, s: false, mark: false, code: false };
/** The editor currently open (one at a time) and its caret state, for the selection bar. */
export const richActive = signal<RichApi | null>(null);
export const richState = signal<RichState>({ block: 'p', marks: NO_MARKS, range: false });

const LISTS: BlockType[] = ['ol', 'ul', 'todo'];
const SHORTCUTS: [RegExp, BlockType][] = [
  [/^#$/, 'h1'], [/^##$/, 'h2'], [/^###$/, 'h3'], [/^\d+[.、]$/, 'ol'], [/^[-*]$/, 'ul'], [/^(?:[-*] )?\[[ xX]?\]$/, 'todo'],
];

// ---------- DOM helpers (root = the contentEditable element, blocks = its <div class="rb"> children) ----------

function newBlock(type: BlockType): HTMLDivElement {
  const d = document.createElement('div');
  d.className = 'rb';
  d.dataset.b = type;
  return d;
}
function blockOf(root: HTMLElement, n: Node | null): HTMLElement | null {
  while (n && n.parentNode !== root) n = n.parentNode;
  return n instanceof HTMLElement ? n : null;
}
function setType(b: HTMLElement, t: BlockType) {
  b.className = 'rb';
  b.dataset.b = t;
  if (t !== 'todo') delete b.dataset.done;
}
function fillEmpty(b: HTMLElement) {
  if (!b.textContent && !b.querySelector('br')) { b.textContent = ''; b.appendChild(document.createElement('br')); }
}
function renumber(root: HTMLElement) {
  let n = 0;
  root.childNodes.forEach((c) => {
    if (!(c instanceof HTMLElement)) return;
    if (c.dataset.b === 'ol') c.dataset.n = String(++n);
    else { n = 0; delete c.dataset.n; }
  });
}
function rangeIn(root: HTMLElement): Range | null {
  const s = getSelection();
  if (!s?.rangeCount) return null;
  const r = s.getRangeAt(0);
  return root.contains(r.commonAncestorContainer) ? r : null;
}
function blocksIn(root: HTMLElement, r: Range): HTMLElement[] {
  const all = [...root.children] as HTMLElement[];
  const hit = all.filter((b) => r.intersectsNode(b));
  return hit.length ? hit : [blockOf(root, r.startContainer)].filter((b): b is HTMLElement => !!b);
}
const isAtStart = (b: HTMLElement, r: Range) => {
  const pre = document.createRange();
  pre.setStart(b, 0);
  pre.setEnd(r.startContainer, r.startOffset);
  return pre.toString().length === 0;
};
function closestTag(root: HTMLElement, n: Node | null, tag: InlineTag): HTMLElement | null {
  const T = tag.toUpperCase();
  for (let e: Node | null = n; e && e !== root; e = e.parentNode) {
    if (e instanceof HTMLElement && (e.tagName === T || (tag === 'b' && e.tagName === 'STRONG') || (tag === 'i' && e.tagName === 'EM') || (tag === 's' && (e.tagName === 'STRIKE' || e.tagName === 'DEL')))) return e;
  }
  return null;
}
/** Text nodes the range covers (non-empty part only). */
function textsIn(root: HTMLElement, r: Range): Text[] {
  const out: Text[] = [];
  const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  for (let t = w.nextNode() as Text | null; t; t = w.nextNode() as Text | null) {
    if (!r.intersectsNode(t) || !t.data) continue;
    if (t === r.endContainer && r.endOffset === 0) continue;
    if (t === r.startContainer && r.startOffset >= t.data.length) continue;
    out.push(t);
  }
  return out;
}
function markActive(root: HTMLElement, r: Range, tag: InlineTag): boolean {
  if (r.collapsed) return !!closestTag(root, r.startContainer, tag);
  const ts = textsIn(root, r);
  return ts.length > 0 && ts.every((t) => !!closestTag(root, t, tag));
}
function unwrap(e: Element) {
  e.replaceWith(...e.childNodes);
}
const SAME: Record<InlineTag, string> = { b: 'b,strong', i: 'i,em', s: 's,strike,del', mark: 'mark', code: 'code' };

/** Wraps / unwraps the selected text in `tag`, block by block (marks never span lines). */
function toggleMark(root: HTMLElement, tag: InlineTag) {
  const r = rangeIn(root);
  if (!r || r.collapsed) return;
  const on = markActive(root, r, tag);
  let first: Node | null = null, last: Node | null = null;
  for (const b of blocksIn(root, r)) {
    const sub = document.createRange();
    sub.selectNodeContents(b);
    if (b.contains(r.startContainer)) sub.setStart(r.startContainer, r.startOffset);
    if (b.contains(r.endContainer)) sub.setEnd(r.endContainer, r.endOffset);
    if (sub.collapsed || !sub.toString()) continue;
    const frag = sub.extractContents();
    frag.querySelectorAll(SAME[tag]).forEach(unwrap);
    // Leave any enclosing mark of the same kind: split it at the cut so the new content sits outside.
    let anc = closestTag(b, sub.startContainer, tag);
    for (let up = anc && closestTag(b, anc.parentNode, tag); up; up = closestTag(b, up.parentNode, tag)) anc = up;
    let node: Node = frag;
    if (!on) { const w = document.createElement(tag); w.appendChild(frag); node = w; }
    const nodes = node instanceof DocumentFragment ? [...node.childNodes] : [node];
    if (!nodes.length) continue;
    if (anc) {
      const tail = document.createRange();
      tail.setStart(sub.startContainer, sub.startOffset);
      tail.setEndAfter(anc);
      const rest = tail.extractContents();
      anc.after(node);
      nodes[nodes.length - 1].parentNode!.insertBefore(rest, nodes[nodes.length - 1].nextSibling);
    } else sub.insertNode(node);
    b.querySelectorAll('b,i,s,mark,code,strong,em,strike,del,span').forEach((e) => { if (!e.textContent) e.remove(); });
    first ??= nodes[0];
    last = nodes[nodes.length - 1];
  }
  if (first && last && first.isConnected && last.isConnected) {
    const nr = document.createRange();
    nr.setStartBefore(first);
    nr.setEndAfter(last);
    const s = getSelection()!;
    s.removeAllRanges();
    s.addRange(nr);
  }
}

function setBlocks(root: HTMLElement, t: BlockType) {
  const r = rangeIn(root);
  let bs = r ? blocksIn(root, r) : [];
  if (!bs.length) { const b = newBlock('p'); fillEmpty(b); root.appendChild(b); bs = [b]; }
  const off = t !== 'p' && bs.every((b) => b.dataset.b === t);
  bs.forEach((b) => setType(b, off ? 'p' : t));
  renumber(root);
}

function splitBlock(root: HTMLElement): boolean {
  const r = rangeIn(root);
  if (!r) return false;
  if (!r.collapsed) r.deleteContents();
  const b = blockOf(root, r.startContainer);
  if (!b) return false;
  const t = (b.dataset.b as BlockType) || 'p';
  if (LISTS.includes(t) && !b.textContent) { setType(b, 'p'); renumber(root); return true; }
  const tail = document.createRange();
  tail.setStart(r.startContainer, r.startOffset);
  tail.setEnd(b, b.childNodes.length);
  const frag = tail.extractContents();
  const nb = newBlock(LISTS.includes(t) ? t : 'p');
  nb.appendChild(frag);
  nb.querySelectorAll('br').forEach((x) => { if (nb.textContent) x.remove(); });
  [b, nb].forEach(fillEmpty);
  b.after(nb);
  renumber(root);
  const c = document.createRange();
  c.setStart(nb, 0);
  c.collapse(true);
  const s = getSelection()!;
  s.removeAllRanges();
  s.addRange(c);
  return true;
}

function caretState(root: HTMLElement): RichState {
  const r = rangeIn(root);
  if (!r) return richState.peek();
  const bs = blocksIn(root, r).map((b) => (b.dataset.b as BlockType) || 'p');
  const block = bs.length && bs.every((x) => x === bs[0]) ? bs[0] : null;
  const marks = { ...NO_MARKS };
  (Object.keys(marks) as InlineTag[]).forEach((k) => { marks[k] = markActive(root, r, k); });
  return { block, marks, range: !r.collapsed };
}

// ---------- components ----------

interface Props {
  id: string;
  value: string;
  editing: boolean;
  seed?: string;
  readOnly: boolean;
  onCommit: (md: string) => void;
  onCancel: () => void;
  onToggleTodo: (t: string) => void;
}

export function RichText(p: Props) {
  if (!p.editing) {
    return (
      <div key="v" class="rt" data-edit={p.id}
        onClick={(e) => {
          const ck = (e.target as HTMLElement).closest('.rb-ck');
          if (!ck || p.readOnly) return;
          e.stopPropagation();
          p.onToggleTodo(toggleTodoLine(p.value, +(ck.getAttribute('data-ln') ?? -1)));
        }}
        dangerouslySetInnerHTML={{ __html: toHtml(p.value, true) }} />
    );
  }
  return <RichEditor key="e" {...p} />;
}

function RichEditor({ id, value, seed, onCommit }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const done = useRef(false);
  const sync = () => { if (ref.current) richState.value = caretState(ref.current); };

  useLayoutEffect(() => {
    const el = ref.current!;
    done.current = false;
    el.innerHTML = toHtml(seed ?? value);
    el.focus();
    const r = document.createRange();
    r.selectNodeContents(el);
    if (seed !== undefined) r.collapse(false);
    const s = getSelection();
    s?.removeAllRanges();
    s?.addRange(r);
    const api: RichApi = {
      id,
      setBlock: (t) => { setBlocks(el, t); sync(); },
      toggle: (tag) => { toggleMark(el, tag); sync(); },
    };
    richActive.value = api;
    sync();
    const onSel = () => sync();
    document.addEventListener('selectionchange', onSel);
    return () => {
      document.removeEventListener('selectionchange', onSel);
      if (richActive.peek() === api) richActive.value = null;
    };
  }, []);

  const finish = () => {
    if (done.current || !ref.current) return;
    done.current = true;
    onCommit(domToMd(ref.current));
  };

  const onKeyDown = (e: KeyboardEvent) => {
    e.stopPropagation();
    const el = ref.current!;
    if (e.isComposing || e.keyCode === 229) return;
    const mod = e.metaKey || e.ctrlKey;
    const k = e.key.toLowerCase();
    if (e.key === 'Escape' || (e.key === 'Enter' && mod)) { e.preventDefault(); finish(); return; }
    if (e.key === 'Enter') { e.preventDefault(); if (!splitBlock(el)) document.execCommand('insertParagraph'); sync(); return; }
    if (e.key === 'Tab') { e.preventDefault(); return; }
    if (e.key === 'Backspace' && !mod && !e.altKey) {
      const r = rangeIn(el), b = r && r.collapsed && blockOf(el, r.startContainer);
      if (b && b.dataset.b && b.dataset.b !== 'p' && isAtStart(b, r!)) { e.preventDefault(); setType(b, 'p'); renumber(el); sync(); }
      return;
    }
    if (!mod) return;
    const tag: InlineTag | null = k === 'b' && !e.shiftKey ? 'b' : k === 'i' && !e.shiftKey ? 'i' : k === 'x' && e.shiftKey ? 's'
      : k === 'h' && e.shiftKey ? 'mark' : k === 'e' && !e.shiftKey ? 'code' : null;
    if (tag) { e.preventDefault(); toggleMark(el, tag); sync(); }
  };

  const onInput = (e: InputEvent) => {
    const el = ref.current!;
    if (e.inputType === 'insertText' && (e.data === ' ' || e.data === '\u00a0')) {
      const r = rangeIn(el), b = r && r.collapsed && blockOf(el, r.startContainer);
      if (b && (b.dataset.b ?? 'p') === 'p') {
        const pre = document.createRange();
        pre.setStart(b, 0);
        pre.setEnd(r!.startContainer, r!.startOffset);
        const typed = pre.toString().replace(/[\s ]$/, '');
        const hit = SHORTCUTS.find(([re]) => re.test(typed));
        if (hit) {
          pre.deleteContents();
          setType(b, hit[1]);
          if (hit[1] === 'todo' && /x/i.test(typed)) b.dataset.done = '1';
          fillEmpty(b);
        }
      }
    }
    renumber(el);
    sync();
  };

  const onPaste = (e: ClipboardEvent) => {
    e.preventDefault();
    const text = (e.clipboardData?.getData('text/plain') ?? '').replace(/\r\n?/g, '\n');
    const el = ref.current!;
    text.split('\n').forEach((line, i) => {
      if (i > 0 && !splitBlock(el)) document.execCommand('insertParagraph');
      if (line) document.execCommand('insertText', false, line);
    });
    renumber(el);
    sync();
  };

  // Click on a to-do box (left gutter of the line) toggles it without moving the caret.
  const onPointerDown = (e: PointerEvent) => {
    e.stopPropagation();
    const b = (e.target as HTMLElement).closest?.('.rb[data-b="todo"]') as HTMLElement | null;
    if (!b) return;
    const fs = parseFloat(getComputedStyle(b).fontSize) || 16;
    if (e.clientX - b.getBoundingClientRect().left > fs * 1.3 * (b.getBoundingClientRect().width / (b.offsetWidth || 1))) return;
    e.preventDefault();
    if (b.dataset.done) delete b.dataset.done; else b.dataset.done = '1';
  };

  return (
    <div ref={ref} class="rt editing" contentEditable spellcheck={false}
      onKeyDown={onKeyDown} onInput={onInput as never} onPaste={onPaste} onBlur={finish}
      onPointerDown={onPointerDown} onDblClick={(e) => e.stopPropagation()} />
  );
}
