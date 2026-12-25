import { tr } from '../../shared/i18n';
// Rich content of free text nodes, stored as a small Markdown subset in `t` (one block per line):
//   blocks  `# ` `## ` `### ` headings · `1. ` ordered · `- ` bullet · `- [ ] ` / `- [x] ` to-do · else paragraph
//   inline  **bold** · *italic* · ~~strike~~ · ==highlight== · `code` · `\` escapes a marker
// Plain text from older boards parses as paragraphs, so nothing changes for it.

export type BlockType = 'p' | 'h1' | 'h2' | 'h3' | 'ol' | 'ul' | 'todo';
export interface Block { type: BlockType; done?: boolean; md: string }
export type InlineTag = 'b' | 'i' | 's' | 'mark' | 'code';

export const BLOCK_TYPES: { type: BlockType; label: string; md: string }[] = [
  { type: 'p', label: tr('Body', '正文'), md: '' },
  { type: 'h1', label: tr('Heading 1', '一级标题'), md: '# ' },
  { type: 'h2', label: tr('Heading 2', '二级标题'), md: '## ' },
  { type: 'h3', label: tr('Heading 3', '三级标题'), md: '### ' },
  { type: 'ol', label: tr('Numbered List', '有序列表'), md: '1. ' },
  { type: 'ul', label: tr('Bulleted List', '无序列表'), md: '- ' },
  { type: 'todo', label: tr('To-do', '待办'), md: '- [ ] ' },
];
export const blockLabel = (t: BlockType) => BLOCK_TYPES.find((b) => b.type === t)!.label;

