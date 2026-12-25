# King web surfaces

TypeScript bundles that run inside King's WKWebViews. Built with esbuild into `../Resources/Web` (committed, so Swift builds need no npm).

| Path | Content |
| --- | --- |
| `src/bridge/` | Protocol types (`schema.ts`, `ext.ts`), runtime (`bridge.ts`), in-memory mock (`mock.ts`), [`PROTOCOL.md`](src/bridge/PROTOCOL.md) |
| `src/tokens/` | `tokens.json` (shared with Swift, read-only), `applyTheme(theme, dark)` → CSS variables, `base.css` (fonts, find highlights) |
| `src/md-editor/` | Markdown reader/editor (Milkdown Crepe) → `md-editor.js` + `.css`; also speaks the v6 `__fo*` / `fileone` protocol |
| `src/code-editor/` | CodeMirror 6 viewer/editor, JSON format & error location, HTML split preview → `code-editor.js` + `.css` |
| `src/diff-view/` | Read-only whole-file Git diff (two line-number columns, word highlights, 仅看变更 folding, change navigation, overview strip) → `diff-view.js` + `.css`; pure model in `model.ts` |
| `src/shared/` | Find (Custom Highlight API), debounce, JSON formatter, HTML preview helpers, page boot |
| `src/board/` | Board surface (board track) |
| `dev/` | Browser dev pages using the mock bridge |
| `test/` | vitest (node): bridge, tokens, JSON, preview debounce, helpers, diff model |

## Commands

```bash
npm run build       # bundles into ../Resources/Web
npm run dev         # rebuild on change (inline sourcemaps)
npm test            # vitest
npm run typecheck   # tsc --noEmit
```

## Dev page

After `npm run build`, open `web/dev/editor.html` directly in a browser (file:// works; script tags point at `../../Resources/Web/*.js`):

```bash
open "dev/editor.html?surface=md"          # md | code | json | json-bad | html | css | yaml | txt
```

Query options: `theme=paper|mist|moss|dusk|terra|sakura|ocean|graphite|noir|parchment`, `dark=1`, `edit=0`, `find=<text>`, `quiet=1` (no console logging), `assets=<url>`.
The toolbar switches surface / theme / dark / edit mode / zoom, runs find (↩ / ⇧↩), formats JSON and toggles soft wrap. Messages the page posts appear in the console (`[king mock]`) and in `window.kingMock.log`.

Alternatively serve over HTTP from the repo root: `npx esbuild --servedir=.. --serve=8000` (run inside `web/`), then open `http://localhost:8000/web/dev/editor.html`.

Headless check (Chrome): use `--run-all-compositor-stages-before-draw`, otherwise the preview iframe may be captured blank:

```bash
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --window-size=1280,800 \
  --virtual-time-budget=5000 --run-all-compositor-stages-before-draw --enable-logging=stderr --v=0 \
  --screenshot=/tmp/editor.png "file://$PWD/dev/editor.html?surface=html" 2>&1 | grep CONSOLE
```
