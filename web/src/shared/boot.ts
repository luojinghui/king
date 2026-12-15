// Common page setup for editor surfaces.
import { installBridge, hasNativeBridge, type Bridge } from '../bridge/bridge';
import { installMockBridge } from '../bridge/mock';

/**
 * Installs `window.king` and, when no native `king` handler exists and the page is not a legacy v6 host,
 * the in-memory mock bridge (browser dev pages).
 */
export function bootSurface(surface: 'md-editor' | 'code-editor' | 'diff-view', opts: { legacy?: boolean } = {}): Bridge {
  if (!hasNativeBridge() && !opts.legacy) installMockBridge();
  return installBridge(surface);
}

/** Page zoom (0.8–1.5 per spec/v7/04-documents.md §2) as the `--zoom` CSS variable. */
export function setZoom(zoom: number): number {
  const z = Number.isFinite(zoom) && zoom > 0 ? Math.min(3, Math.max(0.5, zoom)) : 1;
  document.documentElement.style.setProperty('--zoom', String(z));
  return z;
}

export function ensureElement(id: string, parent: HTMLElement = document.body, tag = 'div'): HTMLElement {
  let el = document.getElementById(id);
  if (!el) { el = document.createElement(tag); el.id = id; parent.appendChild(el); }
  return el;
}

/** Line separator to configure the editor with: '\r\n' or '\r' only when every break uses it. */
export function detectLineSeparator(text: string): '\n' | '\r\n' | '\r' | undefined {
  const crlf = (text.match(/\r\n/g) || []).length;
  const cr = (text.match(/\r(?!\n)/g) || []).length;
  const lf = (text.match(/(?<!\r)\n/g) || []).length;
  if (crlf && !cr && !lf) return '\r\n';
  if (cr && !crlf && !lf) return '\r';
  return undefined;
}
