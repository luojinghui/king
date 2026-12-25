// Live HTML embed: header bar (drag handle) + sandboxed iframe from CardData.htmlURL.
// Off-screen embeds are unloaded and replaced by their snapshot (spec/v7/06-canvas.md §6).
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { refKey } from '../../bridge/schema';
import type { NodeOf } from '../model';
import { BoardContext } from '../engine/controller';
import { boxOf, intersects } from '../engine/geometry';
import { viewRect } from '../engine/camera';
import { Icon } from '../chrome/Icon';
import { tr } from '../../shared/i18n';

/** World-space margin kept live around the viewport to avoid reload churn while panning. */
const LIVE_MARGIN = 200;

export function HtmlNode({ n, cls }: { n: NodeOf<'html'>; cls: string }) {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const c = s.card(refKey(n.ref)).value;
  const visible = useComputed(() => {
    const node = s.node(n.id)?.value;
    const b = node && boxOf(node);
    if (!b) return false;
    const v = s.viewport.value, cam = s.camera.value;
    const r = viewRect(cam, v.w, v.h);
    return intersects(b, { x: r.x - LIVE_MARGIN, y: r.y - LIVE_MARGIN, w: r.w + 2 * LIVE_MARGIN, h: r.h + 2 * LIVE_MARGIN });
  });
  const live = visible.value && !!c?.htmlURL && !c?.missing;
  const name = c?.name ?? n.ref.path.split('/').pop();
  return (
    <div class={`cv-node htmlnode${cls}${c?.missing ? ' missing' : ''}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: n.w ?? 380, height: n.h ?? 280 }}>
      <div class="hh" data-nid={n.id} data-handle="1">
        <Icon n="globe" /><b>{name}</b>
        <span class={`live${live ? '' : ' paused'}`}>{c?.missing ? (c.missing === 'trashed' ? tr('In Trash', '已在回收站') : tr('Missing', '缺失')) : live ? tr('Live', '实时') : tr('Paused', '已暂停')}</span>
        <button class="tb" title={tr('Open', "打开")} onPointerDown={(e) => e.stopPropagation()} onClick={(e) => { e.stopPropagation(); ctl.openRef(n.ref); }}><Icon n="reveal" /></button>
      </div>
      {live
        ? <iframe src={c!.htmlURL} sandbox="allow-scripts" loading="lazy" title={name} />
        : <div class="snap" style={c?.thumbURL ? { backgroundImage: `url(${JSON.stringify(c.thumbURL)})` } : undefined}>{c?.thumbURL ? null : <Icon n="globe" />}</div>}
    </div>
  );
}
