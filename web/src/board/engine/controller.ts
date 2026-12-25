// High-level board operations shared by pointer/keyboard handlers, chrome and the native bridge.
import { batch, effect, signal } from '@preact/signals';
import { createContext } from 'preact';
import type { Accent, BoardNode, CardData, FileListItem, FileRef, FindResult, MindTopic, NewFileKind, SeqMsg, ShapeKind, TodoItem } from '../../bridge/schema';
import { refKey } from '../../bridge/schema';
import type { Box, NodePatch, Pt, Tool } from '../model';
import type { IconName } from '../icons';
import { inkStyle } from './ink';
import { isInkTool, isGroup, isKnown, TEXT_KINDS } from '../model';
import { post, request } from '../port';
import { addChild, addSibling, findTopic, moveTopic, neighbour, removeTopic, renameTopic, toggleCollapse, topic } from '../diagrams/mind';
import { flowToShapes, flowTemplate, mindToShapes, type ShapeGroup } from '../diagrams/shapes';
import { addMsg, addPart, colorPart, moveMsg, movePart, nextMsg, patchMsg, removeMsg, removePart, renamePart, rowIndexAt } from '../diagrams/seqEdit';
import { fillTints, type SeqData } from '../diagrams/seq';
import { addItem, removeItem, renameItem, toggleItem } from '../diagrams/todo';
import { matchBoard, wrapIndex } from '../find/find';
import { centerOn, clampZ, fitBox, screenToWorld, zoomAt } from './camera';
import { boardBounds, boundsOf, boxOf, FRAME_PAD, fitFrameBox, growToContain, hostFrame, inside, membersOf, TAB_H } from './geometry';
import { layers, refsOf, stats } from './layers';
import { BoardStore, newId } from './store';
import { makeNode, makeShape, refNode, SHAPE_SIZE, SHAPES } from './tools';
import { tr } from '../../shared/i18n';

export const SAVE_DELAY = 1000;

export type MenuItem =
  | { label: string; icon?: IconName; swatch?: string; check?: boolean; sc?: string; disabled?: boolean; run: () => void }
  | { header: string }
  | 'sep';
/** `row`: icon-only horizontal popover (labels become tooltips). */
export interface MenuSpec { x: number; y: number; items: MenuItem[]; row?: boolean }

const TRAY_KEY = 'king.board.diagramTray';
const readTray = () => { try { return localStorage.getItem(TRAY_KEY) === '1'; } catch { return false; } };

export class Controller {
  readonly store = new BoardStore();
  readonly ink = signal({ pen: inkStyle({}), marker: inkStyle({ brush: 'marker' }) });
  readonly brush = signal<'pen' | 'marker'>('pen');
  readonly paletteClosed = signal(false);
  /** While drawing, hold the camera fixed and keep the draft out of history and saves. */
  cancelInk: (() => void) | null = null;
  canvasEl: HTMLElement | null = null;
  /** Popup menu (screen coords relative to the canvas). */
  readonly menu = signal<MenuSpec | null>(null);
  /** 「新建文件」 name prompt: kind, world point for the card, screen point for the field. */
  readonly prompt = signal<{ kind: NewFileKind; at: Pt; sx: number; sy: number } | null>(null);
  /** Diagram tray in the dock (思维导图 / 流程图 / 时序图); collapsed by default, remembered across boards. */
  readonly diagramTray = signal(readTray());
  private saveTimer: ReturnType<typeof setTimeout> | null = null;
  private uiTimer: ReturnType<typeof setTimeout> | null = null;
  private disposers: (() => void)[] = [];

  constructor(private emit = true) {
    this.store.onChange = () => this.scheduleSave();
    if (emit) {
      this.disposers.push(effect(() => {
        const s = this.store;
        // Track everything the inspector depends on.
        s.rev.value; s.selection.value; s.canUndo.value; s.canRedo.value; s.loaded.value;
        this.scheduleUiState();
      }));
    }
  }
  dispose() { this.disposers.forEach((d) => d()); }

  // ---------- coordinates ----------
  viewSize() { const v = this.store.viewport.peek(); return { w: v.w, h: v.h }; }
  clientToWorld(cx: number, cy: number): Pt {
    const r = this.canvasEl?.getBoundingClientRect() ?? { left: 0, top: 0 };
    return screenToWorld(this.store.camera.peek(), cx - r.left, cy - r.top);
  }
  viewCenterWorld(): Pt { const { w, h } = this.viewSize(); return screenToWorld(this.store.camera.peek(), w / 2, h / 2); }

