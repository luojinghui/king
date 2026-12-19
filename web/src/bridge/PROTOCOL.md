# King bridge protocol v1

Contract between the native app (Swift, WKWebView) and the web surfaces in `Resources/Web`.
Types: [`schema.ts`](schema.ts) (shared contract) and [`ext.ts`](ext.ts) (editor additions). Runtime: [`bridge.ts`](bridge.ts).
Spec: `spec/v7/10-architecture.md` §4, §6.

## Transport

| Direction | Mechanism | Replies |
| --- | --- | --- |
| web → native | `webkit.messageHandlers.king.postMessage(msg)` — register with `WKScriptMessageHandlerWithReply` | The handler's reply is the resolved value of `postMessage`. Reply with `nil` for fire-and-forget messages. |
| native → web | `callAsyncJavaScript("return await window.king.receive(msg)", arguments: ["msg": msg])` | The returned value (JSON) is the reply for request-style messages (`find.run`, `doc.requestText`); `true` for handled commands; `undefined`/`null` when the surface does not handle the message. |

- Every message carries `v: 1`.
- Requests sent by `request()` also carry a numeric `reqId`. Native may ignore it (WithReply), or — when using a plain `WKScriptMessageHandler` — answer later with `window.king.receive({ v:1, type:'reply', reqId, ok, result?, error? })`. Unanswered requests reject after 30 s.
- Messages that arrive before the surface registers its handler are queued, and their replies are delivered once handled. Still, send `doc.load` only after `ready`.
- Pages: each surface is one JS file + one CSS file. The host HTML needs `<meta charset="utf-8">`, `<link rel="stylesheet" href="<surface>.css">` and `<script src="<surface>.js">` at the end of `<body>`. The scripts create their own root elements (`#editor` / `#app`) if missing.
- `window.king = { version: 1, surface, receive }` is installed synchronously when the script runs; `ready` is posted right after.

## Surfaces

| Surface | Files | `ready.surface` |
| --- | --- | --- |
| Markdown reader/editor (Milkdown Crepe) | `md-editor.js` + `md-editor.css` | `md-editor` |
| Code viewer/editor (CodeMirror 6, HTML split) | `code-editor.js` + `code-editor.css` | `code-editor` |
| Board (board track, `board.js`) | see board docs | `board` |

## native → web

| Message | md-editor | code-editor | Reply |
| --- | --- | --- | --- |
| `doc.load {id, kind, text, readOnly, language?, fileName, theme, dark, zoom, rev, …optional}` | `kind:'markdown'` | `kind:'code'` | `true` once rendered (md: after Crepe is created) |
| `theme.set {theme, dark}` | ✓ | ✓ | `true` |
| `zoom.set {zoom}` | ✓ scales type & column (keeps the top block) | ✓ scales font | `true` |
| `mode.set {editing}` | ✓ read ⇄ WYSIWYG edit | ✓ readOnly ⇄ edit (HTML: split preview on while editing) | `true` |
| `find.run {query, index}` | ✓ | ✓ | `FindResult {count, index}` — `index` wrapped into `[0,count)` |
| `find.clear` | ✓ | ✓ | `true` |
| `outline.goto {index}` | ✓ smooth-scrolls to `outline[index]` | — | `true` |
| `editor.reveal {line, column, length, text, occurrence, query, caseSensitive, wholeWord, regex}` | — (native sends `find.run {text, occurrence}`) | ✓ project search: selects the match (UTF-16 line/column; falls back to the `occurrence`-th `text` when they disagree, e.g. formatted JSON), centers it, flashes the line, highlights all matches of `query` with the options | `FindResult` |
| `doc.requestText` | ✓ | ✓ | `{ text }` (flushes the pending `doc.changed`) |
| `editor.options {softWrap?, readingWidth?, centered?, formatOnView?, bottomInset?}` *(ext)* | `readingWidth`, `centered`, `bottomInset` | `softWrap`, `formatOnView` | `true` |
| `editor.command {command}` *(ext)* — `format · undo · redo · find · replace · selectAll · save · focus` | undo/redo/selectAll/save/focus | all (`format`: JSON only, editing only; replies `true` or the `JsonError`) | see left |

Optional `doc.load` fields (additive, all surfaces ignore unknown ones):

