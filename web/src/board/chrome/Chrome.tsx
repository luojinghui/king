// Floating board chrome: navigation chips + hint, dock, zoom control, popup menu, empty state, drop zone.
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { BoardContext, type MenuItem, type MenuSpec } from '../engine/controller';
import { DIAGRAM_TRAY, DOCK, hintFor, type DockItem } from '../engine/tools';
import { isGroup, isKnown, PLACE_TOOLS } from '../model';
import { accentHex } from '../theme';
import { Icon } from './Icon';

export function TopBar() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  // Chips only change when groups are added/removed/renamed/recolored.
  // Only tool-mode instructions (place / link) show inline; general tips live behind the ⓘ next to zoom.
  const modal = useComputed(() => s.tool.value !== 'select' && s.tool.value !== 'hand');
  const groups = useComputed(() => s.all().filter((n) => isKnown(n) && isGroup(n)).map((n) => ({ id: n.id, title: (n as { title: string }).title, color: (n as { color?: string }).color })));
  return (
    <div class="cv-top">
      <div class="chips">
        <button class="chip" data-chip="all" onClick={() => ctl.fitAll()}><Icon n="fit" />全部</button>
        {groups.value.map((g) => (
          <button key={g.id} class="chip" style={{ '--c': accentHex(g.color) }}
            onClick={() => ctl.select([g.id], { fit: true })}><i />{g.title}</button>
        ))}
      </div>
      {modal.value && <span class="cv-hint">{hintFor(s.tool.value, s.linkFrom.value)}</span>}
    </div>
  );
}

const ROW_ITEM = 34, ROW_PAD = 5, ROW_GAP = 2;

export function Dock() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const tool = s.tool.value, dr = s.drawer.value, tray = ctl.diagramTray.value;
  const armedShape = tool === 'shape' ? s.shapeKind.value : null;
  const ro = s.readOnly.value;
  /** Popover above the dock button `el`, horizontally centered on it. */
  const above = (el: HTMLElement, spec: MenuSpec, h: number, w: number): MenuSpec => {
    const r = el.getBoundingClientRect(), c = ctl.canvasEl!.getBoundingClientRect();
    return { ...spec, x: r.left - c.left + r.width / 2 - w / 2, y: r.top - c.top - 10 - h };
  };
  const click = (t: NonNullable<DockItem>) => (e: MouseEvent) => {
    const el = e.currentTarget as HTMLElement;
    switch (t.tool) {
      case 'shape': {
        const m = ctl.shapeMenu(0, 0), n = m.items.length;
        ctl.menu.value = above(el, m, ROW_ITEM + 2 * ROW_PAD, n * ROW_ITEM + (n - 1) * ROW_GAP + 2 * ROW_PAD);
        return;
      }
      case 'new': { const m = ctl.newFileMenu(0, 0); ctl.menu.value = above(el, m, 4 * 28 - 4, 210); return; }
      case 'drawer': s.drawer.value = { ...dr, open: !dr.open, query: '' }; return;
      case 'diagrams': ctl.toggleDiagramTray(); return;
      default: ctl.setTool(t.tool);
    }
  };
  return (
    <div class="dock">
      {DOCK.map((t, i) => {
        if (!t) return <span key={i} class="dsep" />;
        if (ro && t.tool !== 'select' && t.tool !== 'hand') return null;
        if (t.tool === 'diagrams') {
          return (
            <button key={t.tool} class={`tb tray-t${tray ? ' open' : ''}`} title={tray ? '收起图解' : t.title} data-tool={t.tool} onClick={click(t)}>
              <Icon n={t.icon} /><Icon n={tray ? 'chevL' : 'chevR'} />
            </button>
          );
        }
        const on = t.tool === 'drawer' ? dr.open : t.tool === tool;
        const icon = t.tool === 'shape' && armedShape ? armedShape : t.icon;
        return (
          <button key={t.tool} class={`tb${on ? ' on' : ''}${t.tool === 'shape' ? ' more' : ''}`} title={t.title} data-tool={t.tool} onClick={click(t)}>
            <Icon n={icon} />
          </button>
        );
      })}
      {!ro && (
        <div class={`dock-tray${tray ? ' open' : ''}`} aria-hidden={!tray}>
          {DIAGRAM_TRAY.map((t) => (
            <button key={t.tool} class={`tb${tool === t.tool ? ' on' : ''}`} title={t.title} data-tool={t.tool} tabIndex={tray ? 0 : -1}
              onClick={() => ctl.setTool(tool === t.tool ? 'select' : t.tool)}><Icon n={t.icon} /></button>
          ))}
        </div>
      )}
    </div>
  );
}

