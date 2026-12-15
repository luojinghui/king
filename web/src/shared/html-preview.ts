// Pure helpers for the HTML split editor (spec/v7/03-projects.md §3, 04-documents.md §1).

export const PREVIEW_DELAY_MS = 300;
export const SPLIT_MIN = 0.2;
export const SPLIT_MAX = 0.8;

/** Message the preview iframe posts to its parent when a link is clicked. */
export interface PreviewLinkMessage { kingPreviewLink: string }

const LINK_SCRIPT =
  '<script>document.addEventListener("click",function(e){var a=e.target&&e.target.closest&&e.target.closest("a[href]");' +
  'if(!a)return;var h=a.getAttribute("href");if(!h||h.charAt(0)==="#"||/^javascript:/i.test(h))return;' +
  'e.preventDefault();parent.postMessage({kingPreviewLink:a.href},"*")},true)</script>';

const escAttr = (s: string) => s.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');

/**
 * The iframe `srcdoc` for an HTML source: injects `<base href>` (so relative assets resolve) and a
 * link interceptor right after `<head>` (or `<html>`, or the doctype) so the page stays in standards mode.
 */
export function buildSrcdoc(html: string, opts: { baseURL?: string } = {}): string {
  const inject = (opts.baseURL ? `<base href="${escAttr(opts.baseURL)}">` : '') + LINK_SCRIPT;
  for (const re of [/<head(\s[^>]*)?>/i, /<html(\s[^>]*)?>/i, /<!doctype[^>]*>/i]) {
    const m = re.exec(html);
    if (m) { const at = m.index + m[0].length; return html.slice(0, at) + inject + html.slice(at); }
  }
  return inject + html;
}

export const clampSplit = (ratio: number): number =>
  Number.isFinite(ratio) ? Math.min(SPLIT_MAX, Math.max(SPLIT_MIN, ratio)) : 0.5;

/** Split ratio (left pane share) for a pointer at clientX within a container [left, left + width). */
export const splitFromPointer = (clientX: number, left: number, width: number): number =>
  clampSplit(width > 0 ? (clientX - left) / width : 0.5);

/** HTML split is used for html sources while editing. */
export const wantsSplit = (language: string, editing: boolean): boolean => language === 'html' && editing;
