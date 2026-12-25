// Floating context toolbar above the current selection (screen space, follows pan/zoom). One place for the
// actions of whatever is selected: several nodes (成组 / 删除), a node by kind, a mind topic, a sequence
// participant/message or an edge. Hidden while dragging, drawing or editing text.
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import type { BoardNode, MindDir, ShapeKind } from '../../bridge/schema';
import type { Box } from '../model';
import { isKnown } from '../model';
import { BoardContext, type Controller, type MenuSpec } from '../engine/controller';
import { boundsOf, boxOf, edgeGeom, regionFit } from '../engine/geometry';
import { SHAPES } from '../engine/tools';
import { findTopic, toMarkdown, topicBox } from '../diagrams/mind';
import { seqBox } from '../diagrams/seqEdit';
import { partTint } from '../diagrams/seq';
import { ACCENT_KEYS, accentHex, STICKY, STICKY_KEYS } from '../theme';
import { copyText } from './menus';
import { Icon } from './Icon';
import type { IconName } from '../icons';
import { stepSize, TEXT_SIZES, textBold, textSize } from '../nodes/textStyle';
import { richActive, richState } from '../nodes/RichText';
import { BLOCK_TYPES, blockLabel, type BlockType, type InlineTag } from '../nodes/richMarkdown';
import { tr } from '../../shared/i18n';

type Ctx =
  | { k: 'multi'; ids: string[]; box: Box }
  | { k: 'node'; n: BoardNode; box: Box; handles?: Box }
  | { k: 'topic'; n: Extract<BoardNode, { k: 'mind' }>; topic: string; box: Box }
  | { k: 'seq'; n: Extract<BoardNode, { k: 'seq' }>; kind: 'p' | 'm'; i: number; box: Box }
  | { k: 'edge'; id: string; box: Box };

function context(ctl: Controller): Ctx | null {
  const s = ctl.store;
  const ed = s.editing.value;
  if (ed && !ed.topic && !ed.field && !s.readOnly.value) {
    // A text node keeps its bar while editing: it carries the formatting buttons.
    const n = s.node(ed.id)?.value;
    s.rev.value;
    const b = n?.k === 'text' ? boxOf(n) : null;
    return n && b ? { k: 'node', n, box: b } : null;
  }
  if (s.readOnly.value || ed || s.dragging.value || s.connecting.value || s.topicDrag.value || s.seqDraft.value) return null;
  s.rev.value; // re-anchor after edits
  const eid = s.selEdge.value;
  if (eid) {
    const e = s.edges.value.find((x) => x.id === eid);
    const a = e && s.node(e.a)?.value, b = e && s.node(e.b)?.value;
    const ba = a && boxOf(a), bb = b && boxOf(b);
    if (!e || !ba || !bb) return null;
    const g = edgeGeom(ba, bb);
    return { k: 'edge', id: eid, box: { x: g.mx - 20, y: g.my - 12, w: 40, h: 24 } };
  }
  const sel = s.selection.value;
  if (!sel.length) return null;
  if (sel.length > 1) {
    const box = boundsOf(sel.map((id) => s.node(id)?.value).filter((n): n is BoardNode => !!n).map(boxOf).filter((x): x is Box => !!x));
    return box ? { k: 'multi', ids: sel, box } : null;
  }
  const n = s.node(sel[0])?.value;
  const nb = n && boxOf(n);
  if (!n || !nb || !isKnown(n) || n.k === 'ink') return null;
  const ms = s.mindSel.value;
  if (ms && ms.region === n.id && n.k === 'mind') {
    const t = topicBox(n.tree, n.dir, ms.topic);
    const f = regionFit(n);
    if (t) return { k: 'topic', n, topic: ms.topic, box: { x: n.x + f.ox + t.x * f.s, y: n.y + f.oy + t.y * f.s, w: t.w * f.s, h: t.h * f.s } };
  }
  const qs = s.seqSel.value;
  if (qs && qs.region === n.id && n.k === 'seq') {
    const b = seqBox(n.seq, qs);
    const f = regionFit(n);
    if (b) return { k: 'seq', n, kind: qs.kind, i: qs.i, box: { x: n.x + f.ox + b.x * f.s, y: n.y + f.oy + b.y * f.s, w: b.w * f.s, h: b.h * f.s } };
  }
  // Regions and frames have a tab above them; keep the bar clear of it.
  const tab = n.k === 'frame' || n.k === 'mind' || n.k === 'flow' || n.k === 'seq' ? 34 : 0;
  // Single non-frame nodes also show quick-connect handles (ConnectHandles) above/below; keep clear of them too.
  return { k: 'node', n, box: { ...nb, y: nb.y - tab, h: nb.h + tab }, handles: n.k !== 'frame' ? nb : undefined };
}

