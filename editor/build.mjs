// Bundles the Markdown editor into ../Resources/Editor (committed, so Swift builds need no npm).
import { build } from 'esbuild';
import { mkdirSync, rmSync } from 'node:fs';

const out = new URL('../Resources/Editor/', import.meta.url).pathname;
rmSync(out + 'milkdown.html', { force: true });
mkdirSync(out, { recursive: true });
const common = { bundle: true, minify: true, legalComments: 'none', logLevel: 'info',
                 loader: { '.svg': 'dataurl', '.woff2': 'dataurl', '.woff': 'dataurl', '.ttf': 'dataurl' } };
await build({ ...common, entryPoints: ['src/main.js'], outfile: out + 'milkdown.js', format: 'iife', target: 'safari17' });
await build({ ...common, entryPoints: ['src/dark.css'], outfile: out + 'milkdown-dark.css' });
// The page itself is assembled by Swift (MarkdownEditorView) with the file's <base> and initial text.