  // ---------- camera ----------
  fitBox(box: Box, pad = 70, maxZ = 1.1) { const { w, h } = this.viewSize(); this.store.camera.value = fitBox(box, w, h, pad, maxZ); }
  fitAll(maxZ = 1.1) { this.fitBox(boardBounds(this.store.peekAll()), 70, maxZ); }
  fitNodes(ids: string[], pad = 50, maxZ = 1) {
    const b = boundsOf(ids.map((id) => this.store.get(id)).filter((n): n is BoardNode => !!n).map(boxOf).filter((x): x is Box => !!x));
    if (b) this.fitBox({ x: b.x, y: b.y - TAB_H, w: b.w, h: b.h + TAB_H }, pad, maxZ);
  }
  fitSelection() { const s = this.store.selection.peek(); s.length ? this.fitNodes(s, 80, 1) : this.fitAll(); }
  zoomBy(d: number) {
    const { w, h } = this.viewSize();
    const c = this.store.camera.peek();
    this.store.camera.value = zoomAt(c, +clampZ(c.z + d).toFixed(2), w / 2, h / 2);
  }
  zoomTo(z: number) { const { w, h } = this.viewSize(); this.store.camera.value = zoomAt(this.store.camera.peek(), z, w / 2, h / 2); }
  centerNode(id: string) {
    const n = this.store.get(id); const b = n && boxOf(n);
    if (!b) return;
    const { w, h } = this.viewSize();
    this.store.camera.value = centerOn(this.store.camera.peek(), b, w, h);
  }

  // ---------- selection & tools ----------
  select(ids: string[], opts: { fit?: boolean } = {}) {
    if (this.cancelInk) return;
    batch(() => {
      if (ids.length && isInkTool(this.store.tool.peek())) this.setTool('select');
      this.paletteClosed.value = false;
      this.store.selection.value = ids.filter((id) => this.store.get(id));
      this.store.selEdge.value = null;
      const ms = this.store.mindSel.peek();
      if (ms && !ids.includes(ms.region)) this.store.mindSel.value = null;
      const qs = this.store.seqSel.peek();
      if (qs && !ids.includes(qs.region)) this.store.seqSel.value = null;
    });
    if (opts.fit && ids.length) this.fitNodes(ids, ids.length === 1 && this.isGroupId(ids[0]) ? 50 : 80, 1);
  }
  private isGroupId(id: string) { const n = this.store.get(id); return !!n && isGroup(n); }
  toggleSelect(id: string) {
    const s = this.store.selection.peek();
    this.select(s.includes(id) ? s.filter((x) => x !== id) : [...s, id]);
  }
  selectAll() { this.select(this.store.peekAll().filter(isKnown).map((n) => n.id)); }
  clearSelection() { batch(() => { this.store.selection.value = []; this.store.selEdge.value = null; this.store.mindSel.value = null; this.store.seqSel.value = null; }); }
  toggleDiagramTray(open = !this.diagramTray.peek()) {
    this.diagramTray.value = open;
    try { localStorage.setItem(TRAY_KEY, open ? '1' : '0'); } catch { /* storage unavailable */ }
  }
  setTool(t: Tool) {
    const s = this.store;
    if (this.cancelInk || (isInkTool(t) && (s.readOnly.peek() || s.kind.peek() !== 'canvas'))) return;
    batch(() => {
      if (isInkTool(t)) {
        this.clearSelection();
        s.hover.value = null;
        s.drawer.value = { ...s.drawer.peek(), open: false };
        this.menu.value = null;
        this.paletteClosed.value = false;
      }
      s.tool.value = t;
      s.linkFrom.value = null;
    });
  }

  deleteSelection() {
    const s = this.store;
    const e = s.selEdge.peek();
    if (e) { s.removeEdge(e); return; }
    const ms = s.mindSel.peek();
    if (ms) { this.mindDelete(); return; }
    if (s.seqSel.peek()) { this.seqDelete(); return; }
    if (s.selection.peek().length) s.remove(s.selection.peek());
  }

  // ---------- frame auto-size ----------

  /**
   * Nodes dropped mostly into a frame (center inside) but sticking out: grow the frame so they become
   * full members. Runs inside the caller's transaction so one undo reverts move + growth.
   */
  absorbIntoFrames(ids: Iterable<string>) {
    const s = this.store;
    for (const id of ids) {
      const n = s.get(id), b = n && boxOf(n);
      if (!n || !b || n.k === 'frame' || n.k === 'ink') continue;
      const all = s.peekAll();
      if (all.some((f) => f.k === 'frame' && inside(b, boxOf(f)!))) continue;
      const f = hostFrame(all, n);
      if (f?.k !== 'frame') continue;
      const g = growToContain(boxOf(f)!, b);
      s.setNode({ ...f, x: Math.round(g.x), y: Math.round(g.y), w: Math.round(g.w), h: Math.round(g.h) });
    }
  }

