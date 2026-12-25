// One component per node id; subscribes only to its own node signal (+ small computed flags),
// so dragging one node re-renders only that node.
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { refKey } from '../../bridge/schema';
import type { NodeOf, RegionNode } from '../model';
import type { ShapeKind } from '../../bridge/schema';
import { isKnown } from '../model';
import { BoardContext, type Controller } from '../engine/controller';
import { inkBox, inkGeometry, INKS } from '../engine/ink';
import { viewRect } from '../engine/camera';
import { intersects, membersOf, regionFit } from '../engine/geometry';
import { accentHex, STICKY } from '../theme';
import { Icon } from '../chrome/Icon';
import { Card } from '../card/Card';
import { post } from '../port';
import { Editable } from './Editable';
import { HtmlNode } from './HtmlNode';
import { MindView } from '../diagrams/MindView';
import { FlowView } from '../diagrams/FlowView';
import { SeqView } from '../diagrams/SeqView';
import { mindMenu } from '../chrome/menus';
import { TodoNode } from './TodoNode';
import { textBold, textSize } from './textStyle';
import { RichText } from './RichText';
import { tr } from '../../shared/i18n';

export function NodeView({ id }: { id: string }) {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const sig = s.node(id);
  const sel = useComputed(() => s.selection.value.includes(id));
  const hit = useComputed(() => { const f = s.find.value; return f.hits[f.index] === id; });
  const linkFrom = useComputed(() => s.linkFrom.value === id);
  if (!sig) return null;
  const n = sig.value;
  if (!isKnown(n)) return null; // unknown kinds are preserved in the file but not rendered
  const cls = `${sel.value ? ' sel' : ''}${hit.value ? ' hit' : ''}${linkFrom.value ? ' linkfrom' : ''}`;
  const pos = { left: n.x, top: n.y };
  switch (n.k) {
    case 'ink': return <InkView n={n} cls={cls} ctl={ctl} />;
    case 'frame': return <FrameNode n={n} cls={cls} ctl={ctl} />;
    case 'idea': return (
      <div class={`cv-node idea${cls}`} data-nid={n.id} style={pos}>
        <TextField ctl={ctl} n={n} />
        <small>{n.sub ?? ''}</small>
      </div>
    );
    case 'text': return (
      <div class={`cv-node text${cls}`} data-nid={n.id}
        style={{ ...pos, fontSize: textSize(n), fontWeight: textBold(n) ? 600 : 400, color: n.color ? accentHex(n.color) : undefined }}>
        <RichField ctl={ctl} n={n} />
        {n.sub && <small>{n.sub}</small>}
      </div>
    );
    case 'sticky': return (
      <div class={`cv-node sticky${cls}`} data-nid={n.id} style={{ ...pos, width: n.w, height: n.h, background: STICKY[n.color] ?? STICKY.yellow }}>
        <TextField ctl={ctl} n={n} tag="div" />
      </div>
    );
    case 'shape': return <ShapeNode n={n} cls={cls} ctl={ctl} />;
    case 'card': return <CardNode n={n} cls={cls} ctl={ctl} />;
    case 'html': return <HtmlNode n={n} cls={cls} />;
    case 'todo': return <TodoNode n={n} cls={cls} ctl={ctl} />;
    default: return <RegionView n={n} cls={cls} ctl={ctl} />;
  }
}

/** Retain a small margin to avoid mounting and unmounting paths at the viewport edge. */
function InkView({ n, cls, ctl }: { n: NodeOf<'ink'>; cls: string; ctl: Controller }) {
  const s = ctl.store;
  const visible = useComputed(() => {
    const node = s.node(n.id)?.value;
    const v = s.viewport.value, camera = s.camera.value;
    const rect = viewRect(camera, v.w, v.h), pad = 96 / camera.z;
    return node?.k === 'ink' && isKnown(node) && intersects(inkBox(node), {
      x: rect.x - pad, y: rect.y - pad, w: rect.w + 2 * pad, h: rect.h + 2 * pad,
    });
  });
  if (!visible.value) return null;
  const b = inkBox(n), { d } = inkGeometry(n.points);
  return (
    <svg class={`cv-node ink-node${cls}`} data-nid={n.id} style={{ left: b.x, top: b.y }} width={b.w} height={b.h}>
      <g transform={`translate(${n.x - b.x} ${n.y - b.y})`} fill="none" stroke-linecap="round" stroke-linejoin="round">
        <path d={d} stroke={INKS[n.color][1]} stroke-width={n.width} opacity={n.opacity} />
        <path d={d} class="ink-hit" stroke="transparent" style={{ strokeWidth: `calc(${n.width}px + var(--ink-hit))` }} />
      </g>
    </svg>
  );
}

function TextField({ ctl, n, tag = 'span' }: { ctl: Controller; n: NodeOf<'idea'> | NodeOf<'text'> | NodeOf<'sticky'> | NodeOf<'shape'>; tag?: 'span' | 'div' }) {
  const s = ctl.store;
  const editing = useComputed(() => { const e = s.editing.value; return e && e.id === n.id && !e.topic && !e.field ? e : null; }).value;
  return (
    <Editable editing={!!editing} seed={editing?.seed} value={n.t} tag={tag} editKey={n.id} tabbable={n.k === 'shape'}
      onCommit={(v, via) => {
        s.editing.value = null;
        if (v !== n.t) ctl.patchNode(n.id, { t: v });
        if (via === 'tab' && n.k === 'shape') ctl.connectNew(n.id, 'r');
      }}
      onCancel={() => { s.editing.value = null; }} />
  );
}

