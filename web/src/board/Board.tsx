// Board root: canvas element, camera transform (applied imperatively; nodes never re-render on pan/zoom),
// node/edge layers and floating chrome.
import { effect, useComputed, useSignal } from '@preact/signals';
import { useContext, useEffect, useRef } from 'preact/hooks';
import { InkPalette } from './chrome/InkPalette';
import { isInkTool } from './model';
import type { Box } from './model';
import { BoardContext } from './engine/controller';
import { attachInteraction } from './engine/interaction';
import { NodeView } from './nodes/NodeView';
import { ResizeHandles } from './nodes/ResizeHandles';
import { ConnectHandles, ConnectPreview } from './nodes/ConnectHandles';
import { NamePrompt } from './chrome/NamePrompt';
import { EdgeLabels, EdgePaths } from './edges/EdgeLayer';
import { Dock, DropZone, Empty, Menu, TopBar, ZoomControl, isPlaceTool } from './chrome/Chrome';
import { Drawer } from './chrome/Drawer';
import { SelectionBar } from './chrome/SelectionBar';
import { boardPrefs } from './engine/prefs';
import { tr } from '../shared/i18n';

const rank = (k: string | undefined) => (k === 'frame' ? 0 : k === 'mind' || k === 'flow' || k === 'seq' ? 1 : 2);

function NodeLayer() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const ids = useComputed(() => {
    const o = s.order.value;
    return [...o].sort((a, b) => rank(s.get(a)?.k) - rank(s.get(b)?.k));
  });
  return <>{ids.value.map((id) => <NodeView key={id} id={id} />)}</>;
}

/** Label following the pointer while a mind topic is dragged onto a new parent. */
function TopicGhost() {
  const ctl = useContext(BoardContext);
  const d = ctl.store.topicDrag.value;
  if (!d || !ctl.canvasEl) return null;
  const r = ctl.canvasEl.getBoundingClientRect();
  return <div class={`topic-ghost${d.target ? ' ok' : ''}`} style={{ left: d.cx - r.left + 12, top: d.cy - r.top + 10 }}>{d.label}{d.target ? tr(' → Drop here', ' → 放到这里') : ''}</div>;
}

export function Board() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const cv = useRef<HTMLDivElement>(null);
  const inner = useRef<HTMLDivElement>(null);
  const marquee = useSignal<Box | null>(null);
  const dropLabel = useSignal<string | null>(null);

  useEffect(() => {
    const el = cv.current!, inn = inner.current!;
    ctl.canvasEl = el;
    const ro = new ResizeObserver(() => { s.viewport.value = { w: el.clientWidth, h: el.clientHeight }; });
    ro.observe(el);
    s.viewport.value = { w: el.clientWidth, h: el.clientHeight };
    let inkHit = 0;
    const stopCam = effect(() => {
      const c = s.camera.value;
      // Quantize the hit slop so a smooth pinch doesn't restyle every descendant on every frame.
      const hit = Math.round(20 / c.z) / 2;
      if (hit !== inkHit) { inkHit = hit; inn.style.setProperty('--ink-hit', hit + 'px'); }
      inn.style.transform = `translate(${c.x}px,${c.y}px) scale(${c.z})`;
      // Dot grid stays 22pt on screen but pans with the content.
      el.style.backgroundPosition = `${c.x}px ${c.y}px`;
    });
    const detach = attachInteraction(ctl, el, { marquee, dropLabel });
    return () => { ro.disconnect(); stopCam(); detach(); ctl.canvasEl = null; };
  }, []);

  const tool = s.tool.value;
  const m = marquee.value;
  return (
    <div ref={cv} class={`canvas${isPlaceTool(tool) ? ' tool-add' : ''}${tool === 'hand' ? ' panning' : ''}`} data-tool-mode={tool} data-kind={s.kind.value} data-grid={boardPrefs.value.grid}>
      <div ref={inner} class="cv-inner">
        <EdgePaths />
        <NodeLayer />
        <EdgeLabels />
        <svg class="ink-draft" aria-hidden="true"><path fill="none" stroke-linecap="round" stroke-linejoin="round" /></svg>
        <ConnectPreview />
        <ResizeHandles />
        <ConnectHandles />
      </div>
      {isInkTool(tool) && <div class="ink-surface" aria-hidden="true" />}
      <div class="ink-cursor" hidden />
      <InkPalette />
      <Empty />
      <SelectionBar />
      <TopicGhost />
      <TopBar />
      <Drawer />
      <Dock />
      <ZoomControl />
      {m && <div class="marquee" style={{ left: m.x, top: m.y, width: m.w, height: m.h }} />}
      <DropZone label={dropLabel.value} />
      <Menu />
      <NamePrompt />
    </div>
  );
}