const BAR_H = 36;
/** Screen px a quick-connect handle reaches beyond the node edge (offset 20 + half of its 18px size). */
const HANDLE_REACH = 29;

export function SelectionBar() {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const c = useComputed(() => context(ctl)).value;
  const cam = s.camera.value, vp = s.viewport.value;
  if (!c) return null;
  const sx = c.box.x * cam.z + cam.x, sy = c.box.y * cam.z + cam.y, sw = c.box.w * cam.z, sh = c.box.h * cam.z;
  if (sx + sw < 0 || sx > vp.w || sy + sh < 0 || sy > vp.h) return null;
  let above = sy, below = sy + sh;
  if (c.k === 'node' && c.handles) {
    const hy = c.handles.y * cam.z + cam.y;
    above = Math.min(above, hy - HANDLE_REACH);
    below = Math.max(below, hy + c.handles.h * cam.z + HANDLE_REACH);
  }
  const top = above - BAR_H - 12 >= 54 ? above - BAR_H - 12 : Math.min(vp.h - BAR_H - 90, below + 12);
  const left = Math.max(12, Math.min(vp.w - 12, sx + sw / 2));
  return (
    <div class="selbar" style={{ left, top }} onPointerDown={(e) => e.stopPropagation()}
      onMouseDown={(e) => { if (s.editing.peek() && !(e.target as HTMLElement).closest('select')) e.preventDefault(); }} onDblClick={(e) => e.stopPropagation()}>
      <Actions ctl={ctl} c={c} />
    </div>
  );
}

function Btn({ icon, title, run, on, disabled, label, danger }: { icon: IconName; title: string; run: () => void; on?: boolean; disabled?: boolean; label?: string; danger?: boolean }) {
  return (
    <button class={`sb${on ? ' on' : ''}${label ? ' lbl' : ''}${danger ? ' danger' : ''}`} title={title} aria-label={title} disabled={disabled} onClick={run}>
      <Icon n={icon} />{label && <span>{label}</span>}
    </button>
  );
}
const Sep = () => <span class="sb-sep" />;

/** Color button → swatch row popover under the bar. */
function ColorBtn({ ctl, n }: { ctl: Controller; n: BoardNode }) {
  const sticky = n.k === 'sticky', text = n.k === 'text';
  const cur = (n as { color?: string }).color;
  // Text: '' = default ink (follows the theme, light/dark).
  const keys: string[] = sticky ? STICKY_KEYS : text ? ['', ...ACCENT_KEYS] : ACCENT_KEYS;
  const hex = (k: string | undefined) => (sticky ? STICKY[k as keyof typeof STICKY] ?? STICKY.yellow
    : text && !k ? 'var(--text)' : accentHex(k, n.k === 'shape' || n.k === 'todo' ? 'blue' : 'slate'));
  const open = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), cv = ctl.canvasEl!.getBoundingClientRect();
    const w = keys.length * 30 + 10;
    const spec: MenuSpec = {
      x: r.left - cv.left + r.width / 2 - w / 2, y: r.bottom - cv.top + 8, row: true,
      items: keys.map((k) => ({ label: k || tr('Default', '默认'), swatch: hex(k), check: k === (cur ?? ''), run: () => ctl.patchNode(n.id, { color: (k || undefined) as never }) })),
    };
    ctl.menu.value = spec;
  };
  return <button class="sb" title={tr('Color', "颜色")} onClick={open}><i class="sb-dot" style={{ background: hex(cur) }} /></button>;
}

