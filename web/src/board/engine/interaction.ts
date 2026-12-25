// Pointer, wheel, gesture, keyboard and drag-and-drop handling for the canvas (imperative, no re-render
// on camera moves: the camera signal is applied as one CSS transform by Board.tsx).
import { batch, effect, type Signal } from '@preact/signals';
import type { FileListItem } from '../../bridge/schema';
import type { Box, Tool } from '../model';
import { inkGesture } from './inkGesture';
import { isInkTool, PLACE_TOOLS, TEXT_KINDS } from '../model';
import { post } from '../port';
import { DRAG_MIME } from '../chrome/Drawer';
import { clampZ, screenToWorld, zoomAt } from './camera';
import type { Controller } from './controller';
import { boxOf, inside, intersects, isResizable, membersOf, regionFit, resizeBox, type Corner } from './geometry';
import { TOOL_KEYS } from './tools';
import { parseSeqKey, partAt } from '../diagrams/seqEdit';
import { findTopic, isWithin } from '../diagrams/mind';
import { tr } from '../../shared/i18n';

export interface InteractionUI { marquee: Signal<Box | null>; dropLabel: Signal<string | null> }

type Drag =
  | { type: 'pan'; sx: number; sy: number; cx: number; cy: number; moved: boolean }
  | { type: 'node'; id: string; sx: number; sy: number; moved: boolean; collapse: boolean; origin: Map<string, { x: number; y: number }> | null }
  | { type: 'link'; id: string; sx: number; sy: number; moved: boolean }
  | { type: 'place'; tool: Tool; sx: number; sy: number; moved: boolean }
  | { type: 'marquee'; sx: number; sy: number; moved: boolean }
  | { type: 'resize'; id: string; corner: Corner; start: Box; sx: number; sy: number; moved: boolean }
  | { type: 'connect'; id: string; side: Side; sx: number; sy: number; moved: boolean }
  | { type: 'topic'; region: string; topic: string; sx: number; sy: number; moved: boolean }
  | { type: 'seqmsg'; region: string; from: number; sx: number; sy: number; moved: boolean };

type Side = 'l' | 'r' | 't' | 'b';

const isPlace = (t: Tool) => (PLACE_TOOLS as readonly Tool[]).includes(t);
const CHROME = '.ink-panel,.dock,.cv-br,.cv-top,.cv-drawer,.menu,.editing,button,input,select,.miss,.cv-prompt,.node-bar,.selbar';
const DRAG_THRESHOLD = 3;