| Field | Used by | Meaning |
| --- | --- | --- |
| `editing` | both | Initial mode; default `!readOnly`. `readOnly: true` forces viewing (no edit even after `mode.set`). |
| `anchor` | md | Scroll anchor string previously reported in `scroll.anchor`; restores the reading position. |
| `readingWidth` | md | Column width in px (default 700, spec 08 settings). |
| `bottomInset` | md | Extra scroll room in px below the text for native UI floating over the page (AI input). |
| `header {meta, cover?, editingLabel?}` | md | Meta line (`编辑于 25 分钟前 · 产品设计 / 2026`), cover (URL or CSS color/gradient, 200 px, radius 14); `editingLabel` defaults to `编辑中 · 自动保存草稿` and shows while editing. |
| `softWrap` | code | Default: on for md/txt, off for code. |
| `formatOnView` | code (json) | Pretty-print valid JSON while viewing (display only; `doc.requestText` still returns the original). |
| `baseURL` | code (html) | Injected as `<base href>` into the split preview so relative assets resolve (e.g. `king-asset://file/<id>/`). |
| `language` | code | `md · html · css · js · jsx · ts · tsx · json · yaml · txt` (or a file extension); falls back to `fileName`'s extension. |

## web → native

| Message | md-editor | code-editor | Native reply |
| --- | --- | --- | --- |
| `ready {surface}` | ✓ | ✓ | — |
| `doc.changed {id, text, dirty}` | debounced 300 ms | debounced 300 ms | — (write the draft) |
| `doc.save {id, text, rev}` | ⌘S while editing | ⌘S while editing | `SaveResult {ok, rev?, error?}`. On `ok` the surface adopts `text` as the new baseline and `rev`. The surface shows nothing; native toasts success/failure. |
| `ui.state {canUndo, canRedo, selection:[], outline?, cursor?, dirty?, jsonError?}` | `outline` (H1–H3, `index` = position for `outline.goto`), `dirty` | `cursor {line, col, selections}`, `dirty`, `jsonError {message,line,col} \| null` | — |
| `scroll {anchor, y}` | throttled 250 ms; `anchor` is an opaque JSON string for `doc.load.anchor` | — | — |
| `link.open {href}` | Reading: click; editing: ⌘-click. `href` is the raw attribute (resolve against the document). | Clicks in the HTML split preview (`href` already absolute against `baseURL`/`about:srcdoc`). | — native routes local vs external |
| `log {level, message}` | errors | save failures | — |

## Board (`board.js`, `ready.surface = 'board'`)

The page needs only `<div id="board"></div>` and `<script src="board.js">` (styles are injected). Theme tokens come from `doc.load`/`theme.set`.

| Direction | Message | Notes / reply |
| --- | --- | --- |
| native → web | `doc.load {kind:'board', text, fileName, readOnly, cards}` | `text` = BoardDocument JSON; legacy `.kflow` file names parse as `kind:'flow'` (opened like any board; no longer created). `cards` keyed by `refKey(ref)`. Node kinds include `ink {brush, color, width, opacity, points: [number, number][]}` with samples relative to the node origin, and `todo {title, items:[{id, t, done?}], w?, color?}`; flowcharts are created as a `frame` + `shape`s + edges, legacy `flow` regions render read-only until converted |
| | `theme.set`, `find.run` → `FindResult`, `find.clear`, `doc.requestText` → `{text}` | as above |
| | `board.refUpdated {key, card}` · `board.insertRefs {cards, at?}` · `board.command {command}` | native pushes `refUpdated` whenever a referenced file changes (saved in the app or on disk); `thumbURL`/`htmlURL` carry `?v=<mtime>` so embeds reload |
| | `board.refMoved {from, to, card}` | referenced file renamed/moved: every node with `refKey(from)` now points at `to` (not an undo step; history snapshots are rewritten too) |
| | `board.drop {cards, clientX, clientY}` | after native copied Finder drops (into sibling `附件/`); coordinates are WebView client coords |
| | `board.select {ids, fit?}` | layers panel click |
| | `board.updateNode {id, patch: BoardNodePatch}` | inspector edit (`title, color, dir, t, sub, w, h, collapsed` or ink `brush, color, width, opacity`), undoable |
| | `board.setTool {tool}` · `board.drawer {open, scope?, query?}` | `tool` includes `todo` and, for editable canvases, `brush` and `eraser`; `query:'.html'` (former 「嵌入网页」) opens the drawer on its 网页 filter |
| web → native | `board.changed {id, doc}` | debounced full document; native writes the file (≈1 s) |
| | `nav.open {ref, from?}` | open referenced file; `from` is the back snapshot |
| | `asset.resolve {refs}` | reply `Record<refKey, CardData>` |
| | `files.list {scope, query}` | reply `FileListItem[]` (board files excluded) |
| | `files.importDropped {at}` | web saw a Finder drop it cannot read; native may ignore when it handles drops itself |
| | `files.create {kind: md\|json\|canvas, name}` | reply `CardData`: file created (starter content, free name) in the board's folder, or the library inbox when the board is in a project |
| native → board | `board.magnify {scale?, x, y}` | trackpad pinch forwarded by the web view (`scale` multiplies zoom around web-view point x/y); no `scale` = two-finger double tap (toggle 100% / fit) |
| | `ui.state {…, layers, selected, stats}` | drives the board inspector |
| | `board.refAction {ref, action:'relocate'\|'restore'}` | missing / trashed card buttons |
| | `board.copyText {text}` | clipboard fallback; native writes to NSPasteboard |

