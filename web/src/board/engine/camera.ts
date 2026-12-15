// Camera math (pure). Screen = world * z + (x, y). spec/v7/06-canvas.md §1.1.
import type { Camera } from '../../bridge/schema';
import type { Box, Pt } from '../model';

export const Z_MIN = 0.25, Z_MAX = 2;
/** Space reserved for the dock at the bottom when fitting (prototype). */
const DOCK_RESERVE = 70;

export const clampZ = (z: number) => Math.max(Z_MIN, Math.min(Z_MAX, z));
export const screenToWorld = (c: Camera, sx: number, sy: number): Pt => ({ x: (sx - c.x) / c.z, y: (sy - c.y) / c.z });
export const worldToScreen = (c: Camera, wx: number, wy: number): Pt => ({ x: wx * c.z + c.x, y: wy * c.z + c.y });

/** Zoom to `z` keeping screen point (px, py) fixed. */
export function zoomAt(c: Camera, z: number, px: number, py: number): Camera {
  const nz = clampZ(z);
  return { x: px - (px - c.x) * nz / c.z, y: py - (py - c.y) * nz / c.z, z: nz };
}

/** Fit a world box into a viewport (prototype `fitBox`). */
export function fitBox(box: Box, vw: number, vh: number, pad = 70, maxZ = 1.1): Camera {
  const h = Math.max(1, vh - DOCK_RESERVE);
  const z = Math.min(maxZ, clampZ(Math.min(vw / (box.w + pad * 2), h / (box.h + pad * 2))));
  return { z, x: vw / 2 - (box.x + box.w / 2) * z, y: (h + 10) / 2 - (box.y + box.h / 2) * z };
}

/** Keep zoom, center box in viewport. */
export function centerOn(c: Camera, box: Box, vw: number, vh: number): Camera {
  return { z: c.z, x: vw / 2 - (box.x + box.w / 2) * c.z, y: vh / 2 - (box.y + box.h / 2) * c.z };
}

/** World-space viewport rect. */
export const viewRect = (c: Camera, vw: number, vh: number): Box => ({ x: -c.x / c.z, y: -c.y / c.z, w: vw / c.z, h: vh / c.z });