  /** 「适应内容」: shrink or grow the selected frame to hug its members. */
  fitFrameToContent(id = this.store.selection.peek()[0]) {
    const s = this.store, f = id ? s.get(id) : undefined;
    if (f?.k !== 'frame') return;
    const b = fitFrameBox(s.peekAll(), f);
    if (!b) return;
    s.tx('fit frame', () => s.setNode({ ...f, x: Math.round(b.x), y: Math.round(b.y), w: Math.round(b.w), h: Math.round(b.h) }));
  }

  /** Pinch (scale) or smart zoom (no scale) around a point in canvas coordinates. */
  magnify(scale: number | null | undefined, x: number, y: number) {
    const c = this.store.camera.peek();
    if (scale) { this.store.camera.value = zoomAt(c, c.z * scale, x, y); return; }
    if (Math.abs(c.z - 1) > 0.01) this.store.camera.value = zoomAt(c, 1, x, y);
    else this.fitAll();
  }

  // ---------- creation ----------
  place(tool: Tool, p: Pt, shape: ShapeKind = this.store.shapeKind.peek()): BoardNode | null {
    if (tool === 'flow') {
      const g = this.insertGroup(flowTemplate(newId, p.x, p.y), 'add flowchart');
      batch(() => { this.setTool('select'); this.select(g ? [g.nodes[0].id] : []); });
      return g?.nodes[0] ?? null;
    }
    let n = makeNode(tool, p.x, p.y, shape);
    if (!n) return null;
    // Shapes are placed centered on the click.
    if (n.k === 'shape') n = { ...n, x: Math.round(p.x - n.w / 2), y: Math.round(p.y - n.h / 2) };
    const node = n;
    this.store.tx('add', () => { this.store.add(node); this.absorbIntoFrames([node.id]); });
    batch(() => { this.setTool('select'); this.select([node.id]); });
    if (node.k === 'shape') this.store.editing.value = { id: node.id };
    if (node.k === 'mind') { this.mindSelect(node.id, node.tree.id); this.store.editing.value = { id: node.id, topic: node.tree.id }; }
    return node;
  }

  /** Adds a frame + shapes + edges group as one undo step. */
  insertGroup(g: ShapeGroup, label = 'add group'): ShapeGroup | null {
    if (this.store.readOnly.peek()) return null;
    this.store.tx(label, () => {
      for (const n of g.nodes) this.store.add(n);
      for (const e of g.edges) this.store.addEdge(e);
    });
    return g;
  }

  /** Legacy flow region → editable shapes in a frame at the same place; board edges move to the frame. */
  convertFlow(id: string) {
    const s = this.store, n = s.get(id);
    if (n?.k !== 'flow' || s.readOnly.peek()) return;
    const g = flowToShapes(newId, n.x, n.y, n.title, n.flow);
    const frame = g.nodes[0].id;
    s.tx('convert flow', () => {
      const edges = s.edges.peek().map((e) => (e.a === id ? { ...e, a: frame } : e.b === id ? { ...e, b: frame } : e));
      for (const x of g.nodes) s.add(x);
      s.edges.value = [...edges, ...g.edges];
      s.remove([id]);
    });
    this.select([frame], { fit: true });
  }

  /** Mind map → flowchart shapes next to it, linked by a dashed 「转换」 edge. */
  mindToFlowchart(id: string) {
    const m = this.store.get(id);
    if (m?.k !== 'mind') return;
    const b = boxOf(m)!;
    const g = this.insertGroup(mindToShapes(newId, m.x + b.w + 80, m.y, m.title, m.tree), 'mind to flow');
    if (!g) return;
    this.store.addEdge({ id: newId('e'), a: m.id, b: g.nodes[0].id, l: tr('Convert', '转换'), dash: true });
    this.select([g.nodes[0].id], { fit: true });
  }

  /** Quick connect: edge to an existing node. */
  connect(from: string, to: string) {
    if (from === to || !this.store.get(to) || this.store.get(from)?.k === 'ink' || this.store.get(to)?.k === 'ink') return;
    const dup = this.store.edges.peek().some((e) => (e.a === from && e.b === to));
    if (!dup) this.store.addEdge({ id: newId('e'), a: from, b: to });
    this.select([to]);
  }

