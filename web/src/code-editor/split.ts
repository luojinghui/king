// HTML split mode: editor on the left, sandboxed live preview on the right, draggable divider.
import { buildSrcdoc, clampSplit, splitFromPointer, PREVIEW_DELAY_MS, type PreviewLinkMessage } from '../shared/html-preview';
import { debounce } from '../shared/debounce';

export class HtmlSplit {
  private divider: HTMLElement;
  private preview: HTMLElement;
  private iframe: HTMLIFrameElement | null = null;
  private ratio = 0.5;
  private on = false;
  private baseURL?: string;
  private lastHTML: string | null = null;
  /** Coalesces typing: refresh 300 ms after the last change. */
  readonly schedule = debounce((html: string) => this.render(html), PREVIEW_DELAY_MS);

  constructor(private container: HTMLElement, private editorPane: HTMLElement, onLink: (href: string) => void) {
    this.divider = document.createElement('div');
    this.divider.className = 'split-divider';
    this.divider.setAttribute('role', 'separator');
    this.divider.setAttribute('aria-orientation', 'vertical');
    this.preview = document.createElement('div');
    this.preview.className = 'split-preview';
    container.append(this.divider, this.preview);
    this.divider.addEventListener('pointerdown', (e) => this.drag(e));
    this.divider.addEventListener('dblclick', () => this.setRatio(0.5));
    window.addEventListener('message', (e) => {
      const d = e.data as PreviewLinkMessage | null;
      if (this.iframe && e.source === this.iframe.contentWindow && d && typeof d.kingPreviewLink === 'string') onLink(d.kingPreviewLink);
    });
    this.apply();
  }

  get enabled(): boolean { return this.on; }

  enable(on: boolean, html: string, baseURL?: string): void {
    this.baseURL = baseURL;
    if (on === this.on) { if (on) this.schedule(html); return; }
    this.on = on;
    this.container.classList.toggle('split', on);
    if (on) {
      this.iframe = document.createElement('iframe');
      // Scripts run, but the page gets a unique origin: no access to King or its storage.
      this.iframe.setAttribute('sandbox', 'allow-scripts allow-forms allow-modals allow-popups');
      this.iframe.setAttribute('referrerpolicy', 'no-referrer');
      this.iframe.title = 'HTML preview';
      this.preview.append(this.iframe);
      this.lastHTML = null;
      this.render(html);
    } else {
      this.schedule.cancel();
      this.iframe?.remove();
      this.iframe = null;
    }
    this.apply();
  }

  setRatio(r: number): void { this.ratio = clampSplit(r); this.apply(); }

  private render(html: string): void {
    if (!this.iframe || html === this.lastHTML) return;
    this.lastHTML = html;
    this.iframe.srcdoc = buildSrcdoc(html, { baseURL: this.baseURL });
  }

  private apply(): void {
    this.editorPane.style.flex = this.on ? `0 0 ${(this.ratio * 100).toFixed(2)}%` : '1 1 auto';
    this.divider.hidden = !this.on;
    this.preview.hidden = !this.on;
  }

  private drag(e: PointerEvent): void {
    e.preventDefault();
    const box = this.container.getBoundingClientRect();
    this.divider.setPointerCapture(e.pointerId);
    this.container.classList.add('dragging'); // iframe ignores pointer events while dragging
    const move = (ev: PointerEvent) => this.setRatio(splitFromPointer(ev.clientX, box.left, box.width));
    const up = () => {
      this.container.classList.remove('dragging');
      this.divider.removeEventListener('pointermove', move);
      this.divider.removeEventListener('pointerup', up);
      this.divider.removeEventListener('pointercancel', up);
    };
    this.divider.addEventListener('pointermove', move);
    this.divider.addEventListener('pointerup', up);
    this.divider.addEventListener('pointercancel', up);
  }
}