const BLOCK_RE = /^(?:(#{1,3}) |(\d+)[.、] |[-*] \[( |x|X)\] |([-*]) )/;

export function parseBlocks(t: string): Block[] {
  return (t ?? '').split('\n').map((line): Block => {
    if (line.startsWith('\\')) return { type: 'p', md: line };
    const m = BLOCK_RE.exec(line);
    if (!m) return { type: 'p', md: line };
    const md = line.slice(m[0].length);
    if (m[1]) return { type: `h${m[1].length}` as BlockType, md };
    if (m[2]) return { type: 'ol', md };
    if (m[3]) return { type: 'todo', done: m[3] !== ' ', md };
    return { type: 'ul', md };
  });
}

export function joinBlocks(bs: Block[]): string {
  let n = 0;
  return bs.map((b) => {
    n = b.type === 'ol' ? n + 1 : 0;
    switch (b.type) {
      case 'h1': return `# ${b.md}`;
      case 'h2': return `## ${b.md}`;
      case 'h3': return `### ${b.md}`;
      case 'ol': return `${n}. ${b.md}`;
      case 'ul': return `- ${b.md}`;
      case 'todo': return `- [${b.done ? 'x' : ' '}] ${b.md}`;
      default: return BLOCK_RE.test(b.md) || b.md.startsWith('\\\\') ? `\\${b.md}` : b.md;
    }
  }).join('\n');
}

// ---------- inline ----------

type Inline = string | { tag: InlineTag; c: Inline[] };
const OPENERS: [string, InlineTag][] = [['**', 'b'], ['~~', 's'], ['==', 'mark'], ['`', 'code'], ['*', 'i']];

/** Parses until `stop` (returns null when `stop` is never found, so the caller treats the opener as text). */
function parseInline(s: string, i: number, stop: string | null): [Inline[], number] | null {
  const out: Inline[] = [];
  let buf = '';
  const flush = () => { if (buf) { out.push(buf); buf = ''; } };
  while (i < s.length) {
    if (s[i] === '\\' && i + 1 < s.length) { buf += s[i + 1]; i += 2; continue; }
    if (stop && stop !== '*' && s.startsWith(stop, i)) { flush(); return [out, i + stop.length]; }
    let opened = false;
    for (const [mk, tag] of OPENERS) {
      if (!s.startsWith(mk, i)) continue;
      if (stop === '*' && mk === '*') break; // a lone `*` closes the italic run below
      if (tag === 'code') {
        const end = s.indexOf('`', i + 1);
        if (end > i) { flush(); out.push({ tag, c: [s.slice(i + 1, end)] }); i = end + 1; opened = true; }
        break;
      }
      const r = parseInline(s, i + mk.length, mk);
      if (r) { flush(); out.push({ tag, c: r[0] }); i = r[1]; opened = true; break; }
    }
    if (opened) continue;
    if (stop === '*' && s[i] === '*') { flush(); return [out, i + 1]; }
    buf += s[i++];
  }
  if (stop) return null;
  flush();
  return [out, i];
}

const inlineOf = (md: string) => parseInline(md, 0, null)![0];

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const inlineHtml = (xs: Inline[]): string => xs.map((x) => (typeof x === 'string' ? esc(x) : `<${x.tag}>${inlineHtml(x.c)}</${x.tag}>`)).join('');
const inlinePlain = (xs: Inline[]): string => xs.map((x) => (typeof x === 'string' ? x : inlinePlain(x.c))).join('');

/** Block HTML. `boxes`: real check buttons (view mode; the editor draws them with CSS instead). */
export function toHtml(t: string, boxes = false): string {
  let n = 0;
  return parseBlocks(t).map((b, ln) => {
    n = b.type === 'ol' ? n + 1 : 0;
    const attrs = `class="rb" data-b="${b.type}"${b.type === 'ol' ? ` data-n="${n}"` : ''}${b.done ? ' data-done="1"' : ''}`;
    const ck = boxes && b.type === 'todo' ? `<button class="rb-ck" data-ln="${ln}" title="${b.done ? tr('Mark incomplete', '标记为未完成') : tr('Mark done', '标记为完成')}"></button>` : '';
    return `<div ${attrs}>${ck}${inlineHtml(inlineOf(b.md)) || '<br>'}</div>`;
  }).join('');
}

/** Lines without markup (search, layers, size estimate). */
export const plainLines = (t: string) => parseBlocks(t).map((b) => inlinePlain(inlineOf(b.md)));
export const plainText = (t: string) => plainLines(t).join('\n');

// ---------- whole-node transforms (toolbar without an active editor) ----------

export function setAllBlocks(t: string, type: BlockType): string {
  return joinBlocks(parseBlocks(t).map((b) => ({ type, md: b.md, done: type === 'todo' ? b.done : undefined })));
}
export function toggleTodoLine(t: string, ln: number): string {
  const bs = parseBlocks(t);
  if (bs[ln]?.type !== 'todo') return t;
  bs[ln] = { ...bs[ln], done: !bs[ln].done };
  return joinBlocks(bs);
}
/** The block type every line shares, or null when mixed. */
export function commonBlock(t: string): BlockType | null {
  const ts = new Set(parseBlocks(t).map((b) => b.type));
  return ts.size === 1 ? [...ts][0] : null;
}

// ---------- DOM → Markdown (editor commit) ----------

const escText = (s: string) => s.replace(/\u00a0/g, ' ').replace(/\u200b/g, '')
  .replace(/[\\*`]/g, (c) => `\\${c}`).replace(/~~/g, '\\~\\~').replace(/==/g, '\\=\\=');

function tagOf(el: HTMLElement): InlineTag | null {
  switch (el.tagName) {
    case 'B': case 'STRONG': return 'b';
    case 'I': case 'EM': return 'i';
    case 'S': case 'STRIKE': case 'DEL': return 's';
    case 'MARK': return 'mark';
    case 'CODE': return 'code';
  }
  const st = el.style;
  if (st?.fontWeight === 'bold' || +st?.fontWeight >= 600) return 'b';
  if (st?.fontStyle === 'italic') return 'i';
  if (st?.textDecoration?.includes('line-through') || st?.textDecorationLine?.includes('line-through')) return 's';
  return null;
}
const MARK: Record<InlineTag, string> = { b: '**', i: '*', s: '~~', mark: '==', code: '`' };

/** Inline Markdown of a node's children; `<br>` becomes '\n'. */
function inlineMd(el: Node): string {
  let out = '';
  el.childNodes.forEach((c) => {
    if (c.nodeType === 3) { out += escText(c.textContent ?? ''); return; }
    if (!(c instanceof HTMLElement)) return;
    if (c.tagName === 'BR') { out += '\n'; return; }
    if (c.classList.contains('rb-ck')) return;
    if (c.tagName === 'DIV' || c.tagName === 'P') { if (out && !out.endsWith('\n')) out += '\n'; out += `${inlineMd(c)}\n`; return; }
    const tag = tagOf(c);
    if (tag === 'code') { const v = (c.textContent ?? '').replace(/`/g, ''); out += v ? `\`${v}\`` : ''; return; }
    const inner = inlineMd(c);
    if (!tag || !inner.trim()) { out += inner; return; }
    // keep the markers tight around the text: `** a **` would not read back as bold everywhere
    const lead = /^\s*/.exec(inner)![0], trail = /\s*$/.exec(inner)![0];
    out += `${lead}${MARK[tag]}${inner.trim()}${MARK[tag]}${trail}`;
  });
  return out;
}

export function domToMd(root: HTMLElement): string {
  const c = root.cloneNode(true) as HTMLElement;
  c.normalize();
  const bs: Block[] = [];
  const push = (type: BlockType, done: boolean | undefined, md: string) => {
    const lines = md.replace(/\n$/, '').split('\n');
    lines.forEach((l, i) => bs.push(i === 0 ? { type, done, md: l } : { type: 'p', md: l }));
  };
  let loose = '';
  const flushLoose = () => { if (loose) { push('p', undefined, loose); loose = ''; } };
  c.childNodes.forEach((ch) => {
    if (ch instanceof HTMLElement && (ch.tagName === 'DIV' || ch.tagName === 'P')) {
      flushLoose();
      const type = (ch.dataset.b as BlockType) || 'p';
      push(BLOCK_TYPES.some((b) => b.type === type) ? type : 'p', type === 'todo' ? ch.dataset.done === '1' : undefined, inlineMd(ch).replace(/^\n/, ''));
    } else {
      const tmp = document.createElement('span');
      tmp.appendChild(ch.cloneNode(true));
      loose += inlineMd(tmp);
    }
  });
  flushLoose();
  while (bs.length > 1 && bs[bs.length - 1].type === 'p' && !bs[bs.length - 1].md.trim()) bs.pop();
  return joinBlocks(bs);
}