  /**
   * Quick connect to empty space: a new shape (same kind and size as a shape source, else a rectangle)
   * centered at `at`, or placed next to the source on `side`, linked and ready for typing. One undo step.
   */
  connectNew(from: string, at: Pt | 'l' | 'r' | 't' | 'b') {
    const src = this.store.get(from), sb = src && boxOf(src);
    if (!src || !sb || src.k === 'ink') return;
    const kind: ShapeKind = src.k === 'shape' ? src.shape : 'rect';
    const [w, h] = src.k === 'shape' ? [src.w, src.h] : SHAPE_SIZE[kind];
    let c: Pt;
    if (typeof at === 'object') c = at;
    else {
      const gap = 90;
      c = at === 'r' ? { x: sb.x + sb.w + gap + w / 2, y: sb.y + sb.h / 2 }
        : at === 'l' ? { x: sb.x - gap - w / 2, y: sb.y + sb.h / 2 }
          : at === 'b' ? { x: sb.x + sb.w / 2, y: sb.y + sb.h + gap + h / 2 }
            : { x: sb.x + sb.w / 2, y: sb.y - gap - h / 2 };
    }
    const n = { ...makeShape(kind, c.x - w / 2, c.y - h / 2), w, h, color: src.k === 'shape' ? src.color : 'blue' } as BoardNode;
    this.store.tx('connect new', () => {
      this.store.add(n);
      this.store.addEdge({ id: newId('e'), a: from, b: n.id });
      this.absorbIntoFrames([n.id]);
    });
    this.select([n.id]);
    this.store.editing.value = { id: n.id };
  }

  // ---------- new files next to the board ----------
  /** Opens the name prompt for a new Markdown / JSON / board file at world point `at`. */
  promptNewFile(kind: NewFileKind, at: Pt = this.viewCenterWorld()) {
    const c = this.store.camera.peek();
    this.prompt.value = { kind, at, sx: at.x * c.z + c.x, sy: at.y * c.z + c.y };
  }

  /** Asks native to create the file (in the board's folder) and drops its card at `at`. */
  async createFile(kind: NewFileKind, name: string, at: Pt) {
    try {
      const card = await request<CardData>({ v: 1, type: 'files.create', kind, name });
      if (card?.ref) this.insertCards([card], { x: at.x - 110, y: at.y - 60 });
    } catch (e) {
      post({ v: 1, type: 'log', level: 'warn', message: `board: files.create failed: ${(e as Error).message}` });
    }
  }

  /** Double click on empty canvas: everything that can be created there. */
  quickMenu(sx: number, sy: number, at: Pt): MenuSpec {
    const put = (tool: Tool, shape?: ShapeKind) => () => { this.place(tool, at, shape); };
    return {
      x: sx, y: sy, items: [
        { header: tr('Shape', '图形') },
        { label: tr('Rectangle', '矩形'), icon: 'rect', sc: 'R', run: put('shape', 'rect') },
        { label: tr('Rounded', '圆角矩形'), icon: 'round', run: put('shape', 'round') },
        { label: tr('Ellipse', '椭圆'), icon: 'ellipse', run: put('shape', 'ellipse') },
        { label: tr('Diamond', '菱形'), icon: 'diamond', run: put('shape', 'diamond') },
        { label: tr('Sticky', '便签'), icon: 'sticky', sc: 'S', run: put('sticky') },
        { label: tr('Text', '文本'), icon: 'text', sc: 'T', run: put('text') },
        { label: tr('To-do List', '待办清单'), icon: 'todo', sc: 'D', run: put('todo') },
        'sep',
        { header: tr('Diagram', '图解') },
        { label: tr('Mind Map', '思维导图'), icon: 'mind', run: put('mind') },
        { label: tr('Flowchart', '流程图'), icon: 'flow', run: put('flow') },
        { label: tr('Sequence', '时序图'), icon: 'seq', run: put('seq') },
        'sep',
        { header: tr('New file and reference', '新建文件并引用') },
        { label: tr('MD Document', 'Markdown 文档'), icon: 'doc', run: () => this.promptNewFile('md', at) },
        { label: 'JSON', icon: 'braces', run: () => this.promptNewFile('json', at) },
        { label: tr('Board (new canvas)', '白板（新画板）'), icon: 'canvas', run: () => this.promptNewFile('canvas', at) },
      ],
    };
  }