/** Participant color: same swatch row, applied to one sequence participant. */
function SeqColorBtn({ ctl, n, i }: { ctl: Controller; n: Extract<BoardNode, { k: 'seq' }>; i: number }) {
  const cur = partTint(n.seq, i, n.id);
  const open = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), cv = ctl.canvasEl!.getBoundingClientRect();
    const w = ACCENT_KEYS.length * 30 + 10;
    ctl.menu.value = {
      x: r.left - cv.left + r.width / 2 - w / 2, y: r.bottom - cv.top + 8, row: true,
      items: ACCENT_KEYS.map((k) => ({ label: k, swatch: accentHex(k), check: k === cur, run: () => ctl.seqColor(n.id, i, k) })),
    };
  };
  return <button class="sb" title={tr('Participant color', "参与者颜色")} onClick={open}><i class="sb-dot" style={{ background: accentHex(cur) }} /></button>;
}

function Actions({ ctl, c }: { ctl: Controller; c: Ctx }) {
  const s = ctl.store;
  const del = <Btn icon="trash" title={tr('Delete ⌫', "删除 ⌫")} danger run={() => ctl.deleteSelection()} />;
  switch (c.k) {
    case 'multi': {
      const hasFrame = c.ids.some((id) => s.get(id)?.k === 'frame');
      return <>
        <span class="sb-count">{tr(`${c.ids.length} selected`, `已选 ${c.ids.length} 项`)}</span><Sep />
        <Btn icon="frame" title={tr('Wrap in a group', "用分组框圈起来")} label={tr('Group', "成组")} disabled={hasFrame && c.ids.every((id) => s.get(id)?.k === 'frame')} run={() => ctl.groupSelection()} />
        <Btn icon="fit" title={tr('Zoom to selection ⇧2', "缩放到选中 ⇧2")} run={() => ctl.fitSelection()} />
        <Sep />{del}
      </>;
    }
    case 'edge': {
      const e = s.edges.peek().find((x) => x.id === c.id);
      return <>
        <Btn icon="text" title={tr('Edit label (double-click the line)', "编辑标签（双击连线）")} label={e?.l ? tr('Label', '标签') : tr('Add Label', '加标签')} run={() => { s.editing.value = { id: c.id, field: 'label' }; }} />
        <Btn icon="dashed" title={tr('Dashed', "虚线")} on={!!e?.dash} run={() => ctl.edgeToggleDash(c.id)} />
        <Btn icon="swap" title={tr('Reverse', "反转方向")} run={() => ctl.edgeFlip(c.id)} />
        <Sep />{del}
      </>;
    }
    case 'topic': {
      const f = findTopic(c.n.tree, c.topic);
      const root = c.n.tree.id === c.topic;
      const kids = f?.n.c?.length ?? 0;
      const pick = () => ctl.mindSelect(c.n.id, c.topic);
      return <>
        <Btn icon="plus" title={tr('Child ⇥', "子主题 ⇥")} label={tr('Child', "子主题")} run={() => { pick(); ctl.mindAdd('child', true); }} />
        <Btn icon="plus" title={tr('Sibling ↩', "同级主题 ↩")} label={tr('Sibling', "同级")} disabled={root} run={() => { pick(); ctl.mindAdd('sibling', true); }} />
        <Btn icon="text" title={tr('Edit · type or double-click', "编辑 · 直接打字 / 双击")} run={() => { s.editing.value = { id: c.n.id, topic: c.topic }; }} />
        {kids > 0 && !root && <Btn icon={f?.n.collapsed ? 'chevD' : 'chevU'} title={f?.n.collapsed ? tr('Expand branch', '展开分支') : tr('Collapse branch', '折叠分支')} run={() => ctl.mindToggle(c.n.id, c.topic)} />}
        <Sep />
        <Btn icon="trash" title={tr('Delete topic ⌫', "删除主题 ⌫")} danger disabled={root} run={() => ctl.mindDelete()} />
      </>;
    }
    case 'seq': {
      const q = c.n.seq;
      if (c.kind === 'p') {
        return <>
          <Btn icon="chevL" title={tr('Move left ⌥←', "左移 ⌥←")} disabled={c.i === 0} run={() => ctl.seqMove(-1)} />
          <Btn icon="chevR" title={tr('Move right ⌥→', "右移 ⌥→")} disabled={c.i >= q.parts.length - 1} run={() => ctl.seqMove(1)} />
          <Sep />
          <Btn icon="person" title={tr('Add participant on the right', "在右侧添加参与者")} label={tr('Participant', "参与者")} run={() => ctl.seqAddPart(c.n.id)} />
          <Btn icon="msg" title={tr('Send a message from here', "从这里发出消息")} label={tr('Message', "消息")} run={() => ctl.seqAddMsg(c.n.id)} />
          <Sep />
          <SeqColorBtn ctl={ctl} n={c.n} i={c.i} />
          <Sep />
          <Btn icon="trash" title={tr('Delete participant and messages ⌫', "删除参与者及其消息 ⌫")} danger run={() => ctl.seqDelete()} />
        </>;
      }
      const m = q.msgs[c.i];
      if (!m) return null;
      const [a, b, , ret] = m;
      const pick = (field: 'a' | 'b') => (e: Event) => ctl.seqPatchMsg(c.n.id, c.i, { [field]: +(e.currentTarget as HTMLSelectElement).value });
      return <>
        <select class="sb-sel" value={a} title={tr('From', "发送方")} onChange={pick('a')}>{q.parts.map((p, j) => <option key={j} value={j}>{p}</option>)}</select>
        <Icon n="msg" />
        <select class="sb-sel" value={b} title={tr('To', "接收方")} onChange={pick('b')}>{q.parts.map((p, j) => <option key={j} value={j}>{p}</option>)}</select>
        <Sep />
        <Btn icon="swap" title={tr('Reverse', "反转方向")} disabled={a === b} run={() => ctl.seqFlip()} />
        <Btn icon="dashed" title={ret ? tr('Return message (dashed)', '返回消息（虚线）') : tr('Make return message (dashed)', '设为返回消息（虚线）')} on={!!ret} run={() => ctl.seqPatchMsg(c.n.id, c.i, { ret: !ret })} />
        <Btn icon="chevU" title={tr('Move up ⌥↑', "上移 ⌥↑")} disabled={c.i === 0} run={() => ctl.seqMove(-1)} />
        <Btn icon="chevD" title={tr('Move down ⌥↓', "下移 ⌥↓")} disabled={c.i >= q.msgs.length - 1} run={() => ctl.seqMove(1)} />
        <Sep />
        <Btn icon="trash" title={tr('Delete message ⌫', "删除消息 ⌫")} danger run={() => ctl.seqDelete()} />
      </>;
    }
    case 'node': return <NodeActions ctl={ctl} n={c.n} del={del} />;
  }
}