const TIPS: [string, string][] = [
  ['拖动空白处', '框选'],
  ['双指滑动 / 空格 + 拖动', '平移画布'],
  ['⌘ + 滚轮 / 双指捏合', '缩放'],
  ['双击空白处', '新建'],
  ['选中后直接打字', '编辑文字'],
];

export function ZoomControl() {
  const ctl = useContext(BoardContext);
  const pct = useComputed(() => Math.round(ctl.store.camera.value.z * 100));
  const openMenu = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), c = ctl.canvasEl!.getBoundingClientRect();
    ctl.menu.value = {
      x: r.right - c.left - 210, y: r.top - c.top - 6 - 3 * 28 - 10, items: [
        { label: '适配全部', icon: 'fit', sc: '⇧1', run: () => ctl.fitAll() },
        { label: '适配选中', sc: '⇧2', run: () => ctl.fitSelection(), disabled: !ctl.store.selection.peek().length },
        { label: '100%', sc: '⌘0', run: () => ctl.zoomTo(1) },
      ],
    };
  };
  return (
    <div class="cv-br">
      <div class="cv-zoom">
        <button class="tb" title="缩小" onClick={() => ctl.zoomBy(-0.1)}><Icon n="minus" /></button>
        <button class="pct" onClick={openMenu}>{pct.value}%</button>
        <button class="tb" title="放大" onClick={() => ctl.zoomBy(0.1)}><Icon n="plus" /></button>
      </div>
      <div class="cv-info">
        <button class="tb" aria-label="操作提示"><Icon n="info" /></button>
        <div class="cv-tips" role="tooltip">
          {TIPS.map(([k, v]) => <div key={k}><b>{k}</b><span>{v}</span></div>)}
        </div>
      </div>
    </div>
  );
}

/** Menu clicks must not blur an open text editor (the menu acts on its selection). */
const keepFocus = (e: MouseEvent) => e.preventDefault();

export function Menu() {
  const ctl = useContext(BoardContext);
  const m = ctl.menu.value;
  if (!m) return null;
  const close = () => { ctl.menu.value = null; };
  if (m.row) {
    return (
      <div class="menu row" style={{ left: Math.max(8, m.x), top: Math.max(8, m.y) }} onPointerDown={(e) => e.stopPropagation()} onMouseDown={keepFocus}>
        {m.items.map((it, i) => (typeof it === 'object' && 'run' in it ? (
          <button key={i} class={`mr${it.check ? ' on' : ''}`} title={it.label} aria-label={it.label} onClick={() => { close(); it.run(); }}>
            {it.swatch ? <i class="sw" style={{ background: it.swatch }} /> : it.icon && <Icon n={it.icon} />}
          </button>
        ) : null))}
      </div>
    );
  }
  return (
    <div class="menu" style={{ left: Math.max(8, m.x), top: Math.max(8, m.y) }} onPointerDown={(e) => e.stopPropagation()} onMouseDown={keepFocus}>
      {m.items.map((it: MenuItem, i) => {
        if (it === 'sep') return <div key={i} class="mi-sep" />;
        if ('header' in it) return <div key={i} class="mi-h">{it.header}</div>;
        return (
          <button key={i} class="mi" disabled={it.disabled} style={it.disabled ? { opacity: 0.4 } : undefined} onClick={() => { close(); it.run(); }}>
            {it.check ? <Icon n="check" /> : it.icon ? <Icon n={it.icon} /> : <svg class="i" />}
            <span>{it.label}</span>{it.sc && <span class="sc">{it.sc}</span>}
          </button>
        );
      })}
    </div>
  );
}

export function Empty() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  if (!s.loaded.value || s.order.value.length) return null;
  return (
    <div class="cv-empty">
      <b>空白画板</b>双击空白处快速新建图形、待办或图解；从「引入文件」放入文档或网页<br />拖动空白处框选 · 双指滑动或按住空格拖动平移 · 拖动节点边上的 ＋ 连线
    </div>
  );
}

export function DropZone({ label }: { label: string | null }) {
  if (!label) return null;
  return <div class="dropzone"><span><Icon n="import" />{label}</span></div>;
}

export const isPlaceTool = (t: string) => (PLACE_TOOLS as readonly string[]).includes(t);