  /** Dock 「图形」 popover: icons in a row; the active shape is marked only while the shape tool is armed. */
  shapeMenu(sx: number, sy: number): MenuSpec {
    const armed = this.store.tool.peek() === 'shape' ? this.store.shapeKind.peek() : null;
    const pick = (k: ShapeKind) => () => { this.store.shapeKind.value = k; this.setTool('shape'); };
    return { x: sx, y: sy, row: true, items: SHAPES.map(({ k, title }) => ({ label: tr(`${title} · click the canvas to place`, `${title} · 点击画布放置`), icon: k, check: armed === k, run: pick(k) })) };
  }
  newFileMenu(sx: number, sy: number): MenuSpec {
    return {
      x: sx, y: sy, items: [
        { header: tr('New file on the board', '新建文件，放到画板中') },
        { label: tr('MD Document', 'Markdown 文档'), icon: 'doc', run: () => this.promptNewFile('md') },
        { label: 'JSON', icon: 'braces', run: () => this.promptNewFile('json') },
        { label: tr('Board (new canvas)', '白板（新画板）'), icon: 'canvas', run: () => this.promptNewFile('canvas') },
      ],
    };
  }

  link(a: string, b: string) {
    if (a === b || this.store.get(a)?.k === 'ink' || this.store.get(b)?.k === 'ink') return;
    this.store.addEdge({ id: newId('e'), a, b });
    batch(() => { this.setTool('select'); this.select([b]); });
  }

  /** Place reference nodes for cards. `at`: world point, 'center' of viewport, or 'right' of existing content. */
  insertCards(cards: CardData[], at: Pt | 'center' | 'right' = 'center') {
    if (!cards.length) return;
    this.store.setCards(Object.fromEntries(cards.map((c) => [refKey(c.ref), c])));
    let p: Pt;
    if (at === 'right') {
      const b = boardBounds(this.store.peekAll());
      p = this.store.order.peek().length ? { x: b.x + b.w + 60, y: b.y + TAB_H } : this.viewCenterWorld();
    } else if (at === 'center') {
      const c = this.viewCenterWorld();
      p = { x: c.x - 110 - (cards.length - 1) * 125, y: c.y - 128 };
    } else p = at;
    const added: BoardNode[] = [];
    this.store.tx('insert refs', () => {
      let x = p.x;
      for (const c of cards) {
        const n = refNode(c, x, p.y);
        this.store.add(n);
        added.push(n);
        x += (boxOf(n)?.w ?? 220) + 30;
      }
      if (typeof at === 'object') this.absorbIntoFrames(added.map((n) => n.id));
    });
    this.select(added.map((n) => n.id));
    if (at === 'right') this.fitNodes(added.map((n) => n.id), 80, 1);
  }

  /** Drawer item dropped/clicked: add node immediately, resolve card data asynchronously. */
  async insertListItem(item: FileListItem, at: Pt | 'center') {
    const key = refKey(item.ref);
    const known = this.store.card(key).peek();
    const stub: CardData = known ?? {
      ref: item.ref, name: item.name, title: item.name.replace(/\.md$/, ''), type: item.type, accent: item.accent,
      pinned: false, modified: '', relTime: '', ...(item.ref.scope === 'project' ? { projectName: item.group.split(' / ')[0] } : {}),
    };
    this.insertCards([stub], at === 'center' ? 'center' : at);
    if (!known) await this.resolve([item.ref]);
  }

  async resolve(refs: FileRef[]) {
    try {
      const r = await request<Record<string, CardData>>({ v: 1, type: 'asset.resolve', refs });
      this.store.setCards(r);
    } catch { /* keep stub */ }
  }

  // ---------- node edits ----------
  patchNode(id: string, patch: NodePatch) {
    if (this.cancelInk) return;
    this.store.update(id, (n) => {
      if (n.k !== 'ink') return { ...n, ...patch } as BoardNode;
      if (!isKnown(n) || this.store.kind.peek() !== 'canvas') return n;
      const style = inkStyle({ ...n, ...patch });
      return style.brush === n.brush && style.color === n.color && style.width === n.width && style.opacity === n.opacity
        ? n : { ...n, ...style };
    });
  }

  openRef(ref: FileRef) {
    this.flushSave();
    const s = this.store;
    post({ v: 1, type: 'nav.open', ref, from: { camera: s.camera.peek(), selection: s.selection.peek() } });
  }

  /** 「成组」: a frame hugging the selected nodes (frames themselves are skipped). */
  groupSelection() {
    const s = this.store;
    const nodes = s.selection.peek().map((id) => s.get(id)).filter((n): n is BoardNode => !!n && n.k !== 'frame');
    const b = boundsOf(nodes.map(boxOf).filter((x): x is Box => !!x));
    if (!b || s.readOnly.peek()) return;
    const pad = FRAME_PAD + 12;
    const f: BoardNode = { id: newId('x'), k: 'frame', x: Math.round(b.x - pad), y: Math.round(b.y - pad), w: Math.round(b.w + 2 * pad), h: Math.round(b.h + 2 * pad), title: tr('New Group', '新分组'), color: 'teal' };
    s.tx('group', () => s.add(f, 0));
    this.select([f.id]);
    s.editing.value = { id: f.id, field: 'title' };
  }