const DIRS: { d: MindDir; icon: IconName; title: string }[] = [
  { d: 'right', icon: 'mind', title: tr('Mind Map · Right', '思维导图 · 向右') }, { d: 'down', icon: 'org', title: tr('Org Chart · Down', '组织结构 · 向下') }, { d: 'outline', icon: 'list', title: tr('Outline', '大纲') },
];

function NodeActions({ ctl, n, del }: { ctl: Controller; n: BoardNode; del: preact.JSX.Element }) {
  const s = ctl.store;
  switch (n.k) {
    case 'shape':
      return <>
        {SHAPES.map(({ k, title }) => <Btn key={k} icon={k} title={title} on={n.shape === k} run={() => ctl.patchNode(n.id, { shape: k as ShapeKind })} />)}
        <Sep /><ColorBtn ctl={ctl} n={n} />
        <Btn icon="flow" title={tr('Add next step ⇥', "接着画下一步 ⇥")} run={() => ctl.connectNew(n.id, 'r')} />
        <Sep />{del}
      </>;
    case 'sticky': case 'todo':
      return <>
        {n.k === 'todo' && <Btn icon="plus" title={tr('Add item', "添加事项")} label={tr('Item', "事项")} run={() => ctl.todoAdd(n.id)} />}
        <ColorBtn ctl={ctl} n={n} /><Sep />{del}
      </>;
    case 'frame':
      return <>
        <Btn icon="text" title={tr('Rename', "重命名")} run={() => { s.editing.value = { id: n.id, field: 'title' }; }} />
        <Btn icon="fit" title={tr('Fit Content', "适应内容")} label={tr('Fit Content', "适应内容")} run={() => ctl.fitFrameToContent(n.id)} />
        <ColorBtn ctl={ctl} n={n} /><Sep />{del}
      </>;
    case 'mind':
      return <>
        <Btn icon="plus" title={tr('Add a branch to the center', "给中心主题添加分支")} label={tr('Branch', "分支")} run={() => { ctl.mindSelect(n.id, n.tree.id); ctl.mindAdd('child', true); }} />
        <Sep />
        {DIRS.map((x) => <Btn key={x.d} icon={x.icon} title={x.title} on={n.dir === x.d} run={() => s.setMindDir(n.id, x.d)} />)}
        <Sep />
        <Btn icon="flow" title={tr('Convert to Flowchart', "转为流程图（可编辑图形）")} run={() => ctl.mindToFlowchart(n.id)} />
        <Btn icon="doc" title={tr('Copy as Markdown Outline', "复制为 Markdown 大纲")} run={() => void copyText(toMarkdown(n.tree))} />
        <ColorBtn ctl={ctl} n={n} /><Sep />{del}
      </>;
    case 'seq':
      return <>
        <Btn icon="person" title={tr('Add participant', "添加参与者")} label={tr('Participant', "参与者")} run={() => ctl.seqAddPart(n.id)} />
        <Btn icon="msg" title={tr('Add a message (or drag between lifelines)', "添加消息（也可以在生命线之间拖动）")} label={tr('Message', "消息")} run={() => ctl.seqAddMsg(n.id)} />
        <ColorBtn ctl={ctl} n={n} /><Sep />{del}
      </>;
    case 'flow':
      return <>
        <Btn icon="convert" title={tr('Split into editable shapes and lines', "拆成分组内的图形与连线，之后可以逐个编辑")} label={tr('Make Editable', "转为可编辑")} run={() => ctl.convertFlow(n.id)} />
        <Sep />{del}
      </>;
    case 'card': case 'html':
      return <>
        <Btn icon="reveal" title={tr('Open', "打开")} label={tr('Open', "打开")} run={() => ctl.openRef(n.ref)} />
        <Sep /><Btn icon="trash" title={tr('Remove from board (keep file) ⌫', "从画板移除（不删除文件）⌫")} danger run={() => ctl.deleteSelection()} />
      </>;
    case 'text':
      return <TextActions ctl={ctl} n={n} del={del} />;
    default:
      return <>
        <Btn icon="text" title={tr('Edit · type or double-click', "编辑 · 直接打字 / 双击")} run={() => ctl.editSelection()} />
        <Sep />{del}
      </>;
  }
}

