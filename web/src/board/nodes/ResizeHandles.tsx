// Corner handles for the single selected frame / embed / sticky / card (spec/v7/06-canvas.md §1.4).
// Rendered in world space; sized by 1/zoom so they stay 9pt on screen. Dragging is handled in
// engine/interaction.ts (`data-rh`).
import { useComputed } from '@preact/signals';
import { useContext } from 'preact/hooks';
import { BoardContext } from '../engine/controller';
import { boxOf, isResizable, RESIZE, type Corner } from '../engine/geometry';

const CORNERS: Corner[] = ['nw', 'ne', 'sw', 'se'];

export function ResizeHandles() {
  const s = useContext(BoardContext).store;
  const target = useComputed(() => {
    const sel = s.selection.value;
    if (sel.length !== 1 || s.readOnly.value || s.editing.value) return null;
    const n = s.node(sel[0])?.value;
    return isResizable(n) ? n : null;
  });
  const z = useComputed(() => s.camera.value.z);
  const n = target.value;
  const b = n && boxOf(n);
  if (!n || !b) return null;
  const size = 9 / z.value, off = size / 2;
  const widthOnly = RESIZE[n.k].widthOnly;
  return (
    <div class="cv-resize">
      {CORNERS.map((c) => (
        <div key={c} class={`rh rh-${c}${widthOnly ? ' wo' : ''}`} data-rh={c} data-rid={n.id}
          style={{
            left: (c[1] === 'w' ? b.x : b.x + b.w) - off, top: (c[0] === 'n' ? b.y : b.y + b.h) - off,
            width: size, height: size, borderWidth: 1.5 / z.value, borderRadius: 2.5 / z.value,
          }} />
      ))}
    </div>
  );
}
