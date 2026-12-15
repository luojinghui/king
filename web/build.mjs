// Bundles King's web surfaces into ../Resources/Web (committed, so Swift builds need no npm).
// Each entry is optional so tracks can land independently. `--watch` rebuilds on change.
import { build, context } from 'esbuild';
import { existsSync, mkdirSync, copyFileSync } from 'node:fs';

const out = new URL('../Resources/Web/', import.meta.url).pathname;
mkdirSync(out, { recursive: true });
const watch = process.argv.includes('--watch');
const common = {
  bundle: true, minify: !watch, sourcemap: watch ? 'inline' : false, legalComments: 'none', logLevel: 'info',
  target: 'safari17', format: 'iife', jsx: 'automatic', jsxImportSource: 'preact',
  loader: { '.svg': 'dataurl', '.woff2': 'dataurl', '.woff': 'dataurl', '.ttf': 'dataurl' },
};
// entry (relative to src/) -> output basename. Owners: md-editor & code-editor (editor track), board (board track).
const entries = [
  ['md-editor/main.ts', 'md-editor'],
  ['code-editor/main.ts', 'code-editor'],
  ['diff-view/main.ts', 'diff-view'],
  ['board/main.tsx', 'board'],
];
const jobs = entries
  .filter(([src]) => existsSync(new URL(`src/${src}`, import.meta.url)))
  .map(([src, name]) => ({ ...common, entryPoints: [`src/${src}`], outfile: `${out}${name}.js` }));
copyFileSync(new URL('src/tokens/tokens.json', import.meta.url), `${out}tokens.json`);
if (watch) { for (const j of jobs) await (await context(j)).watch(); console.log('watching…'); }
else await Promise.all(jobs.map((j) => build(j)));