function RichField({ ctl, n }: { ctl: Controller; n: NodeOf<'text'> }) {
  const s = ctl.store;
  const editing = useComputed(() => { const e = s.editing.value; return e && e.id === n.id && !e.topic && !e.field ? e : null; }).value;
  return (
    <RichText id={n.id} value={n.t} editing={!!editing} seed={editing?.seed} readOnly={s.readOnly.value}
      onCommit={(v) => { s.editing.value = null; if (v !== n.t) ctl.patchNode(n.id, { t: v }); }}
      onCancel={() => { s.editing.value = null; }}
      onToggleTodo={(t) => ctl.patchNode(n.id, { t })} />
  );
}

/** Outline path of a shape in a w×h box (stroke stays inside). */
function shapeOutline(k: ShapeKind, w: number, h: number) {
  const i = 1.25;
  switch (k) {
    case 'ellipse': return <ellipse cx={w / 2} cy={h / 2} rx={w / 2 - i} ry={h / 2 - i} />;
    case 'diamond': return <polygon points={`${w / 2},${i} ${w - i},${h / 2} ${w / 2},${h - i} ${i},${h / 2}`} />;
    default: return <rect x={i} y={i} width={w - 2 * i} height={h - 2 * i} rx={k === 'round' ? Math.min(22, h / 2) : 6} />;
  }
}

function ShapeNode({ n, cls, ctl }: { n: NodeOf<'shape'>; cls: string; ctl: Controller }) {
  const c = accentHex(n.color, 'blue');
  return (
    <div class={`cv-node shape s-${n.shape}${cls}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: n.w, height: n.h, '--c': c }}>
      <svg class="sh-bg" width={n.w} height={n.h}>{shapeOutline(n.shape, n.w, n.h)}</svg>
      <div class="sh-t" style={n.shape === 'diamond' ? { padding: `${n.h * 0.18}px ${n.w * 0.2}px` } : undefined}>
        <TextField ctl={ctl} n={n} tag="div" />
      </div>
    </div>
  );
}

function TitleField({ ctl, n }: { ctl: Controller; n: NodeOf<'frame'> | RegionNode }) {
  const s = ctl.store;
  const editing = useComputed(() => { const e = s.editing.value; return e && e.id === n.id && e.field === 'title' ? e : null; }).value;
  return (
    <Editable editing={!!editing} seed={editing?.seed} value={n.title} multiline={false} cls="ttl"
      onCommit={(v) => { s.editing.value = null; if (v && v !== n.title) ctl.patchNode(n.id, { title: v }); }}
      onCancel={() => { s.editing.value = null; }} />
  );
}

function FrameNode({ n, cls, ctl }: { n: NodeOf<'frame'>; cls: string; ctl: Controller }) {
  const count = useComputed(() => membersOf(ctl.store.all(), ctl.store.node(n.id)?.value ?? n).length);
  return (
    <div class={`cv-node frame${cls}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: n.w, height: n.h, '--c': accentHex(n.color) }}>
      <div class="fr-tab" data-nid={n.id} data-tab="1">
        <Icon n="frame" /><TitleField ctl={ctl} n={n} /><span class="cnt">{count.value}</span>
      </div>
    </div>
  );
}

function CardNode({ n, cls, ctl }: { n: NodeOf<'card'>; cls: string; ctl: Controller }) {
  const key = refKey(n.ref);
  const c = ctl.store.card(key).value;
  const proj = n.ref.scope === 'project';
  return (
    <div class={`cv-node k-card${cls}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: n.w ?? 220, height: n.h ?? 256 }}>
      {proj && <div class="ref-tag"><Icon n="box" />{tr('Project', '项目')} · {c?.projectName ?? (n.ref.scope === 'project' ? n.ref.project : '')}</div>}
      <Card c={c} fallback={{ ref: n.ref }} actions={{
        onRelocate: () => post({ v: 1, type: 'board.refAction', ref: n.ref, action: 'relocate' }),
        onRestore: () => post({ v: 1, type: 'board.refAction', ref: n.ref, action: 'restore' }),
        onRemove: () => ctl.store.remove([n.id]),
      }} />
    </div>
  );
}

const REGION_LABEL = { mind: tr('Mind Map', '思维导图'), flow: tr('Flowchart', '流程图'), seq: tr('Sequence', '时序图') } as const;
const DIR_LABEL = { right: tr('Expand Right', '向右展开'), down: tr('Expand Down', '向下展开'), outline: tr('Outline', '大纲') } as const;

function RegionView({ n, cls, ctl }: { n: RegionNode; cls: string; ctl: Controller }) {
  const f = regionFit(n);
  return (
    <div class={`cv-node region${cls}`} data-nid={n.id} style={{ left: n.x, top: n.y, width: f.w, height: f.h, '--c': accentHex(n.color) }}>
      <div class="fr-tab" data-nid={n.id} data-tab="1">
        <Icon n={n.k} /><span>{REGION_LABEL[n.k]}</span><span class="cnt">· <TitleField ctl={ctl} n={n} /></span>
        {n.k === 'mind' && (
          <button class="rg-mode" data-menu="1" onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => { e.stopPropagation(); ctl.menu.value = mindMenu(ctl, n.id, e.currentTarget as HTMLElement); }}>
            {DIR_LABEL[n.dir]}<Icon n="chevD" />
          </button>
        )}
      </div>
      <div class="rg-body" style={{ width: f.cw, height: f.ch, transform: f.s === 1 && !f.ox && !f.oy ? undefined : `translate(${f.ox}px,${f.oy}px) scale(${f.s})` }}>
        {n.k === 'mind' ? <MindView node={n} /> : n.k === 'flow' ? <FlowView node={n} /> : <SeqView node={n} />}
      </div>
    </div>
  );
}
