// Board edges: curve / elbow / straight (Settings › 画板) with auto side anchors, arrow, optional dash, label pill. Each edge subscribes
// only to its two endpoint nodes, so edges follow drags without re-rendering the rest.
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import type { BoardEdge } from '../../bridge/schema';
import { BoardContext, type Controller } from '../engine/controller';
import { boxOf, edgeGeom, type EdgeGeom } from '../engine/geometry';
import { Editable } from '../nodes/Editable';
import { boardPrefs } from '../engine/prefs';

function useGeom(ctl: Controller, e: BoardEdge) {
  return useComputed<EdgeGeom | null>(() => {
    const a = ctl.store.node(e.a)?.value, b = ctl.store.node(e.b)?.value;
    const ba = a && boxOf(a), bb = b && boxOf(b);
    return ba && bb ? edgeGeom(ba, bb, boardPrefs.value.edge) : null;
  });
}

function EdgePath({ e }: { e: BoardEdge }) {
  const ctl = useContext(BoardContext);
  const g = useGeom(ctl, e).value;
  const on = useComputed(() => ctl.store.selEdge.value === e.id).value;
  if (!g) return null;
  return <g data-eid={e.id}>
    <path class="hitp" d={g.d} />
    <path class={on ? 'on' : ''} d={g.d} fill="none" stroke="var(--text3)" stroke-width="1.7" stroke-dasharray={e.dash ? '6 5' : undefined} marker-end="url(#king-ea)" />
  </g>;
}

function EdgeLabel({ e }: { e: BoardEdge }) {
  const ctl = useContext(BoardContext);
  const s = ctl.store;
  const g = useGeom(ctl, e).value;
  const ed = useComputed(() => { const x = s.editing.value; return x && x.id === e.id && x.field === 'label' ? x : null; }).value;
  const on = useComputed(() => s.selEdge.value === e.id).value;
  if (!g || (!e.l && !ed)) return null;
  return (
    <div class={`elabel${ed ? ' edit' : ''}${on ? ' on' : ''}`} style={{ left: g.mx, top: g.my }} data-eid={e.id}>
      <Editable editing={!!ed} seed={ed?.seed} value={e.l ?? ''} multiline={false}
        onCommit={(v) => { s.editing.value = null; ctl.edgeLabel(e.id, v); }}
        onCancel={() => { s.editing.value = null; }} />
    </div>
  );
}

export function EdgePaths() {
  const ctl = useContext(BoardContext);
  const edges = ctl.store.edges.value;
  return (
    <svg class="cv-edges">
      <defs>
        <marker id="king-ea" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
          <path d="M0 0L10 5L0 10z" fill="var(--text3)" />
        </marker>
      </defs>
      {edges.map((e) => <EdgePath key={e.id} e={e} />)}
    </svg>
  );
}

export function EdgeLabels() {
  const ctl = useContext(BoardContext);
  return <>{ctl.store.edges.value.map((e) => <EdgeLabel key={e.id} e={e} />)}</>;
}
