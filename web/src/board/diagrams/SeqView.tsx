// Sequence diagram. Drawing: drag from one lifeline to another to add a message at that height (release on the
// same lifeline = self call); the dashed ＋ box after the last participant adds a participant. Labels are HTML:
// click selects, typing / double click / ↩ edits. Actions for the selection live in the floating SelectionBar.
import { useComputed } from '@preact/signals';
import { useContext, useMemo } from 'preact/hooks';
import type { NodeOf } from '../model';
import { BoardContext } from '../engine/controller';
import { Editable } from '../nodes/Editable';
import { Icon } from '../chrome/Icon';
import { ACCENTS } from '../theme';
import { REGION_PAD as P } from './mind';
import { partTint, partX, SEQ, seqGeom } from './seq';
import { tr } from '../../shared/i18n';

const FONT = '-apple-system,PingFang SC,sans-serif';

export function SeqView({ node }: { node: NodeOf<'seq'> }) {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const g = useMemo(() => seqGeom(node.seq), [node.seq]);
  const sel = useComputed(() => { const q = s.seqSel.value; return q && q.region === node.id ? q : null; }).value;
  const active = useComputed(() => s.selection.value.length === 1 && s.selection.value[0] === node.id && !s.readOnly.value).value;
  const draft = useComputed(() => { const d = s.seqDraft.value; return d && d.region === node.id ? d : null; }).value;
  const ed = s.editing.value;
  const editing = ed && ed.id === node.id ? ed.topic : null;
  const seed = ed && ed.id === node.id ? ed.seed : undefined;
  const mk = `sa-${node.id}`;
  const tint = (i: number) => ACCENTS[partTint(node.seq, i, node.id)];
  const cx = (i: number) => partX(i);
  const commit = (key: string) => (t: string) => { s.editing.value = null; ctl.seqRename(node.id, key, t); };
  const cancel = () => { s.editing.value = null; };
  const isSel = (kind: 'p' | 'm', i: number) => !!sel && sel.kind === kind && sel.i === i;
  const stop = (e: Event) => e.stopPropagation();

  const msgGeom = (i: number) => {
    const r = g.rows[i];
    const [a, b] = r.m;
    if (a === b) return { self: true, x1: cx(a) + 5, x2: cx(a) + 39, y: r.y, n: r.n };
    const dir = b > a ? 1 : -1;
    return { self: false, x1: cx(a) + 5 * dir, x2: cx(b) - 5 * dir, y: r.y, n: r.n };
  };
  const draftPath = draft && (() => {
    const x1 = cx(draft.from);
    if (draft.to === draft.from) return `M${x1 + 5} ${draft.y} h34 v16 h-34`;
    const x2 = draft.to !== null ? cx(draft.to) : draft.x;
    return `M${x1} ${draft.y} H${x2}`;
  })();

  return <>
    <svg class="dg" width={g.w} height={g.h} font-family={FONT}>
      <defs>
        <marker id={mk} viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">
          <path d="M0 0L10 5L0 10z" fill="var(--text2)" />
        </marker>
        <marker id={`${mk}-on`} viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">
          <path d="M0 0L10 5L0 10z" fill="var(--accent)" />
        </marker>
      </defs>
      {node.seq.parts.map((_, i) => {
        const hot = !!draft && draft.to === i;
        return <g key={`l${i}`}>
          <path d={`M${cx(i)} ${P + SEQ.bh} V${g.lifelineEnd}`} stroke={hot ? 'var(--accent)' : 'var(--line2)'} stroke-dasharray="4 4" stroke-width={hot ? 2 : 1} />
          <rect class="sq-life" x={cx(i) - 12} y={P + SEQ.bh} width="24" height={Math.max(0, g.lifelineEnd - P - SEQ.bh)} data-life={i} data-region={node.id} />
        </g>;
      })}
      {g.acts.map((a, i) => { const v = tint(a.part); return <rect key={`a${i}`} x={cx(a.part) - 5} y={a.y} width="10" height={a.h} rx="2" fill={`color-mix(in srgb,${v} 22%,var(--card))`} stroke={v} stroke-opacity=".5" pointer-events="none" />; })}
      {node.seq.parts.map((_, i) => {
        const v = tint(i);
        return <rect key={`p${i}`} x={cx(i) - SEQ.bw / 2} y={P} width={SEQ.bw} height={SEQ.bh} rx="8"
          fill={`color-mix(in srgb,${v} 18%,var(--card))`} stroke={isSel('p', i) ? 'var(--accent)' : v}
          stroke-opacity={isSel('p', i) ? 1 : 0.5} stroke-width={isSel('p', i) ? 2 : 1} />;
      })}
      {g.rows.map(({ m }, i) => {
        const e = msgGeom(i), on = isSel('m', i);
        const d = e.self ? `M${e.x1} ${e.y} h34 v16 h-34` : `M${e.x1} ${e.y}H${e.x2}`;
        return <g key={`m${i}`}>
          <path d={d} fill="none" stroke={on ? 'var(--accent)' : 'var(--text2)'} stroke-width={on ? 2 : 1.3} stroke-dasharray={m[3] ? '5 4' : undefined} marker-end={`url(#${on ? `${mk}-on` : mk})`} />
          <path d={d} class="sq-hit" data-sid={`m${i}`} data-region={node.id} />
        </g>;
      })}
      {draftPath && <path d={draftPath} fill="none" stroke="var(--accent)" stroke-width="2" stroke-dasharray="6 4" marker-end={`url(#${mk}-on)`} />}
    </svg>
    {node.seq.parts.map((p, i) => (
      <div key={`pl${i}`} class={`sq-p${isSel('p', i) ? ' on' : ''}`} data-sid={`p${i}`} data-region={node.id}
        style={{ left: cx(i) - SEQ.bw / 2, top: P, width: SEQ.bw, height: SEQ.bh }}>
        <Editable editing={editing === `p${i}`} seed={editing === `p${i}` ? seed : undefined} value={p} multiline={false} onCommit={commit(`p${i}`)} onCancel={cancel} />
      </div>
    ))}
    {g.rows.map(({ m }, i) => {
      const e = msgGeom(i);
      const style = e.self ? { left: e.x1 + 40, top: e.y + 2 } : { left: (e.x1 + e.x2) / 2, top: e.y - 21, transform: 'translateX(-50%)' };
      return (
        <div key={`ml${i}`} class={`sq-m${isSel('m', i) ? ' on' : ''}`} data-sid={`m${i}`} data-region={node.id} style={style}>
          <span class="sq-n">{e.n}.</span>
          <Editable editing={editing === `m${i}`} seed={editing === `m${i}` ? seed : undefined} value={m[2]} multiline={false} onCommit={commit(`m${i}`)} onCancel={cancel} />
        </div>
      );
    })}
    {(active || sel) && !s.readOnly.value && <>
      <button class="sq-addp" style={{ left: cx(node.seq.parts.length) - SEQ.bw / 2, top: P, width: SEQ.bw, height: SEQ.bh }}
        title={tr('Add participant', "添加参与者")} onPointerDown={stop} onClick={(e) => { stop(e); ctl.seqAddPart(node.id); }}><Icon n="plus" />{tr('Participant', '参与者')}</button>
      <div class="sq-tip" style={{ left: P, top: g.h - 22 }}>{tr('Drag from one lifeline to another to add a message', '从一条生命线拖到另一条即可添加消息')}</div>
    </>}
  </>;
}