  // ---------- edges ----------
  edgeFlip(id: string) { const e = this.store.edges.peek().find((x) => x.id === id); if (e) this.store.updateEdge(id, { a: e.b, b: e.a }); }
  edgeToggleDash(id: string) {
    const e = this.store.edges.peek().find((x) => x.id === id);
    if (!e) return;
    this.store.guardEdge(id, (x) => { const { dash, ...rest } = x; return dash ? rest : { ...x, dash: true }; });
  }
  edgeLabel(id: string, l: string) {
    const v = l.trim();
    this.store.guardEdge(id, (x) => { const { l: _old, ...rest } = x; return v ? { ...rest, l: v } : rest; });
  }

  /**
   * Starts in-place editing of whatever is selected (topic, seq label, shape/sticky/text, todo/frame/region title,
   * edge label). `seed`: the key the user typed, which replaces the text. Returns false when nothing is editable.
   */
  editSelection(seed?: string): boolean {
    const s = this.store;
    if (s.readOnly.peek()) return false;
    const seedPart = seed === undefined ? {} : { seed };
    const ms = s.mindSel.peek();
    if (ms) { s.editing.value = { id: ms.region, topic: ms.topic, ...seedPart }; return true; }
    const qs = s.seqSel.peek();
    if (qs) { s.editing.value = { id: qs.region, topic: `${qs.kind}${qs.i}`, ...seedPart }; return true; }
    const e = s.selEdge.peek();
    if (e) { s.editing.value = { id: e, field: 'label', ...seedPart }; return true; }
    const sel = s.selection.peek();
    const n = sel.length === 1 ? s.get(sel[0]) : undefined;
    if (!n) return false;
    if (TEXT_KINDS.includes(n.k)) { s.editing.value = { id: n.id, ...seedPart }; return true; }
    if (n.k === 'frame' || n.k === 'todo' || n.k === 'mind' || n.k === 'flow' || n.k === 'seq') {
      if (n.k === 'mind') {
        this.mindSelect(n.id, n.tree.id);
        if (seed !== undefined) s.editing.value = { id: n.id, topic: n.tree.id, seed };
        return true;
      }
      s.editing.value = { id: n.id, field: 'title', ...seedPart };
      return true;
    }
    return false;
  }

  // ---------- mind map ----------
  private mindCtx() {
    const ms = this.store.mindSel.peek();
    const n = ms && this.store.get(ms.region);
    return ms && n && n.k === 'mind' ? { ms, n } : null;
  }
  private setTree(id: string, tree: MindTopic) { this.store.update(id, (n) => (n.k === 'mind' ? { ...n, tree } : n)); }
  mindSelect(region: string, topicId: string) {
    batch(() => { this.store.mindSel.value = { region, topic: topicId }; this.store.selection.value = [region]; this.store.selEdge.value = null; });
  }
  mindAdd(kind: 'child' | 'sibling', edit = false) {
    const c = this.mindCtx(); if (!c) return;
    const t = topic(tr('New Topic', '新主题'));
    this.setTree(c.n.id, kind === 'child' ? addChild(c.n.tree, c.ms.topic, t) : addSibling(c.n.tree, c.ms.topic, t));
    this.mindSelect(c.n.id, t.id);
    if (edit) this.store.editing.value = { id: c.n.id, topic: t.id };
  }
  mindDelete() {
    const c = this.mindCtx(); if (!c) return;
    const r = removeTopic(c.n.tree, c.ms.topic);
    if (!r.select) return;
    this.setTree(c.n.id, r.tree);
    this.mindSelect(c.n.id, r.select);
  }
  mindRename(region: string, topicId: string, t: string) {
    const n = this.store.get(region);
    if (n?.k !== 'mind' || !t.trim()) return;
    const cur = findTopic(n.tree, topicId);
    if (cur && cur.n.t !== t) this.setTree(region, renameTopic(n.tree, topicId, t));
  }
  mindToggle(region: string, topicId: string) {
    const n = this.store.get(region);
    if (n?.k === 'mind') this.setTree(region, toggleCollapse(n.tree, topicId));
  }
  /** Drag-to-reparent: `id` becomes the last child of `target`. */
  mindMove(region: string, id: string, target: string) {
    const n = this.store.get(region);
    if (n?.k !== 'mind') return;
    const tree = moveTopic(n.tree, id, target);
    if (tree === n.tree) return;
    this.setTree(region, tree);
    this.mindSelect(region, id);
  }
  mindNav(key: 'ArrowLeft' | 'ArrowRight' | 'ArrowUp' | 'ArrowDown') {
    const c = this.mindCtx(); if (!c) return;
    const id = neighbour(c.n.tree, c.ms.topic, key, c.n.dir);
    if (id) this.mindSelect(c.n.id, id);
  }