## Diff (`diff-view.js`, `ready.surface = 'diff-view'`)

Read-only whole-file diff for project Git changes (spec/v7/12-git.md §3). Native computes the diff with
`git diff --no-index -U<all>` and sends every line of both versions in order; the page never edits.

| Direction | Message | Notes / reply |
| --- | --- | --- |
| native → web | `diff.load {id, text, kinds, language?, fileName, mode, theme, dark, zoom, keepScroll?}` | `text` = all lines joined by `\n`; `kinds` = one char per line (`' '` context, `+` added, `-` deleted); `mode` = `full` \| `changes` (仅看变更: unchanged runs ≥ 4 lines beyond 3 lines of context fold into a clickable bar). `keepScroll` keeps position when reloading the same `id` |
| | `diff.setMode {mode}` | re-folds without reloading |
| | `diff.step {dir: 1\|-1}` | reply `DiffState {index, total, atEnd?, atStart?}`; `atEnd`/`atStart` = no further change in this file (native moves to the next file) |
| | `theme.set`, `zoom.set`, `find.run` → `FindResult`, `find.clear` | as above; find covers deleted lines too |
| web → native | `diff.state {index, total}` | current change (1-based, 0 = none) whenever it changes, including by scrolling |

Assets: `king-asset://thumb/<id>` (PNG thumbnail) and `king-asset://file/<id>[/<relative>]` (file bytes, by library UUID; relative paths stay inside the file's directory).

## Text fidelity

- Untouched documents round-trip byte-identically: md compares Crepe's serialization with its first serialization; code compares the CodeMirror doc with the loaded one. In both cases the **original string** is returned.
- Code editor keeps `\r\n` / `\r` line endings when the file uses one style consistently; files with mixed endings are written with `\n` once edited (native keeps encoding/BOM per spec 04 §4).
- JSON format (⇧⌥F / `editor.command format`) keeps key order, number spelling, escapes, BOM, line-ending style and the final newline; it is one undoable transaction.

## Legacy v6 compatibility (md-editor only)

If the page defines `window.__foInit = { markdown, centered?, anchor? }` before loading `md-editor.js`, the surface runs in legacy mode (system light/dark, Paper palette, no mock):
posts `{type:'ready'}`, `{type:'change', markdown}` (150 ms), `{type:'link', href}` (⌘-click) to `webkit.messageHandlers.fileone`, and exposes
`__foGetMarkdown()`, `__foGetAnchor()`, `__foSetCentered(on)`, `__foScrollToHeading(index)`. Swift must link `md-editor.css` instead of `milkdown.css` + `milkdown-dark.css` (dark mode now comes from tokens).

## Dev / debug globals

- `window.kingMock` — present only without a native `king` handler and outside legacy mode (`bridge/mock.ts`): `send(msg)`, `log`, `on(type, cb)`, `saved`, `failNextSave`, `quiet`. Replies to `doc.save`, `files.list`, `asset.resolve` in memory.
- `window.kingMd` — `{ load(text, editing?), text(), editing() }`.
- `window.kingCode` — `{ view(), text(), format(), language() }`.
- `window.kingDiff` — `{ view(), state() }`.
