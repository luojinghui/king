import type { InkNode, InkPoint } from '../../bridge/schema';
import { isKnown } from '../model';
import { screenToWorld } from './camera';
import type { Controller } from './controller';
import { erases, finishPoints, INKS } from './ink';
import { newId } from './store';

const ERASER_RADIUS = 10;

/** Transient rendering only. No store mutation until the captured pointer is released. */
export function inkGesture(ctl: Controller, el: HTMLElement) {
  const s = ctl.store;
  const draft = el.querySelector<SVGPathElement>('.ink-draft path')!;
  const cursor = el.querySelector<HTMLElement>('.ink-cursor')!;

  function hover(e: PointerEvent) {
    const surface = (e.target as Element).closest?.('.ink-surface');
    cursor.hidden = !surface || el.matches('.space,.panning') || e.pointerType === 'touch';
    if (cursor.hidden) return;
    const rect = el.getBoundingClientRect();
    const erase = s.tool.peek() === 'eraser', style = ctl.ink.peek()[ctl.brush.peek()];
    const size = erase ? ERASER_RADIUS * 2 : Math.max(3, style.width * s.camera.peek().z);
    cursor.style.cssText = `left:${e.clientX - rect.left}px;top:${e.clientY - rect.top}px;width:${size}px;height:${size}px;background:${erase ? 'var(--card)' : INKS[style.color][1]};opacity:${erase ? .9 : Math.max(.45, style.opacity)}`;
  }

  function start(e: PointerEvent) {
    if (s.readOnly.peek() || s.kind.peek() !== 'canvas' || !e.isPrimary) return;
    e.preventDefault();
    const target = el.querySelector<HTMLElement>('.ink-surface');
    if (!target) return;
    const id = e.pointerId, cam = s.camera.peek(), rect = el.getBoundingClientRect();
    const world = (ev: PointerEvent) => screenToWorld(cam, ev.clientX - rect.left, ev.clientY - rect.top);
    const origin = world(e), style = ctl.ink.peek()[ctl.brush.peek()];
    const erase = s.tool.peek() === 'eraser';
    const hits = new Set<string>();
    const strokes: { node: InkNode; element: Element }[] = [];
    const points: InkPoint[] = [[0, 0]];
    let prev = origin, frame = 0;

    function sample(ev: PointerEvent) {
      const p = world(ev);
      if (erase) {
        for (const { node, element } of strokes) {
          if (hits.has(node.id) || !erases(node, prev, p, ERASER_RADIUS / cam.z)) continue;
          hits.add(node.id);
          element.classList.add('erasing');
        }
      } else {
        if (Math.hypot(p.x - prev.x, p.y - prev.y) * cam.z < .5) return;
        points.push([p.x - origin.x, p.y - origin.y]);
        if (!frame) frame = requestAnimationFrame(() => {
          frame = 0;
          draft.setAttribute('d', 'M' + points.join(' '));
        });
      }
      prev = p;
    }
    function move(ev: PointerEvent) {
      if (ev.pointerId !== id) return;
      const events = ev.getCoalescedEvents?.();
      if (events?.length) events.forEach(sample);
      else sample(ev);
    }
    const cancel = () => {
      ctl.cancelInk = null;
      cancelAnimationFrame(frame);
      draft.removeAttribute('d');
      cursor.hidden = true;
      for (const { element } of strokes) element.classList.remove('erasing');
      target.removeEventListener('pointermove', move);
      target.removeEventListener('pointerup', end);
      target.removeEventListener('pointercancel', end);
      target.removeEventListener('lostpointercapture', end);
      if (target.hasPointerCapture(id)) target.releasePointerCapture(id);
    };
    function end(ev: PointerEvent) {
      if (ev.pointerId !== id) return;
      const commit = ev.type === 'pointerup' && !s.readOnly.peek();
      if (commit) sample(ev);
      cancel();
      if (!commit) return;
      if (erase) s.remove([...hits]);
      else s.add({ id: newId('i'), k: 'ink', ...origin, ...style, points: finishPoints(points, cam.z) });
      hover(ev);
    }

    target.setPointerCapture(id);
    ctl.cancelInk = cancel;
    target.addEventListener('pointermove', move);
    target.addEventListener('pointerup', end);
    target.addEventListener('pointercancel', end);
    target.addEventListener('lostpointercapture', end);
    if (erase) {
      for (const element of el.querySelectorAll<SVGSVGElement>('.ink-node')) {
        const node = s.get(element.dataset.nid!);
        if (node?.k === 'ink' && isKnown(node)) strokes.push({ node, element });
      }
      sample(e);
    } else {
      draft.setAttribute('transform', `translate(${origin.x} ${origin.y})`);
      draft.setAttribute('stroke', INKS[style.color][1]);
      draft.setAttribute('stroke-width', String(style.width));
      draft.setAttribute('opacity', String(style.opacity));
      draft.setAttribute('d', 'M0 0l0 0');
    }
  }
  return { hover, start, hide: () => { cursor.hidden = true; } };
}