const MARKS: { tag: InlineTag; title: string; icon?: IconName; label?: string }[] = [
  { tag: 'b', title: tr('Bold ⌘B', '粗体 ⌘B'), label: 'B' },
  { tag: 'i', title: tr('Italic ⌘I', '斜体 ⌘I'), label: 'I' },
  { tag: 's', title: tr('Strikethrough ⌘⇧X', '删除线 ⌘⇧X'), label: 'S' },
  { tag: 'mark', title: tr('Highlight ⌘⇧H', '高亮 ⌘⇧H'), icon: 'highlight' },
  { tag: 'code', title: tr('Inline code ⌘E', '行内代码 ⌘E'), icon: 'code' },
];
const LIST_BTNS: { type: BlockType; title: string; icon: IconName }[] = [
  { type: 'ol', title: tr('Numbered list · type 1. at line start', '有序列表 · 行首输入 1. 空格'), icon: 'olist' },
  { type: 'ul', title: tr('Bulleted list · type - at line start', '无序列表 · 行首输入 - 空格'), icon: 'list' },
  { type: 'todo', title: tr('To-do · type [] at line start', '待办 · 行首输入 [] 空格'), icon: 'todo' },
];

/** Free text. Selected: just 编辑 / 删除 — nothing changes the node until you enter editing. Editing: per-line
 *  block type, inline marks and the node's size / color. B bolds the selected text, or the whole node when
 *  nothing is selected. */