  // ---------- sequence diagram ----------
  private seqCtx() {
    const q = this.store.seqSel.peek();
    const n = q && this.store.get(q.region);
    return q && n?.k === 'seq' ? { q, n } : null;
  }
  /** The node's diagram with one color per participant, so structural edits carry colors along with their participants. */
  private tinted(n: Extract<BoardNode, { k: 'seq' }>): SeqData {
    const q = n.seq;
    return q.colors && q.colors.length === q.parts.length ? q : { ...q, colors: fillTints(q, n.id) };
  }
  private setSeq(id: string, seq: SeqData) { this.store.update(id, (n) => (n.k === 'seq' && n.seq !== seq ? { ...n, seq } : n)); }
  seqSelect(region: string, kind: 'p' | 'm', i: number) {
    batch(() => {
      this.store.seqSel.value = { region, kind, i };
      this.store.selection.value = [region];
      this.store.selEdge.value = null;
      this.store.mindSel.value = null;
    });
  }
  /** Adds a participant after the selected one (or at the end) and starts renaming it. */
  seqAddPart(region: string) {
    const n = this.store.get(region);
    if (n?.k !== 'seq' || this.store.readOnly.peek()) return;
    const q = this.store.seqSel.peek();
    const at = q?.region === region && q.kind === 'p' ? q.i + 1 : n.seq.parts.length;
    this.setSeq(region, addPart(this.tinted(n), tr(`Participant ${n.seq.parts.length + 1}`, `参与者 ${n.seq.parts.length + 1}`), at));
    this.seqSelect(region, 'p', at);
    this.store.editing.value = { id: region, topic: `p${at}` };
  }
  seqAddMsg(region: string) {
    const n = this.store.get(region);
    if (n?.k !== 'seq' || this.store.readOnly.peek()) return;
    let seq = n.seq;
    if (seq.parts.length < 2) seq = addPart(this.tinted(n), tr(`Participant ${seq.parts.length + 1}`, `参与者 ${seq.parts.length + 1}`));
    const q = this.store.seqSel.peek();
    const { m, at } = nextMsg(seq, q?.region === region ? q : null);
    this.setSeq(region, addMsg(seq, m, at));
    this.seqSelect(region, 'm', at);
    this.store.editing.value = { id: region, topic: `m${at}` };
  }
  /** Message drawn from lifeline `from` to `to`, inserted at the row under region-local `y`; label edit follows. */
  seqInsertMsgAt(region: string, from: number, to: number, y: number) {
    const n = this.store.get(region);
    if (n?.k !== 'seq' || this.store.readOnly.peek()) return;
    const at = rowIndexAt(n.seq, y);
    this.setSeq(region, addMsg(n.seq, [from, to, tr('Message', '消息')], at));
    this.seqSelect(region, 'm', at);
    this.store.editing.value = { id: region, topic: `m${at}` };
  }
  seqDelete() {
    const c = this.seqCtx(); if (!c) return;
    const { q, n } = c;
    const seq = q.kind === 'p' ? removePart(this.tinted(n), q.i) : removeMsg(n.seq, q.i);
    this.setSeq(n.id, seq);
    const len = q.kind === 'p' ? seq.parts.length : seq.msgs.length;
    if (len) this.seqSelect(n.id, q.kind, Math.min(q.i, len - 1)); else this.store.seqSel.value = null;
  }
  seqMove(d: -1 | 1) {
    const c = this.seqCtx(); if (!c) return;
    const { q, n } = c;
    const base = q.kind === 'p' ? this.tinted(n) : n.seq;
    const seq = q.kind === 'p' ? movePart(base, q.i, d) : moveMsg(n.seq, q.i, d);
    if (seq === base) return;
    this.setSeq(n.id, seq);
    this.seqSelect(n.id, q.kind, q.i + d);
  }
  /** Recolors participant `i` (the header 「tab」, its lifeline activations follow). */
  seqColor(region: string, i: number, color: Accent) {
    const n = this.store.get(region);
    if (n?.k !== 'seq' || this.store.readOnly.peek()) return;
    this.setSeq(region, colorPart(n.seq, i, color, fillTints(n.seq, n.id)));
  }
  seqPatchMsg(region: string, i: number, p: Partial<{ a: number; b: number; t: string; ret: boolean }>) {
    const n = this.store.get(region);
    if (n?.k === 'seq') this.setSeq(region, patchMsg(n.seq, i, p));
  }
  /** Reverses the selected message (a→b becomes b→a). */
  seqFlip() {
    const c = this.seqCtx();
    if (!c || c.q.kind !== 'm') return;
    const m: SeqMsg | undefined = c.n.seq.msgs[c.q.i];
    if (m) this.seqPatchMsg(c.n.id, c.q.i, { a: m[1], b: m[0] });
  }
  seqRename(region: string, key: string, t: string) {
    const n = this.store.get(region), v = t.trim();
    if (n?.k !== 'seq' || !v) return;
    const i = +key.slice(1);
    this.setSeq(region, key[0] === 'p' ? renamePart(n.seq, i, v) : patchMsg(n.seq, i, { t: v }));
  }

