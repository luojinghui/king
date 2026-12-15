import { useMemo } from 'preact/hooks';
import type { NodeOf } from '../model';
import { ACCENTS } from '../theme';
import { flowGeom } from './flow';

const FONT = '-apple-system,PingFang SC,sans-serif';

export function FlowView({ node }: { node: NodeOf<'flow'> }) {
  const g = useMemo(() => flowGeom(node.flow), [node.flow]);
  const mk = `fa-${node.id}`;
  return (
    <svg class="dg" width={g.w} height={g.h} font-family={FONT}>
      <defs>
        <marker id={mk} viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
          <path d="M0 0L10 5L0 10z" fill="var(--text3)" />
        </marker>
      </defs>
      {g.edges.map((e, i) => <g key={i}>
        <path d={e.d} fill="none" stroke="var(--text3)" stroke-width="1.5" marker-end={`url(#${mk})`} />
        {e.label && <text x={e.lx} y={e.ly} font-size="11.5" fill="var(--text3)">{e.label}</text>}
      </g>)}
      {node.flow.nodes.map((n) => {
        const x = n.x + g.ox, y = n.y + g.oy, cx = x + n.w / 2, cy = y + n.h / 2;
        const term = n.k === 'start' || n.k === 'end';
        return <g key={n.id} data-fid={n.id}>
          {n.k === 'dec'
            ? <path d={`M${cx} ${y}L${x + n.w} ${cy}L${cx} ${y + n.h}L${x} ${cy}Z`} fill="var(--card)" stroke={ACCENTS.rose} stroke-width="1.8" />
            : term
              ? <rect x={x} y={y} width={n.w} height={n.h} rx={n.h / 2} fill="var(--text)" />
              : <rect x={x} y={y} width={n.w} height={n.h} rx="9" fill={`color-mix(in srgb,${ACCENTS.blue} 9%,var(--card))`} stroke={ACCENTS.blue} stroke-opacity=".55" stroke-width="1.4" />}
          <text x={cx} y={cy + 4.5} font-size="13" font-weight="600" text-anchor="middle" fill={term ? 'var(--win)' : 'var(--text)'}>{n.t}</text>
        </g>;
      })}
    </svg>
  );
}
