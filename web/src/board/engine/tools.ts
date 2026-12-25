// Tool sets (dock) and node factories for placement tools. spec/v7/06-canvas.md §1.3, 07-diagram.md §1.
import type { BoardNode, CardData, ShapeKind } from '../../bridge/schema';
import type { IconName } from '../icons';
import { PLACE_TOOLS, type Tool } from '../model';
import { topic } from '../diagrams/mind';
import { randomTints } from '../diagrams/seq';
import { newId } from './store';
import { boardPrefs } from './prefs';
import { tr } from '../../shared/i18n';

export type DockAction = Tool | 'drawer' | 'new' | 'diagrams';
export type DockItem = { tool: DockAction; icon: IconName; title: string } | null;

const NAV: DockItem[] = [
  { tool: 'select', icon: 'cursor', title: tr('Select V', '选择 V') }, { tool: 'hand', icon: 'hand', title: tr('Pan H', '平移 H') },
];
const INK: DockItem[] = [
  { tool: 'brush', icon: 'brush', title: tr('Brush B', '画笔 B') }, { tool: 'eraser', icon: 'eraser', title: tr('Eraser E', '橡皮擦 E') },
];
const CONTENT: DockItem[] = [
  { tool: 'frame', icon: 'frame', title: tr('Group F', '分组 F') }, { tool: 'sticky', icon: 'sticky', title: tr('Sticky S', '便签 S') },
  { tool: 'text', icon: 'text', title: tr('Text T', '文本 T') }, { tool: 'shape', icon: 'shape', title: tr('Shape R', '图形 R') },
  { tool: 'link', icon: 'link', title: tr('Connect L', '连线 L') }, { tool: 'todo', icon: 'todo', title: tr('To-do D', '待办清单 D') }, null,
  { tool: 'new', icon: 'newfile', title: tr('New MD / JSON / Board', '新建 Markdown / JSON / 白板') },
  { tool: 'drawer', icon: 'import', title: tr('Import files (docs / web / PDF / images)', '引入文件（文档 / 网页 / PDF / 图片）') }, null,
  { tool: 'diagrams', icon: 'diagram', title: tr('Diagrams: mind map / flowchart / sequence', '图解：思维导图 / 流程图 / 时序图') },
];

export const DOCK = [...NAV, null, ...INK, null, ...CONTENT];
const FLOW_DOCK = [...NAV, null, ...CONTENT];
const SMALL_DOCK = [...NAV, null, ...INK, null, ...CONTENT.filter((i) => i && ['sticky', 'text', 'shape'].includes(i.tool))];

export function dockItems(canvas: boolean, readOnly: boolean, compact: boolean) {
  const nav: DockItem[] = [
    { tool: 'select', icon: 'cursor', title: tr('Select V', '选择 V') }, { tool: 'hand', icon: 'hand', title: tr('Pan H', '平移 H') },
  ];
  const ink: DockItem[] = [
    { tool: 'brush', icon: 'brush', title: tr('Brush B', '画笔 B') }, { tool: 'eraser', icon: 'eraser', title: tr('Eraser E', '橡皮擦 E') },
  ];
  const content: DockItem[] = [
    { tool: 'frame', icon: 'frame', title: tr('Group F', '分组 F') }, { tool: 'sticky', icon: 'sticky', title: tr('Sticky S', '便签 S') },
    { tool: 'text', icon: 'text', title: tr('Text T', '文本 T') }, { tool: 'shape', icon: 'shape', title: tr('Shape R', '图形 R') },
    { tool: 'link', icon: 'link', title: tr('Connect L', '连线 L') }, { tool: 'todo', icon: 'todo', title: tr('To-do D', '待办清单 D') }, null,
    { tool: 'new', icon: 'newfile', title: tr('New MD / JSON / Board', '新建 Markdown / JSON / 白板') },
    { tool: 'drawer', icon: 'import', title: tr('Import files (docs / web / PDF / images)', '引入文件（文档 / 网页 / PDF / 图片）') }, null,
    { tool: 'diagrams', icon: 'diagram', title: tr('Diagrams: mind map / flowchart / sequence', '图解：思维导图 / 流程图 / 时序图') },
  ];
  if (readOnly) return nav;
  if (!canvas) return [...nav, null, ...content];
  if (compact) return [...nav, null, ...ink, null, ...content.filter((i) => i && ['sticky', 'text', 'shape'].includes(i.tool))];
  return [...nav, null, ...ink, null, ...content];
}