  // ---------- to-do list ----------
  private setItems(id: string, fn: (items: TodoItem[]) => TodoItem[]) {
    this.store.update(id, (n) => (n.k === 'todo' ? { ...n, items: fn(n.items) } : n));
  }
  todoToggle(id: string, item: string) { if (!this.store.readOnly.peek()) this.setItems(id, (xs) => toggleItem(xs, item)); }
  todoRemove(id: string, item: string) { this.setItems(id, (xs) => removeItem(xs, item)); }
  /** Adds an empty row (after `after`, else at the end) and starts editing it. */
  todoAdd(id: string, after?: string) {
    if (this.store.readOnly.peek()) return;
    const it = { id: newId('t'), t: '' };
    this.setItems(id, (xs) => addItem(xs, it, after));
    this.select([id]);
    this.store.editing.value = { id, topic: it.id };
  }
  /** Commits a row edit; an emptied row is removed. `next`: ↩ continues with a new row below. */
  todoCommit(id: string, item: string, t: string, next = false) {
    const n = this.store.get(id);
    if (n?.k !== 'todo') return;
    const v = t.trim();
    this.store.editing.value = null;
    if (!v) { if (n.items.some((x) => x.id === item)) this.todoRemove(id, item); return; }
    if (n.items.find((x) => x.id === item)?.t !== v) this.setItems(id, (xs) => renameItem(xs, item, v));
    if (next) this.todoAdd(id, item);
  }

  // ---------- find ----------
  runFind(query: string, index: number): FindResult {
    const s = this.store;
    const m = matchBoard(s.peekAll(), query, (k) => s.card(k).peek());
    const i = wrapIndex(index, m.hits.length);
    s.find.value = { query, hits: m.hits, index: i, topics: m.topics };
    if (m.hits.length) this.centerNode(m.hits[i]);
    return { count: m.hits.length, index: i };
  }
  clearFind() { this.store.find.value = { query: '', hits: [], index: 0, topics: new Set() }; }

  // ---------- persistence & inspector ----------
  scheduleSave() {
    if (!this.emit) return;
    if (this.saveTimer) clearTimeout(this.saveTimer);
    this.saveTimer = setTimeout(() => { this.saveTimer = null; this.sendChanged(); }, SAVE_DELAY);
  }
  /** Send the pending `board.changed` now (no-op when nothing changed). */
  flushSave() {
    if (!this.saveTimer) return;
    clearTimeout(this.saveTimer);
    this.saveTimer = null;
    this.sendChanged();
  }
  private sendChanged() { post({ v: 1, type: 'board.changed', id: this.store.docId, doc: this.store.toDocument() }); }

  private scheduleUiState() {
    if (this.uiTimer) return;
    this.uiTimer = setTimeout(() => { this.uiTimer = null; this.emitUiState(); }, 60);
  }
  uiState() {
    const s = this.store;
    const nodes = s.peekAll();
    const cards = (k: string) => s.card(k).peek();
    const sel = s.selection.peek();
    const one = sel.length === 1 ? s.get(sel[0]) : undefined;
    return {
      v: 1 as const, type: 'ui.state' as const,
      canUndo: s.canUndo.peek(), canRedo: s.canRedo.peek(), selection: sel,
      layers: layers(nodes, cards),
      selected: one ?? null,
      stats: stats(nodes, s.edges.peek()),
      refs: refsOf(nodes),
      members: one?.k === 'frame' ? membersOf(nodes.filter(isKnown), one).length : null,
    };
  }
  emitUiState() { if (this.store.loaded.peek()) post(this.uiState()); }
}

export const BoardContext = createContext<Controller>(null as unknown as Controller);
