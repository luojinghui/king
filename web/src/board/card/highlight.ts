// Tiny syntax highlighters for code-paper thumbnails (prototype hlJSON/hlJS/hlCSS). Output is escaped HTML.
import type { FileType } from '../../bridge/schema';

export const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

export const hlJSON = (s: string) => esc(s).replace(/(&quot;[^&]*?&quot;)(\s*:)?|(-?\b\d+\.?\d*\b)|\b(true|false|null)\b/g,
  (_m, str, colon, num, kw) => (str ? (colon ? `<span class="hk">${str}</span>${colon}` : `<span class="hs">${str}</span>`) : num ? `<span class="hn">${num}</span>` : `<span class="hb">${kw}</span>`));

export const hlJS = (s: string) => esc(s).replace(/(\/\/.*$)|(&#39;.*?&#39;|&quot;.*?&quot;)|\b(const|let|var|function|return|export|import|from|new|class|if|else)\b|\b(\d+)\b/gm,
  (_m, c, str, kw, num) => (c ? `<span class="hc">${c}</span>` : str ? `<span class="hs">${str}</span>` : kw ? `<span class="hb">${kw}</span>` : `<span class="hn">${num}</span>`));

export const hlCSS = (s: string) => esc(s).replace(/^([^{}\n:]+)(\{)/gm, '<span class="hk">$1</span>$2').replace(/^(\s+)([\w-]+)(:)([^;\n]*)/gm, '$1<span class="hb">$2</span>$3<span class="hs">$4</span>');

export const highlight = (type: FileType, s: string) => (type === 'json' ? hlJSON(s) : type === 'js' ? hlJS(s) : type === 'css' ? hlCSS(s) : esc(s));
