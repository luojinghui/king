// Floating board chrome: navigation chips + hint, dock, zoom control, popup menu, empty state, drop zone.
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { BoardContext, type MenuItem, type MenuSpec } from '../engine/controller';
import { DIAGRAM_TRAY, dockItems, hintFor, type DockItem } from '../engine/tools';
import { isInkTool, isGroup, isKnown, PLACE_TOOLS } from '../model';
import { accentHex } from '../theme';
import { Icon } from './Icon';
import { tr } from '../../shared/i18n';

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
        <button class="chip" data-chip="all" onClick={() => ctl.fitAll()}><Icon n="fit" />{tr('All', '全部')}</button>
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
  const canvas = s.kind.value === 'canvas';
  const compact = canvas && s.viewport.value.w < 560;
  const armedShape = tool === 'shape' ? s.shapeKind.value : null;
  const ro = s.readOnly.value;
  /** Popover above the dock button `el`, horizontally centered on it. */
  const above = (el: HTMLElement, spec: MenuSpec, h: number, w: number): MenuSpec => {
    const r = el.getBoundingClientRect(), c = ctl.canvasEl!.getBoundingClientRect();
    return { ...spec, x: Math.min(c.width - w - 8, r.left - c.left + r.width / 2 - w / 2), y: r.top - c.top - 10 - h };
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
      case 'diagrams':
        if (canvas && s.viewport.peek().w < 670) {
          const items = DIAGRAM_TRAY.map((t) => ({ label: t.title, icon: t.icon, run: () => ctl.setTool(t.tool) }));
          ctl.menu.value = above(el, { x: 0, y: 0, items }, 94, 210);
        } else ctl.toggleDiagramTray();
        return;
      default: ctl.setTool(t.tool);
    }
  };
  const more = (e: MouseEvent) => {
    const items: MenuItem[] = [
      { label: tr('Group', '分组'), icon: 'frame', sc: 'F', run: () => ctl.setTool('frame') },
      { label: tr('Connect', '连线'), icon: 'link', sc: 'L', run: () => ctl.setTool('link') },
      { label: tr('To-do List', '待办清单'), icon: 'todo', sc: 'D', run: () => ctl.setTool('todo') },
      { label: tr('Import', '引入文件'), icon: 'import', run: () => { s.drawer.value = { ...dr, open: true, query: '' }; } },
      'sep', ...DIAGRAM_TRAY.map((t) => ({ label: t.title, icon: t.icon, run: () => ctl.setTool(t.tool) })),
      'sep', ...ctl.newFileMenu(0, 0).items,
    ];
    ctl.menu.value = above(e.currentTarget as HTMLElement, { x: 0, y: 0, items }, 338, 210);
  };
  return (
    <div class="dock">
      {dockItems(canvas, ro, compact).map((t, i) => {
        if (!t) return <span key={i} class="dsep" />;
        if (t.tool === 'diagrams') {
          return (
            <button key={t.tool} class={`tb tray-t${tray ? ' open' : ''}`} title={tray ? tr('Hide diagrams', '收起图解') : t.title} data-tool={t.tool} onClick={click(t)}>
              <Icon n={t.icon} /><Icon n={tray ? 'chevL' : 'chevR'} />
            </button>
          );
        }
        const on = t.tool === 'drawer' ? dr.open : t.tool === tool;
        const icon = t.tool === 'shape' && armedShape ? armedShape : t.icon;
        return (
          <button key={t.tool} class={`tb${on ? ' on' : ''}${t.tool === 'shape' ? ' more' : ''}`} title={t.title} data-tool={t.tool} aria-label={t.title} aria-pressed={on} onClick={click(t)}>
            <Icon n={icon} />
          </button>
        );
      })}
      {!ro && compact && <button class="tb" aria-label={tr('More tools', "更多工具")} title={tr('More tools', "更多工具")} onClick={more}><Icon n="more" /></button>}
      {!ro && (!canvas || s.viewport.value.w >= 670) && (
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
  [tr('Drag empty space', '拖动空白处'), tr('Marquee select', '框选')],
  [tr('Two-finger swipe / Space + drag', '双指滑动 / 空格 + 拖动'), tr('Pan', '平移画布')],
  [tr('⌘ + scroll / pinch', '⌘ + 滚轮 / 双指捏合'), tr('Zoom', '缩放')],
  [tr('Double-click empty space', '双击空白处'), tr('New', '新建')],
  [tr('Type after selecting', '选中后直接打字'), tr('Edit text', '编辑文字')],
];

export function ZoomControl() {
  const ctl = useContext(BoardContext);
  const pct = useComputed(() => Math.round(ctl.store.camera.value.z * 100));
  const openMenu = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), c = ctl.canvasEl!.getBoundingClientRect();
    ctl.menu.value = {
      x: r.right - c.left - 210, y: r.top - c.top < 110 ? r.bottom - c.top + 8 : r.top - c.top - 6 - 3 * 28 - 10, items: [
        { label: tr('Fit All', '适配全部'), icon: 'fit', sc: '⇧1', run: () => ctl.fitAll() },
        { label: tr('Fit Selection', '适配选中'), sc: '⇧2', run: () => ctl.fitSelection(), disabled: !ctl.store.selection.peek().length },
        { label: '100%', sc: '⌘0', run: () => ctl.zoomTo(1) },
      ],
    };
  };
  return (
    <div class="cv-br">
      <div class="cv-zoom">
        <button class="tb" title={tr('Zoom Out', "缩小")} onClick={() => ctl.zoomBy(-0.1)}><Icon n="minus" /></button>
        <button class="pct" onClick={openMenu}>{pct.value}%</button>
        <button class="tb" title={tr('Zoom In', "放大")} onClick={() => ctl.zoomBy(0.1)}><Icon n="plus" /></button>
      </div>
      <div class="cv-info">
        <button class="tb" aria-label={tr('Tips', "操作提示")}><Icon n="info" /></button>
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
  if (!s.loaded.value || s.order.value.length || isInkTool(s.tool.value)) return null;
  return (
    <div class="cv-empty">
      <b>{tr('Empty board', '空白画板')}</b>{tr('Double-click to add a shape, to-do, or diagram. Use Import to add files or pages.', '双击空白处快速新建图形、待办或图解；从「引入文件」放入文档或网页')}<br />{tr('Drag to select · swipe or Space-drag to pan · drag + on a node to connect', '拖动空白处框选 · 双指滑动或按住空格拖动平移 · 拖动节点边上的 ＋ 连线')}
    </div>
  );
}

export function DropZone({ label }: { label: string | null }) {
  if (!label) return null;
  return <div class="dropzone"><span><Icon n="import" />{label}</span></div>;
}

export const isPlaceTool = (t: string) => (PLACE_TOOLS as readonly string[]).includes(t);
