// Placeholder board thumbnails (prototype canvasThumbSVG / flowThumbSVG) used until native provides thumbURL.
import { ACCENTS as c } from '../theme';

export function boardThumbSVG(type: 'canvas' | 'flow'): string {
  if (type === 'canvas') return `<svg viewBox="0 0 300 200" preserveAspectRatio="xMidYMid slice" xmlns="http://www.w3.org/2000/svg">
<defs><pattern id="kdots" width="12" height="12" patternUnits="userSpaceOnUse"><circle cx="1" cy="1" r="1" fill="var(--line2)"/></pattern>
<linearGradient id="kg1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3b4677"/><stop offset="1" stop-color="#e9a18a"/></linearGradient></defs>
<rect width="300" height="200" fill="url(#kdots)"/>
<rect x="96" y="16" width="190" height="78" rx="9" fill="${c.blue}" fill-opacity=".08" stroke="${c.blue}" stroke-opacity=".4"/>
<rect x="96" y="108" width="190" height="80" rx="9" fill="${c.violet}" fill-opacity=".08" stroke="${c.violet}" stroke-opacity=".4"/>
<rect x="10" y="84" width="66" height="30" rx="15" fill="var(--text)"/>
<path d="M76 95 C 86 70, 86 55, 96 55 M76 103 C 86 130, 86 148, 96 148" fill="none" stroke="var(--text3)" stroke-width="1.4"/>
<rect x="106" y="26" width="46" height="58" rx="5" fill="var(--card)" stroke="var(--line2)"/><rect x="112" y="33" width="28" height="4" rx="2" fill="${c.blue}"/>
<rect x="160" y="26" width="56" height="58" rx="5" fill="url(#kg1)"/><rect x="224" y="30" width="50" height="40" rx="2" fill="#ffe9a8"/>
<rect x="106" y="118" width="80" height="60" rx="5" fill="var(--card)" stroke="var(--line2)"/><rect x="194" y="118" width="38" height="60" rx="5" fill="var(--codebg)" stroke="var(--line2)"/>
<rect x="240" y="118" width="38" height="60" rx="3" fill="#fff" stroke="var(--line2)"/><rect x="262" y="166" width="14" height="8" rx="2" fill="#e5484d"/></svg>`;
  const rows = [[c.blue, 40], [c.amber, 80], [c.green, 120], [c.rose, 160]] as const;
  return `<svg viewBox="0 0 300 200" preserveAspectRatio="xMidYMid slice" xmlns="http://www.w3.org/2000/svg">
<defs><pattern id="kdots2" width="12" height="12" patternUnits="userSpaceOnUse"><circle cx="1" cy="1" r="1" fill="var(--line2)"/></pattern></defs>
<rect width="300" height="200" fill="url(#kdots2)"/><rect x="8" y="14" width="128" height="172" rx="9" fill="var(--card)" stroke="var(--line2)"/>
<rect x="16" y="92" width="34" height="16" rx="5" fill="var(--text)"/>
${rows.map(([col, y]) => `<path d="M50 100 C 60 100, 60 ${y}, 72 ${y}" fill="none" stroke="${col}" stroke-width="1.6"/><rect x="72" y="${y - 6}" width="26" height="12" rx="4" fill="${col}"/><rect x="104" y="${y - 10}" width="24" height="7" rx="3" fill="${col}" fill-opacity=".22"/>`).join('')}
<rect x="148" y="14" width="144" height="70" rx="9" fill="var(--card)" stroke="var(--line2)"/>
<rect x="156" y="42" width="24" height="12" rx="6" fill="var(--text)"/><path d="M200 38l10 10-10 10-10-10z" fill="none" stroke="${c.rose}" stroke-width="1.4"/><rect x="220" y="40" width="30" height="16" rx="4" fill="none" stroke="${c.blue}" stroke-width="1.4"/><rect x="260" y="42" width="24" height="12" rx="6" fill="var(--text)"/>
<rect x="148" y="94" width="144" height="92" rx="9" fill="var(--card)" stroke="var(--line2)"/>
${[166, 206, 246].map((x) => `<rect x="${x - 14}" y="102" width="28" height="10" rx="3" fill="${c.violet}" fill-opacity=".25"/><path d="M${x} 112v66" stroke="var(--line2)" stroke-dasharray="3 3"/>`).join('')}
<path d="M166 126h38M206 142h38M244 158h-76" stroke="var(--text3)" stroke-width="1.3"/></svg>`;
}