function TextActions({ ctl, n, del }: { ctl: Controller; n: Extract<BoardNode, { k: 'text' }>; del: preact.JSX.Element }) {
  const ed = richActive.value?.id === n.id ? richActive.value : null;
  if (!ed) {
    return <>
      <Btn icon="text" title={tr('Edit text · type or double-click', "编辑内容与格式 · 直接打字 / 双击")} label={tr('Edit', "编辑")} run={() => ctl.editSelection()} />
      <Sep />{del}
    </>;
  }
  const size = textSize(n), bold = textBold(n);
  const st = richState.value;
  const block = st.block;
  const openBlocks = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), cv = ctl.canvasEl!.getBoundingClientRect();
    ctl.menu.value = {
      x: r.left - cv.left, y: r.bottom - cv.top + 8,
      items: BLOCK_TYPES.map((b) => ({ label: b.label, sc: b.md.trim() || undefined, check: b.type === block, run: () => ed.setBlock(b.type) })),
    };
  };
  return <>
    <button class="sb lbl" title={tr('Line style', "当前行的样式")} onClick={openBlocks}>
      <span>{block ? blockLabel(block) : tr('Mixed', '混合')}</span><Icon n="chevD" />
    </button>
    {LIST_BTNS.map((x) => <Btn key={x.type} icon={x.icon} title={x.title} on={block === x.type} run={() => ed.setBlock(x.type)} />)}
    <Sep />
    <Btn icon="minus" title={tr('Smaller text', "缩小字号（整个文本）")} disabled={size <= TEXT_SIZES[0]} run={() => ctl.patchNode(n.id, { size: stepSize(size, -1) })} />
    <span class="sb-count sb-num" title={tr('Size', "字号")}>{size}</span>
    <Btn icon="plus" title={tr('Larger text', "放大字号（整个文本）")} disabled={size >= TEXT_SIZES[TEXT_SIZES.length - 1]} run={() => ctl.patchNode(n.id, { size: stepSize(size, 1) })} />
    <Sep />
    {MARKS.map((m) => {
      if (m.tag === 'b' && !st.range) {
        return <button key="b" class={`sb sb-m sb-b${bold ? ' on' : ''}`} title={tr('Bold all text (or the selection ⌘B)', "整个文本加粗（选中文字时只加粗选中部分 ⌘B）")} aria-label={tr('Bold all text', "整个文本加粗")}
          onClick={() => ctl.patchNode(n.id, { bold: !bold })}>B</button>;
      }
      return (
        <button key={m.tag} class={`sb${m.label ? ` sb-m sb-${m.tag}` : ''}${st.marks[m.tag] ? ' on' : ''}`} title={st.range ? m.title : tr(`${m.title} (select text first)`, `${m.title}（先选中文字）`)}
          aria-label={m.title} disabled={!st.range} onClick={() => ed.toggle(m.tag)}>
          {m.icon ? <Icon n={m.icon} /> : m.label}
        </button>
      );
    })}
    <ColorBtn ctl={ctl} n={n} />
    <Sep />
    <Btn icon="check" title={tr('Done ⌘↩ / esc', "完成编辑 ⌘↩ / esc")} run={() => { (document.activeElement as HTMLElement | null)?.blur(); }} />
  </>;
}
