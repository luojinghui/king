// Mind map region. Topic interactions (XMind-like): click selects, typing / double click / ↩ edits,
// ⇥ adds a child (also while editing), ↩ adds a sibling, ⌫ deletes, the ＋ beside the selected topic adds a child,
// the round toggle folds a branch, dragging a topic onto another re-parents it (engine/interaction.ts).
import { useContext, useMemo } from 'preact/hooks';
import type { NodeOf } from '../model';
import { BoardContext } from '../engine/controller';
import { Editable } from '../nodes/Editable';
import { Icon } from '../chrome/Icon';
import { countTopics, layoutMind, mindEdgePath, outlineRows, REGION_PAD as P } from './mind';
import { regionSize } from '../engine/geometry';
import { tr } from '../../shared/i18n';

export function MindView({ node }: { node: NodeOf<'mind'> }) {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const ms = s.mindSel.value;
  const sel = ms && ms.region === node.id ? ms.topic : null;
  const hits = s.find.value.topics;
  const ed = s.editing.value;
  const editing = ed && ed.id === node.id ? ed.topic : null;
  const seed = ed && ed.id === node.id ? ed.seed : undefined;
  const drag = s.topicDrag.value;
  const dragged = drag && drag.region === node.id ? drag.topic : null;
  const target = drag && drag.region === node.id ? drag.target : null;
  const ro = s.readOnly.value;
  const commit = (tid: string) => (v: string, via: 'enter' | 'blur' | 'tab') => {
    ctl.mindRename(node.id, tid, v);
    s.editing.value = null;
    if (via === 'tab') { ctl.mindSelect(node.id, tid); ctl.mindAdd('child', true); }
  };
  const cancel = () => { s.editing.value = null; };
  const cls = (id: string) => `${sel === id ? ' msel' : ''}${hits.has(id) ? ' hit' : ''}${dragged === id ? ' dragging' : ''}${target === id ? ' drop' : ''}`;
  const stop = (e: Event) => e.stopPropagation();

  const rows = useMemo(() => (node.dir === 'outline' ? outlineRows(node.tree) : null), [node.tree, node.dir]);
  const L = useMemo(() => (node.dir === 'outline' ? null : layoutMind(node.tree, node.dir)), [node.tree, node.dir]);
  if (rows) {
    return (
      <div class="mind-outline" style={{ padding: `${P}px` }}>
        {rows.map((r) => (
          <div key={r.topic.id} class={`mo d${Math.min(r.d, 2)}${cls(r.topic.id)}`}
            style={{ paddingLeft: `${r.d * 20}px`, '--bc': r.color }} data-mid={r.topic.id} data-region={node.id}>
            {r.d ? <i /> : null}
            <Editable editing={editing === r.topic.id} seed={editing === r.topic.id ? seed : undefined} tabbable value={r.topic.t}
              multiline={false} onCommit={commit(r.topic.id)} onCancel={cancel} />
          </div>
        ))}
      </div>
    );
  }
  if (!L) return null;
  const { w, h } = regionSize(node);
  const down = node.dir === 'down';
  return <>
    <svg class="dg" width={w} height={h}>
      {L.edges.map(([p, c]) => (
        <path key={c.topic.id} d={mindEdgePath(p, c, node.dir)} fill="none" stroke={c.color} stroke-width={c.d === 1 ? 2.2 : 1.6} stroke-opacity=".8" />
      ))}
    </svg>
    {L.items.map((i) => {
      const kids = i.topic.c?.length ?? 0;
      const folded = !!i.topic.collapsed && kids > 0;
      const isSel = sel === i.topic.id && !editing && !ro;
      // Toggle sits on the edge facing the children; ＋ just beyond it.
      const tx = down ? i.x + P + i.w / 2 : i.x + P + i.w + 4, ty = down ? i.y + P + i.h + 4 : i.y + P + i.h / 2;
      const px = down ? tx : tx + (kids ? 22 : 8), py = down ? ty + (kids ? 22 : 8) : ty;
      return [
        <div key={i.topic.id} class={`mnode d${Math.min(i.d, 2)}${cls(i.topic.id)}`}
          data-mid={i.topic.id} data-region={node.id}
          style={{ left: i.x + P, top: i.y + P, width: i.w, height: i.h, '--bc': i.color }}>
          <Editable editing={editing === i.topic.id} seed={editing === i.topic.id ? seed : undefined} tabbable value={i.topic.t}
            multiline={false} onCommit={commit(i.topic.id)} onCancel={cancel} />
        </div>,
        kids > 0 && i.d > 0 && (folded || isSel) && (
          <button key={`f${i.topic.id}`} class={`m-fold${folded ? ' folded' : ''}`} style={{ left: tx, top: ty, '--bc': i.color }}
            title={folded ? tr('Expand branch', '展开分支') : tr('Collapse branch', '折叠分支')} onPointerDown={stop} onClick={(e) => { stop(e); ctl.mindToggle(node.id, i.topic.id); }}>
            {folded ? countTopics(i.topic) - 1 : <Icon n={down ? 'chevU' : 'chevL'} />}
          </button>
        ),
        isSel && !folded && (
          <button key={`a${i.topic.id}`} class="m-add" style={{ left: px, top: py }} title={tr('Add child ⇥', "添加子主题 ⇥")}
            onPointerDown={stop} onClick={(e) => { stop(e); ctl.mindSelect(node.id, i.topic.id); ctl.mindAdd('child', true); }}>
            <Icon n="plus" />
          </button>
        ),
      ];
    })}
  </>;
}