export function attachInteraction(ctl: Controller, el: HTMLElement, ui: InteractionUI): () => void {
  const s = ctl.store;
  const ink = inkGesture(ctl, el);
  const stopInk = effect(() => {
    const tool = s.tool.value;
    ink.hide();
    if (isInkTool(tool) && (s.readOnly.value || s.kind.value !== 'canvas')) {
      ctl.cancelInk?.();
      ctl.setTool('select');
    }
  });
  let drag: Drag | null = null;
  let space = false;
  let gestureZ = 1;
  const local = (e: { clientX: number; clientY: number }) => { const r = el.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };

  function down(e: PointerEvent) {
    if (ctl.cancelInk || drag || (e.button !== 0 && e.button !== 1)) return;
    const t = e.target as Element;
    if (ctl.menu.peek() && !t.closest('.menu')) ctl.menu.value = null;
    if (t.closest(CHROME)) return;
    (document.activeElement as HTMLElement | null)?.blur?.();
    const tool = s.tool.peek();
    const base = { sx: e.clientX, sy: e.clientY, moved: false };
    if (e.button === 1 || tool === 'hand' || space) {
      const c = s.camera.peek();
      drag = { type: 'pan', ...base, cx: c.x, cy: c.y };
      ink.hide();
      el.classList.add('panning');
      return;
    }
    if (isInkTool(tool)) { ink.start(e); return; }
    if (isPlace(tool)) { drag = { type: 'place', tool, ...base }; return; }
    const edgeEl = t.closest('[data-eid]');
    if (edgeEl && tool === 'select') {
      batch(() => { s.selection.value = []; s.mindSel.value = null; s.selEdge.value = edgeEl.getAttribute('data-eid'); });
      return;
    }
    const ch = t.closest('[data-ch]');
    if (ch && tool === 'select') {
      drag = { type: 'connect', id: ch.getAttribute('data-cid')!, side: ch.getAttribute('data-ch') as Side, ...base };
      return;
    }
    const rh = t.closest('[data-rh]');
    if (rh && tool === 'select') {
      const id = rh.getAttribute('data-rid')!, n = s.get(id), b = n && boxOf(n);
      if (b) {
        drag = { type: 'resize', id, corner: rh.getAttribute('data-rh') as Corner, start: b, ...base };
        el.classList.add('resizing');
        el.style.cursor = getComputedStyle(rh).cursor;
      }
      return;
    }
    const life = t.closest('[data-life]');
    if (life && tool === 'select' && !s.readOnly.peek()) {
      const region = life.getAttribute('data-region')!;
      if (!s.selection.peek().includes(region)) ctl.select([region]);
      drag = { type: 'seqmsg', region, from: +life.getAttribute('data-life')!, ...base };
      return;
    }
    const topicEl = t.closest('[data-mid]');
    const seqEl = t.closest('[data-sid]');
    const nodeEl = t.closest('[data-nid]');
    if (nodeEl) {
      const id = nodeEl.getAttribute('data-nid')!;
      if (tool === 'link') { drag = { type: 'link', id, ...base }; return; }
      const sel = s.selection.peek();
      let collapse = false;
      const part = seqEl && parseSeqKey(seqEl.getAttribute('data-sid'));
      if (topicEl) ctl.mindSelect(id, topicEl.getAttribute('data-mid')!);
      else if (part) ctl.seqSelect(id, part.kind, part.i);
      else if (e.shiftKey) ctl.toggleSelect(id);
      else if (!sel.includes(id)) ctl.select([id]);
      else { collapse = sel.length > 1; batch(() => { s.mindSel.value = null; s.seqSel.value = null; s.selEdge.value = null; }); }
      const tid = topicEl?.getAttribute('data-mid');
      const region = s.get(id);
      if (tid && region?.k === 'mind' && region.tree.id !== tid && !s.readOnly.peek()) {
        drag = { type: 'topic', region: id, topic: tid, ...base };   // non-root topics drag onto a new parent
        return;
      }
      drag = { type: 'node', id, ...base, collapse, origin: null };
      return;
    }
    // Empty canvas: drag selects (marquee); pan with space / hand tool / middle button / two-finger scroll.
    drag = { type: 'marquee', ...base };
  }

  /** Node (not a frame, not `except`) under a client point. */
  function nodeAt(cx: number, cy: number, except?: string): string | null {
    for (const hit of document.elementsFromPoint(cx, cy)) {
      const id = hit.closest('[data-nid]')?.getAttribute('data-nid');
      if (!id || id === except) continue;
      const n = s.get(id);
      if (n && n.k !== 'frame' && n.k !== 'ink') return id;
    }
    return null;
  }

  function hoverTrack(e: PointerEvent) {
    if (isInkTool(s.tool.peek())) { ink.hover(e); return; }
    if (drag || s.dragging.peek()) return;
    const t = e.target as Element;
    if (t.closest('[data-ch]')) return;   // keep handles while reaching for them
    const id = t.closest('.cv-inner') ? nodeAt(e.clientX, e.clientY) : null;
    if (s.hover.peek() !== id) s.hover.value = id;
  }

  function move(e: PointerEvent) {
    if (!drag) return;
    const dx = e.clientX - drag.sx, dy = e.clientY - drag.sy;
    if (!drag.moved && Math.abs(dx) + Math.abs(dy) <= DRAG_THRESHOLD) return;
    const first = !drag.moved;
    drag.moved = true;
    const cam = s.camera.peek();
    switch (drag.type) {
      case 'pan': s.camera.value = { x: drag.cx + dx, y: drag.cy + dy, z: cam.z }; break;
      case 'node': {
        if (first) {
          if (!s.begin('move')) { drag = null; return; }
          s.dragging.value = true;
          el.classList.add('dragging');
          const ids = s.selection.peek().includes(drag.id) ? s.selection.peek() : [drag.id];
          const all = s.peekAll();
          const origin = new Map<string, { x: number; y: number }>();
          for (const id of ids) {
            const n = s.get(id);
            if (!n) continue;
            origin.set(id, { x: n.x, y: n.y });
            if (n.k === 'frame') for (const m of membersOf(all, n)) origin.set(m.id, { x: m.x, y: m.y });
          }
          drag.origin = origin;
        }
        s.moveTo(drag.origin!, dx / cam.z, dy / cam.z);
        break;
      }
      case 'resize': {
        if (first && !s.begin('resize')) { drag = null; return; }
        const n = s.get(drag.id);
        if (!isResizable(n)) break;
        const b = resizeBox(n.k, drag.start, drag.corner, dx / cam.z, dy / cam.z);
        const next = n.k === 'todo' ? { ...n, x: b.x, w: b.w } : { ...n, x: b.x, y: b.y, w: b.w, h: b.h };
        if (next.x !== n.x || next.y !== n.y || next.w !== n.w || ('h' in next && next.h !== (n as { h?: number }).h)) s.setNode(next);
        break;
      }
      case 'connect': {
        const p = local(e), w = screenToWorld(cam, p.x, p.y);
        s.connecting.value = { from: drag.id, x: w.x, y: w.y, target: nodeAt(e.clientX, e.clientY, drag.id) };
        break;
      }
      case 'topic': {
        const n = s.get(drag.region);
        if (n?.k !== 'mind') break;
        let target: string | null = null;
        for (const hit of document.elementsFromPoint(e.clientX, e.clientY)) {
          const m = hit.closest('[data-mid]');
          const tid = m?.getAttribute('data-mid');
          if (tid && m!.getAttribute('data-region') === drag.region && !isWithin(n.tree, drag.topic, tid)) { target = tid; break; }
        }
        s.topicDrag.value = { region: drag.region, topic: drag.topic, label: findTopic(n.tree, drag.topic)?.n.t ?? '', cx: e.clientX, cy: e.clientY, target };
        break;
      }
      case 'seqmsg': {
        const n = s.get(drag.region);
        if (n?.k !== 'seq') break;
        const p = local(e), w = screenToWorld(cam, p.x, p.y);
        const f = regionFit(n);
        const lx = (w.x - n.x - f.ox) / f.s;
        const y0 = local({ clientX: drag.sx, clientY: drag.sy });
        const startY = (screenToWorld(cam, y0.x, y0.y).y - n.y - f.oy) / f.s;
        s.seqDraft.value = { region: drag.region, from: drag.from, x: lx, y: startY, to: partAt(n.seq, lx) };
        break;
      }
      case 'marquee': {
        const a = local({ clientX: drag.sx, clientY: drag.sy }), b = local(e);
        ui.marquee.value = { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), w: Math.abs(a.x - b.x), h: Math.abs(a.y - b.y) };
        break;
      }
    }
  }

  function up(e: PointerEvent) {
    const d = drag;
    drag = null;
    el.classList.remove('panning');
    if (!d) return;
    switch (d.type) {
      case 'pan': if (!d.moved) { ctl.clearSelection(); s.linkFrom.value = null; } break;
      case 'node':
        if (d.moved) {
          if (d.origin) ctl.absorbIntoFrames(d.origin.keys());
          s.end(); s.dragging.value = false; el.classList.remove('dragging');
        }
        else if (d.collapse) ctl.select([d.id]);
        break;
      case 'resize':
        el.classList.remove('resizing');
        el.style.cursor = '';
        if (d.moved) s.end();
        break;
      case 'link': {
        const from = s.linkFrom.peek();
        if (!from) batch(() => { s.linkFrom.value = d.id; ctl.select([d.id]); });
        else if (from !== d.id) ctl.link(from, d.id);
        break;
      }
      case 'place': { const p = local(e); ctl.place(d.tool, screenToWorld(s.camera.peek(), p.x, p.y)); break; }
      case 'connect': {
        const c = s.connecting.peek();
        s.connecting.value = null;
        if (!d.moved) { ctl.connectNew(d.id, d.side); break; }
        if (c?.target) ctl.connect(d.id, c.target);
        else if (c) ctl.connectNew(d.id, { x: c.x, y: c.y });
        break;
      }
      case 'topic': {
        const td = s.topicDrag.peek();
        s.topicDrag.value = null;
        if (d.moved && td?.target) ctl.mindMove(d.region, d.topic, td.target);
        break;
      }
      case 'seqmsg': {
        const sd = s.seqDraft.peek();
        s.seqDraft.value = null;
        if (d.moved && sd && sd.to !== null) ctl.seqInsertMsgAt(d.region, sd.from, sd.to, sd.y);
        break;
      }
      case 'marquee': {
        const m = ui.marquee.peek();
        ui.marquee.value = null;
        if (!m || !d.moved) { if (!e.shiftKey) { ctl.clearSelection(); s.linkFrom.value = null; } break; }
        const cam = s.camera.peek();
        const w0 = screenToWorld(cam, m.x, m.y);
        const wb = { x: w0.x, y: w0.y, w: m.w / cam.z, h: m.h / cam.z };
        const ids = s.peekAll().filter((n) => { const b = boxOf(n); return !!b && (n.k === 'frame' ? inside(b, wb) : intersects(b, wb)); }).map((n) => n.id);
        ctl.select(e.shiftKey ? [...new Set([...s.selection.peek(), ...ids])] : ids);
        break;
      }
    }
  }

  function wheel(e: WheelEvent) {
    const t = e.target as Element;
    if (t.closest('.cv-drawer,.menu,.ink-panel')) return;
    if (ctl.cancelInk) { e.preventDefault(); return; }
    e.preventDefault();
    const c = s.camera.peek();
    if (e.ctrlKey || e.metaKey) {
      const p = local(e);
      s.camera.value = zoomAt(c, c.z * Math.exp(-e.deltaY * 0.01), p.x, p.y);
    } else {
      s.camera.value = { x: c.x - e.deltaX, y: c.y - e.deltaY, z: c.z };
    }
  }

  // Safari / WKWebView trackpad pinch.
  type GE = Event & { scale: number; clientX: number; clientY: number };
  function gstart(e: Event) { e.preventDefault(); gestureZ = s.camera.peek().z; }
  function gchange(e: Event) {
    e.preventDefault();
    if (ctl.cancelInk) return;
    const g = e as GE, p = local(g);
    s.camera.value = zoomAt(s.camera.peek(), clampZ(gestureZ * g.scale), p.x, p.y);
  }

  function dbl(e: MouseEvent) {
    if (isInkTool(s.tool.peek())) return;
    const t = e.target as Element;
    if (t.closest(CHROME)) return;
    const topicEl = t.closest('[data-mid]');
    if (topicEl) { s.editing.value = { id: topicEl.getAttribute('data-region')!, topic: topicEl.getAttribute('data-mid')! }; return; }
    const edgeEl = t.closest('[data-eid]');
    if (edgeEl && !s.readOnly.peek()) {
      const eid = edgeEl.getAttribute('data-eid')!;
      batch(() => { s.selection.value = []; s.selEdge.value = eid; s.editing.value = { id: eid, field: 'label' }; });
      return;
    }
    const sub = t.closest('[data-sid],[data-tid]');
    if (sub) { s.editing.value = { id: sub.getAttribute('data-region')!, topic: sub.getAttribute('data-sid') ?? sub.getAttribute('data-tid')! }; return; }
    const tab = t.closest('[data-tab]');
    if (tab && t.closest('.ttl')) { s.editing.value = { id: tab.getAttribute('data-nid')!, field: 'title' }; return; }
    const ed = t.closest('[data-edit]');
    if (ed) { s.editing.value = { id: ed.getAttribute('data-edit')! }; return; }
    const nodeEl = t.closest('[data-nid]');
    const n = nodeEl && s.get(nodeEl.getAttribute('data-nid')!);
    if (n && n.k === 'card') { ctl.openRef(n.ref); return; }
    if (n && TEXT_KINDS.includes(n.k)) { s.editing.value = { id: n.id }; return; }
    // Empty canvas: quick-create menu at the pointer.
    if (!n && !s.readOnly.peek() && t.closest('.canvas') && !t.closest('[data-ch],[data-eid],[data-rh],.elabel')) {
      const p = local(e);
      ctl.menu.value = ctl.quickMenu(p.x + 4, p.y + 4, screenToWorld(s.camera.peek(), p.x, p.y));
    }
  }

  function key(e: KeyboardEvent) {
    const t = e.target as Element | null;
    if (ctl.cancelInk) {
      if (e.key === 'Escape') ctl.cancelInk();
      if (e.key === 'Escape' || e.key === ' ' || e.metaKey || e.ctrlKey) e.preventDefault();
      return;
    }
    if (t && (t.closest?.('input:not([type="range"]),textarea,select,.editing,[contenteditable="true"]'))) return;
    const mod = e.metaKey || e.ctrlKey;
    const k = e.key;
    if (k === ' ' && !mod) { if (!space) { ink.hide(); space = true; el.classList.add('space'); } e.preventDefault(); return; }
    if (mod && k.toLowerCase() === 'z') { e.preventDefault(); e.shiftKey ? s.redo() : s.undo(); return; }
    if (mod && k.toLowerCase() === 'y') { e.preventDefault(); s.redo(); return; }
    if (mod && k.toLowerCase() === 'a') { e.preventDefault(); ctl.selectAll(); return; }
    if (mod && k === '0') { e.preventDefault(); ctl.zoomTo(1); return; }
    if (mod && (k === '=' || k === '+')) { e.preventDefault(); ctl.zoomBy(0.1); return; }
    if (mod && k === '-') { e.preventDefault(); ctl.zoomBy(-0.1); return; }
    if (e.shiftKey && (e.code === 'Digit1' || k === '!')) { e.preventDefault(); ctl.fitAll(); return; }
    if (e.shiftKey && (e.code === 'Digit2' || k === '@')) { e.preventDefault(); ctl.fitSelection(); return; }
    if (k === 'Escape') {
      if (ctl.menu.peek()) ctl.menu.value = null;
      else if (ctl.prompt.peek()) ctl.prompt.value = null;
      else if (s.tool.peek() !== 'select' || s.linkFrom.peek()) ctl.setTool('select');
      else if (s.drawer.peek().open) s.drawer.value = { ...s.drawer.peek(), open: false };
      else ctl.clearSelection();
      return;
    }
    const ms = s.mindSel.peek();
    if (ms && !mod) {
      if (k === 'Tab') { e.preventDefault(); ctl.mindAdd('child'); return; }
      if (k === 'Enter') { e.preventDefault(); ctl.mindAdd('sibling'); return; }
      if (k === 'F2') { e.preventDefault(); s.editing.value = { id: ms.region, topic: ms.topic }; return; }
      if (k === 'ArrowLeft' || k === 'ArrowRight' || k === 'ArrowUp' || k === 'ArrowDown') { e.preventDefault(); ctl.mindNav(k); return; }
    }
    if (k === 'Tab' && !mod && !ms) {
      const sel = s.selection.peek(), n = sel.length === 1 ? s.get(sel[0]) : undefined;
      if (n?.k === 'shape' && !s.readOnly.peek()) { e.preventDefault(); ctl.connectNew(n.id, e.shiftKey ? 'b' : 'r'); return; }
    }
    const qs = s.seqSel.peek();
    if (qs && e.altKey && !mod) {
      const d = qs.kind === 'p' ? ({ ArrowLeft: -1, ArrowRight: 1 } as Record<string, -1 | 1>)[k] : ({ ArrowUp: -1, ArrowDown: 1 } as Record<string, -1 | 1>)[k];
      if (d) { e.preventDefault(); ctl.seqMove(d); return; }
    }
    if (qs && !mod) {
      const n = s.get(qs.region);
      const len = n?.k === 'seq' ? (qs.kind === 'p' ? n.seq.parts.length : n.seq.msgs.length) : 0;
      const step: Record<string, number> = qs.kind === 'p' ? { ArrowLeft: -1, ArrowRight: 1 } : { ArrowUp: -1, ArrowDown: 1 };
      const d = step[k];
      if (d && len) { e.preventDefault(); ctl.seqSelect(qs.region, qs.kind, Math.max(0, Math.min(len - 1, qs.i + d))); return; }
      if (k === 'Enter' || k === 'F2') { e.preventDefault(); s.editing.value = { id: qs.region, topic: `${qs.kind}${qs.i}` }; return; }
    }
    // Typing on a selection starts editing it with that character (XMind / Miro style).
    if (!mod && !e.altKey && k.length === 1 && k !== ' ' && !e.isComposing && ctl.editSelection(k)) { e.preventDefault(); return; }
    if (!mod && k === 'Process' && ctl.editSelection('')) return;
    if (k === 'Backspace' || k === 'Delete') { e.preventDefault(); ctl.deleteSelection(); return; }
    if ((k === 'Enter' || k === 'F2') && !mod && ctl.editSelection()) { e.preventDefault(); return; }
    if (!mod && !e.altKey && !e.shiftKey && !e.isComposing && !drag) {
      const tk = TOOL_KEYS[k.toLowerCase()];
      if (tk) { ctl.setTool(tk); return; }
    }
  }
  function keyUp(e: KeyboardEvent) { if (e.key === ' ') { space = false; el.classList.remove('space'); } }

  // ---- HTML5 drag & drop: drawer items (reference) and Finder files (copy to 附件 natively) ----
  const kindOf = (e: DragEvent) => {
    const types = Array.from(e.dataTransfer?.types ?? []);
    return types.includes(DRAG_MIME) ? 'ref' : types.includes('Files') ? 'files' : null;
  };
  function dragOver(e: DragEvent) {
    const k = kindOf(e);
    if (!k) return;
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = 'copy';
    ui.dropLabel.value = k === 'files' ? tr('Drop: copy to Attachments and reference', '松开：复制到画板「附件」并引用') : tr('Drop: reference on the board', '松开：在画板中引用');
  }
  function dragLeave(e: DragEvent) {
    const r = e.relatedTarget as Node | null;
    if (!r || !el.contains(r)) ui.dropLabel.value = null;
  }
  function drop(e: DragEvent) {
    const k = kindOf(e);
    ui.dropLabel.value = null;
    if (!k) return;
    e.preventDefault();
    const p = local(e);
    const w = screenToWorld(s.camera.peek(), p.x, p.y);
    if (k === 'ref') {
      try {
        const item = JSON.parse(e.dataTransfer!.getData(DRAG_MIME)) as FileListItem;
        void ctl.insertListItem(item, { x: w.x - 110, y: w.y - 40 });
      } catch { /* ignore malformed payload */ }
    } else {
      post({ v: 1, type: 'files.importDropped', at: { x: Math.round(w.x), y: Math.round(w.y) } });
    }
  }

  function blur() {
    ctl.cancelInk?.();
    if (!drag) ctl.flushSave();
    ink.hide();
    space = false;
    el.classList.remove('space');
  }
  function lock(e: Event) {
    if (ctl.cancelInk) { e.preventDefault(); e.stopPropagation(); }
  }
  window.addEventListener('blur', blur);
  el.addEventListener('pointerleave', ink.hide);
  el.addEventListener('pointerdown', lock, true);
  el.addEventListener('click', lock, true);
  el.addEventListener('pointerdown', down);
  el.addEventListener('pointermove', hoverTrack);
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
  window.addEventListener('pointercancel', up);
  el.addEventListener('wheel', wheel, { passive: false });
  el.addEventListener('gesturestart', gstart);
  el.addEventListener('gesturechange', gchange);
  el.addEventListener('dblclick', dbl);
  el.addEventListener('dragover', dragOver);
  el.addEventListener('dragleave', dragLeave);
  el.addEventListener('drop', drop);
  document.addEventListener('keydown', key);
  document.addEventListener('keyup', keyUp);
  return () => {
    stopInk();
    blur();
    window.removeEventListener('blur', blur);
    el.removeEventListener('pointerleave', ink.hide);
    el.removeEventListener('pointerdown', lock, true);
    el.removeEventListener('click', lock, true);
    el.removeEventListener('pointerdown', down);
    el.removeEventListener('pointermove', hoverTrack);
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    window.removeEventListener('pointercancel', up);
    el.removeEventListener('wheel', wheel);
    el.removeEventListener('gesturestart', gstart);
    el.removeEventListener('gesturechange', gchange);
    el.removeEventListener('dblclick', dbl);
    el.removeEventListener('dragover', dragOver);
    el.removeEventListener('dragleave', dragLeave);
    el.removeEventListener('drop', drop);
    document.removeEventListener('keydown', key);
    document.removeEventListener('keyup', keyUp);
  };
}