/** Diagram tray revealed by 「图解」. */
export const DIAGRAM_TRAY: { tool: Tool; icon: IconName; title: string }[] = [
  { tool: 'mind', icon: 'mind', title: tr('Mind Map', '思维导图') },
  { tool: 'flow', icon: 'flow', title: tr('Flowchart (editable shapes)', '流程图（可编辑图形）') },
  { tool: 'seq', icon: 'seq', title: tr('Sequence', '时序图') },
];

/** Shapes offered by the 「图形」 popover. */
export const SHAPES: { k: ShapeKind; title: string }[] = [
  { k: 'rect', title: tr('Rectangle', '矩形') }, { k: 'round', title: tr('Rounded', '圆角矩形') }, { k: 'ellipse', title: tr('Ellipse', '椭圆') }, { k: 'diamond', title: tr('Diamond', '菱形') },
];

export const TOOL_KEYS: Record<string, Tool> = { b: 'brush', e: 'eraser', v: 'select', h: 'hand', f: 'frame', s: 'sticky', t: 'text', l: 'link', r: 'shape', d: 'todo' };

/** Default shape sizes (world units). */
export const SHAPE_SIZE: Record<ShapeKind, [number, number]> = { rect: [160, 90], round: [160, 90], ellipse: [150, 100], diamond: [150, 110] };

export function makeShape(shape: ShapeKind, x: number, y: number, t = ''): BoardNode {
  const [w, h] = SHAPE_SIZE[shape];
  return { id: newId('s'), k: 'shape', shape, x: Math.round(x), y: Math.round(y), w, h, t, color: 'blue' };
}

/** New node for a placement tool at world point (top-left). Flowcharts are shape groups (Controller.place). */
export function makeNode(tool: Tool, x: number, y: number, shape: ShapeKind = 'rect'): BoardNode | null {
  const base = { id: newId('x'), x: Math.round(x), y: Math.round(y) };
  switch (tool) {
    case 'shape': return makeShape(shape, x, y);
    case 'frame': return { ...base, k: 'frame', w: 440, h: 300, title: tr('New Group', '新分组'), color: 'teal' };
    case 'sticky': return { ...base, k: 'sticky', t: tr('Double-click to edit', '双击编辑'), color: 'yellow' };
    case 'text': return { ...base, k: 'text', t: tr('Title', '标题文字') };
    case 'mind': return { ...base, k: 'mind', dir: boardPrefs.peek().mindDir, title: tr('New Map', '新导图'), color: 'blue', tree: topic(tr('Center', '中心主题'), [topic(tr('Branch 1', '分支 1')), topic(tr('Branch 2', '分支 2')), topic(tr('Branch 3', '分支 3'))]) };
    case 'todo': return {
      ...base, k: 'todo', title: tr('To-do', '待办'), color: 'blue',
      items: [{ id: newId('t'), t: tr('First item', '第一件事') }, { id: newId('t'), t: tr('Second item', '第二件事') }],
    };
    case 'seq': return { ...base, k: 'seq', title: tr('New Sequence', '新时序'), color: 'violet', seq: { parts: [tr('Client', '客户端'), tr('Server', '服务端')], msgs: [[0, 1, 'request'], [1, 0, 'response', true]], colors: randomTints(2) } };
    default: return null;
  }
}

/** Reference node for a file: HTML → live embed, everything else → card. */
export function refNode(card: Pick<CardData, 'ref' | 'type'>, x: number, y: number): BoardNode {
  const base = { id: newId('r'), x: Math.round(x), y: Math.round(y), ref: card.ref };
  return card.type === 'html' ? { ...base, k: 'html' } : { ...base, k: 'card' };
}

export const hintFor = (tool: Tool, linkFrom: string | null) =>
  tool === 'brush' ? tr('Drag to draw · Space-drag to pan · Esc to exit', '拖动绘制 · 空格拖动平移 · Esc 退出画笔')
    : tool === 'eraser' ? tr('Swipe to erase a stroke · B for brush · Esc to exit', '扫过整笔擦除 · B 返回画笔 · Esc 退出')
    : tool === 'link' ? (linkFrom ? tr('Pick the end node', '选择终点节点') : tr('Pick the start node', '选择起点节点'))
    : (PLACE_TOOLS as readonly Tool[]).includes(tool) ? tr('Click the canvas to place · esc to cancel', '点击画布放置 · esc 取消')
      : tr('Drag to select · swipe or Space-drag to pan · double-click to create · type to edit', '拖动空白处框选 · 双指滑动 / 空格+拖动平移 · 双击空白处新建 · 选中后直接打字编辑');
