// Quick-connect handles (spec/v7/06-canvas.md §1.5): four dots on the sides of the hovered or selected
// node. Drag a dot onto another node to link them, or onto empty canvas to create a linked shape there;
// click a dot to add a linked shape on that side. Dragging is handled in engine/interaction.ts (`data-ch`).
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { BoardContext } from '../engine/controller';
import { boxOf, edgeGeom } from '../engine/geometry';
import { boardPrefs } from '../engine/prefs';
import { tr } from '../../shared/i18n';

const SIDES = ['t', 'r', 'b', 'l'] as const;

export function ConnectHandles() {
  const s = useContext(BoardContext).store;
  const target = useComputed(() => {
    if (s.readOnly.value || s.editing.value || s.dragging.value || s.tool.value !== 'select') return null;
    // A topic / participant / message inside a diagram is selected: its own affordances take over.
    if (s.mindSel.value || s.seqSel.value || s.topicDrag.value || s.seqDraft.value || s.selection.value.length > 1) return null;
    const c = s.connecting.value;
    const sel = s.selection.value;
    const id = c?.from ?? s.hover.value ?? (sel.length === 1 ? sel[0] : null);
    const n = id ? s.node(id)?.value : undefined;
    return n && n.k !== 'ink' && n.k !== 'frame' ? n : null;
  });
  const z = useComputed(() => s.camera.value.z);
  const n = target.value;
  const b = n && boxOf(n);
  if (!n || !b) return null;
  const size = 18 / z.value, off = 20 / z.value;
  const pos = {
    t: [b.x + b.w / 2, b.y - off], r: [b.x + b.w + off, b.y + b.h / 2],
    b: [b.x + b.w / 2, b.y + b.h + off], l: [b.x - off, b.y + b.h / 2],
  } as const;
  return (
    <div class="cv-connect">
      {SIDES.map((side) => (
        <div key={side} class="ch" data-ch={side} data-cid={n.id} title={tr('Click to add and connect · Drag to a node to connect · Drag to empty space to create', "单击：在这一侧新建并连线 · 拖到其他节点：连线 · 拖到空白处：新建")}
          style={{ left: pos[side][0] - size / 2, top: pos[side][1] - size / 2, width: size, height: size }}>
          <svg viewBox="0 0 18 18" width={size} height={size}><path d="M9 5v8M5 9h8" /></svg>
        </div>
      ))}
    </div>
  );
}

/** Rubber-band edge while dragging from a handle; snaps to the node under the pointer. */
export function ConnectPreview() {
  const s = useContext(BoardContext).store;
  const c = s.connecting.value;
  if (!c) return null;
  const a = s.node(c.from)?.value, ab = a && boxOf(a);
  const t = c.target ? s.node(c.target)?.value : undefined, tb = t && boxOf(t);
  if (!ab) return null;
  const g = edgeGeom(ab, tb ?? { x: c.x, y: c.y, w: 0, h: 0 }, boardPrefs.value.edge);
  return (
    <svg class="cv-edges cv-connect-line">
      <path d={g.d} fill="none" stroke="var(--accent)" stroke-width="1.8" stroke-dasharray={tb ? undefined : '6 5'} marker-end="url(#king-ea)" />
    </svg>
  );
}
