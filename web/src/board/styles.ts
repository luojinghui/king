// Board stylesheet (ported from design/v7/index.html: canvas, nodes, chrome, shared card). Injected once.
const css = String.raw`
:root{--font:-apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC",sans-serif;--mono:"SF Mono",ui-monospace,Menlo,monospace}
*{box-sizing:border-box}
html,body{margin:0;height:100%}
body{font-family:var(--font);background:var(--win);color:var(--text);font-size:13px;-webkit-font-smoothing:antialiased;overflow:hidden;-webkit-user-select:none;user-select:none}
#board{position:fixed;inset:0}
button{font:inherit;color:inherit;background:none;border:0;padding:0;cursor:default}
input{font:inherit;color:var(--text)}
svg.i{width:16px;height:16px;fill:none;stroke:currentColor;stroke-width:1.6;stroke-linecap:round;stroke-linejoin:round;flex:none}
@keyframes pop{from{opacity:0;transform:scale(.97) translateY(-3px)}}
.tb{height:28px;min-width:28px;padding:0 6px;border-radius:7px;display:inline-flex;align-items:center;justify-content:center;gap:5px;color:var(--text2);white-space:nowrap}
.tb:hover{background:var(--hover);color:var(--text)}
.tb:active{background:var(--press)}
.tb[disabled]{opacity:.35;pointer-events:none}

/* canvas */
.canvas{--grid-dot:color-mix(in srgb,var(--line2) 65%,transparent);--grid-line:color-mix(in srgb,var(--line2) 32%,transparent);position:absolute;inset:0;overflow:hidden;background-color:var(--win);background-image:radial-gradient(circle,var(--grid-dot) 1px,transparent 1.2px);background-size:22px 22px;touch-action:none}
.canvas[data-grid=lines]{background-image:linear-gradient(var(--grid-line) 1px,transparent 1px),linear-gradient(90deg,var(--grid-line) 1px,transparent 1px)}
.canvas[data-grid=none]{background-image:none}
.canvas.panning,.canvas.space{cursor:grab}.canvas.panning:active{cursor:grabbing}
.canvas.tool-add{cursor:crosshair}
.canvas.dragging iframe{pointer-events:none}
.cv-inner{position:absolute;left:0;top:0;transform-origin:0 0;will-change:transform}
.cv-node{position:absolute;z-index:2}
.cv-node.frame{z-index:0}
.cv-node.region{z-index:1}
.cv-edges{position:absolute;left:0;top:0;width:10px;height:10px;overflow:visible;pointer-events:none;z-index:1}
.cv-edges .hitp{pointer-events:stroke;stroke:transparent;stroke-width:12;fill:none;cursor:pointer}
.cv-edges path.on{stroke:var(--accent)!important}
.cv-node.sel{outline:2px solid var(--accent);outline-offset:5px;border-radius:14px}
.cv-node.frame.sel,.cv-node.region.sel{border-radius:18px}
.cv-node.hit{outline:3px solid #ffb020;outline-offset:5px;border-radius:14px}
.cv-node.linkfrom{outline:2px dashed var(--accent);outline-offset:5px;border-radius:14px}
.cv-node.k-card .card{width:100%;height:100%}
.cv-resize{position:absolute;left:0;top:0;z-index:6}
.cv-node.shape{display:flex;align-items:center;justify-content:center;font-family:var(--font);font-size:15px;line-height:1.4;color:var(--text);text-align:center}
.cv-node.shape .sh-bg{position:absolute;inset:0;overflow:visible;pointer-events:none}
.cv-node.shape .sh-bg>*{fill:color-mix(in srgb,var(--c) 13%,var(--card));stroke:var(--c);stroke-width:2.5}
.cv-node.shape .sh-t{position:relative;max-width:100%;max-height:100%;padding:8px 12px;overflow:hidden;white-space:pre-wrap;word-break:break-word}
.cv-node.shape .sh-t>div{min-width:1em;min-height:1.4em}
.cv-node.shape.sel,.cv-node.shape.hit,.cv-node.shape.linkfrom{border-radius:8px}
.cv-node.shape.s-ellipse.sel,.cv-node.shape.s-ellipse.hit{border-radius:50%}
.cv-connect{position:absolute;left:0;top:0;z-index:7}
.ch{position:absolute;box-sizing:border-box;border-radius:50%;background:color-mix(in srgb,var(--accent) 14%,var(--win));cursor:crosshair;opacity:.85;transition:transform .12s,background .12s,opacity .12s;box-shadow:0 1px 3px rgba(0,0,0,.12)}
.ch svg{display:block;fill:none;stroke:var(--accent);stroke-width:1.8;stroke-linecap:round}
.ch:hover{background:var(--accent);transform:scale(1.2);opacity:1}
.ch:hover svg{stroke:var(--on-accent)}
.cv-connect-line{z-index:7}
.cv-prompt{position:absolute;z-index:85;width:300px;padding:12px;border-radius:12px;background:var(--menu);-webkit-backdrop-filter:blur(24px) saturate(1.6);backdrop-filter:blur(24px) saturate(1.6);box-shadow:0 0 0 .5px rgba(0,0,0,.2),0 14px 36px rgba(0,0,0,.2);animation:pop .12s ease-out;-webkit-user-select:text;user-select:text}
.cv-prompt .pp-h{display:flex;align-items:center;gap:7px;font-weight:600;font-size:13px;margin-bottom:9px}
.cv-prompt .pp-row{display:flex;align-items:center;gap:4px;height:30px;padding:0 9px;border-radius:7px;background:var(--card);box-shadow:0 0 0 1px var(--line2)}
.cv-prompt .pp-row:focus-within{box-shadow:0 0 0 2px var(--accent)}
.cv-prompt input{flex:1;min-width:0;border:0;outline:0;background:none;font-size:13.5px}
.cv-prompt .pp-ext{color:var(--text3);font-size:12.5px}
.cv-prompt .pp-f{display:flex;align-items:center;gap:6px;margin-top:10px;font-size:11px;color:var(--text3)}
.cv-prompt .pp-f span{margin-right:auto}
.cv-prompt .pp-b{height:24px;padding:0 10px;border-radius:6px;font-size:12px;color:var(--text);box-shadow:0 0 0 1px var(--line2)}
.cv-prompt .pp-b.pri{background:var(--accent);color:var(--on-accent);box-shadow:none}
.rh{position:absolute;box-sizing:border-box;background:var(--win);border:1.5px solid var(--accent)}
.rh-nw,.rh-se{cursor:nwse-resize}.rh-ne,.rh-sw{cursor:nesw-resize}.rh.wo{cursor:ew-resize}
.canvas.resizing,.canvas.resizing *{cursor:inherit}
.canvas.resizing iframe{pointer-events:none}
.cv-node.k-card .card:hover{transform:none}
.ref-tag{position:absolute;left:10px;top:-11px;z-index:5;font-size:10.5px;padding:2px 7px;border-radius:6px;background:var(--text);color:var(--win);display:flex;gap:4px;align-items:center;white-space:nowrap}
.ref-tag svg.i{width:10px;height:10px}
.frame{border-radius:18px;background:color-mix(in srgb,var(--c) 6%,transparent);border:1.5px solid color-mix(in srgb,var(--c) 32%,transparent)}
.fr-tab{position:absolute;left:0;top:-32px;height:25px;display:flex;align-items:center;gap:6px;padding:0 10px;border-radius:8px;background:color-mix(in srgb,var(--c) 16%,var(--win));color:color-mix(in srgb,var(--c) 70%,var(--text));font-size:12.5px;font-weight:600;white-space:nowrap;cursor:move}
.fr-tab svg.i{width:13px;height:13px}
.fr-tab .cnt{font-weight:400;opacity:.75}
.rg-mode{display:flex;align-items:center;gap:2px;margin-left:4px;padding:0 4px 0 7px;height:19px;border-radius:5px;background:var(--card);color:var(--text2);font-size:11px;font-weight:500}
.rg-mode svg.i{width:10px;height:10px}
.rg-mode:hover{color:var(--text)}
.fr-tab .rg-mode+.rg-mode{margin-left:2px}
/* sequence diagram editing */
.sq-hit{fill:none;stroke:transparent;stroke-width:14;pointer-events:stroke;cursor:pointer}
.sq-life{fill:transparent;pointer-events:all;cursor:crosshair}
.sq-life:hover{fill:color-mix(in srgb,var(--accent) 8%,transparent)}
.sq-addp{position:absolute;display:flex;align-items:center;justify-content:center;gap:4px;border-radius:8px;border:1.5px dashed var(--line2);color:var(--text3);font-size:12px}
.sq-addp:hover{border-color:var(--accent);color:var(--accent);background:color-mix(in srgb,var(--accent) 6%,transparent)}
.sq-addp svg.i{width:13px;height:13px}
.sq-tip{position:absolute;font-size:11px;color:var(--text3);white-space:nowrap;pointer-events:none}
.sq-p{position:absolute;display:flex;align-items:center;justify-content:center;font-size:12.5px;font-weight:600;color:var(--text);white-space:nowrap;overflow:hidden;padding:0 6px}
.sq-m{position:absolute;display:flex;gap:3px;align-items:baseline;font-size:11.5px;line-height:16px;color:var(--text2);white-space:nowrap;padding:1px 5px;border-radius:5px}
.sq-m.on{background:color-mix(in srgb,var(--accent) 14%,var(--card));color:var(--text)}
.sq-m .sq-n{opacity:.7}
.sq-p .editing,.sq-m .editing{min-width:24px;outline-offset:2px}
.node-bar{position:absolute;z-index:9;transform:translateY(-50%);display:flex;align-items:center;gap:1px;padding:3px;border-radius:9px;background:var(--menu);-webkit-backdrop-filter:blur(20px);backdrop-filter:blur(20px);box-shadow:0 0 0 .5px rgba(0,0,0,.18),0 6px 18px rgba(0,0,0,.14);white-space:nowrap;animation:pop .12s ease-out}
.node-bar .tb{height:24px;min-width:24px;padding:0 4px;border-radius:6px}
.node-bar .tb svg.i{width:14px;height:14px}
.node-bar .tb.on{background:var(--accent);color:var(--on-accent)}
.node-bar>svg.i{width:13px;height:13px;color:var(--text3);margin:0 1px}
.node-bar select{height:22px;max-width:110px;border:0;border-radius:6px;background:var(--hover);color:var(--text);font:inherit;font-size:11.5px;padding:0 4px}
.node-bar::before{content:"";position:absolute;left:-12px;top:50%;width:12px;border-top:1.5px dashed color-mix(in srgb,var(--accent) 60%,transparent)}
.node-bar .nb-sep{width:1px;height:16px;background:var(--line2);margin:0 3px}
/* to-do list */
.cv-node.todo{border-radius:14px;background:var(--card);box-shadow:0 0 0 1px color-mix(in srgb,var(--c) 22%,var(--line)),var(--shadow);overflow:hidden;font-size:13px}
.cv-node.todo.sel,.cv-node.todo.hit{border-radius:16px}
.td-h{position:relative;height:46px;display:flex;align-items:center;gap:8px;padding:0 14px;font-weight:600;font-size:14px;background:color-mix(in srgb,var(--c) 9%,var(--card));color:color-mix(in srgb,var(--c) 55%,var(--text));cursor:move}
.td-h svg.i{width:16px;height:16px;flex:none}
.td-h .ttl{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--text)}
.td-n{font-size:11.5px;font-weight:500;color:var(--text3);font-variant-numeric:tabular-nums}
.td-p{position:absolute;left:0;bottom:0;height:2px;background:var(--c);transition:width .25s}
.td-list{padding:3px 0}
.td-it{height:32px;display:flex;align-items:center;gap:9px;padding:0 10px 0 14px}
.td-it:hover{background:var(--hover)}
.td-ck{width:17px;height:17px;flex:none;border-radius:5px;box-shadow:inset 0 0 0 1.5px var(--line2);display:flex;align-items:center;justify-content:center;color:var(--on-accent);transition:background .12s}
.td-ck:hover{box-shadow:inset 0 0 0 1.5px var(--c)}
.td-it.done .td-ck{background:var(--c);box-shadow:none}
.td-ck svg.i{width:12px;height:12px;stroke-width:2.4}
.td-t{flex:1;min-width:0;min-height:18px;line-height:18px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.td-it.done .td-t{color:var(--text3);text-decoration:line-through}
.td-t.editing{white-space:nowrap;overflow:visible;text-decoration:none}
.td-x{width:20px;height:20px;border-radius:5px;display:flex;align-items:center;justify-content:center;color:var(--text3);opacity:0}
.td-it:hover .td-x{opacity:1}
.td-x:hover{background:var(--press);color:var(--text)}
.td-x svg.i{width:12px;height:12px}
.td-add{height:38px;width:100%;display:flex;align-items:center;gap:8px;padding:0 14px;color:var(--text3);font-size:12.5px;border-top:1px solid var(--line)}
.td-add:hover{color:var(--text);background:var(--hover)}
.td-add svg.i{width:14px;height:14px}
.region{border-radius:18px;background:var(--card);box-shadow:0 0 0 1px color-mix(in srgb,var(--c) 30%,var(--line)),var(--shadow)}
.region svg.dg{position:absolute;left:0;top:0;overflow:visible}
.region .rg-body{position:absolute;left:0;top:0;transform-origin:0 0}
.idea{width:240px;height:96px;border-radius:48px;background:var(--text);color:var(--win);display:flex;flex-direction:column;align-items:center;justify-content:center;font-family:var(--font);font-size:22px;font-weight:600;box-shadow:0 10px 30px rgba(0,0,0,.18)}
.idea small{font-family:var(--font);font-size:11.5px;opacity:.65;font-weight:400;margin-top:4px}
.cv-node.sticky{width:190px;height:150px;padding:16px;border-radius:4px 4px 18px 4px;font-family:var(--font);font-size:15px;line-height:1.5;box-shadow:0 10px 24px rgba(0,0,0,.12);color:#3a2f1a;white-space:pre-wrap;overflow:hidden}
.cv-node.sticky>div{min-height:100%}
.cv-node.text{font-family:var(--font);font-size:30px;font-weight:600;line-height:1.3;white-space:pre;color:var(--text)}
.cv-node.text>.rt{display:block;min-width:.6em;min-height:1.3em;outline:none;cursor:default}
.cv-node.text>.rt.editing{white-space:pre;outline-offset:4px;cursor:text;-webkit-user-select:text;user-select:text;caret-color:var(--accent)}
.rt .rb{position:relative;min-height:1.3em}
.rt .rb[data-b=h1]{font-size:1.6em;font-weight:700;line-height:1.25}
.rt .rb[data-b=h2]{font-size:1.32em;font-weight:700;line-height:1.25}
.rt .rb[data-b=h3]{font-size:1.12em;font-weight:650;line-height:1.3}
.rt .rb[data-b=ol],.rt .rb[data-b=ul],.rt .rb[data-b=todo]{padding-left:1.45em}
.rt .rb[data-b=ol]::before,.rt .rb[data-b=ul]::before{position:absolute;left:0;top:0;width:1.2em;text-align:right;color:var(--text3);font-weight:400;font-variant-numeric:tabular-nums;pointer-events:none}
.rt .rb[data-b=ol]::before{content:attr(data-n) "."}
.rt .rb[data-b=ul]::before{content:"•";text-align:center}
.rt .rb-ck,.rt.editing .rb[data-b=todo]::before{position:absolute;left:.1em;top:.27em;width:.78em;height:.78em;box-sizing:border-box;border-radius:.2em;border:max(1.5px,.09em) solid color-mix(in srgb,currentColor 45%,transparent);background:transparent center/80% no-repeat;padding:0;cursor:pointer}
.rt.editing .rb[data-b=todo]::before{content:""}
.rt .rb[data-done] .rb-ck,.rt.editing .rb[data-b=todo][data-done]::before{background-color:var(--accent);border-color:var(--accent);background-image:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M3.5 8.5l3 3 6-7' fill='none' stroke='white' stroke-width='2.2' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E")}
.rt .rb[data-b=todo][data-done]{color:var(--text3);text-decoration:line-through;text-decoration-color:color-mix(in srgb,currentColor 60%,transparent)}
.rt b,.rt strong{font-weight:bolder}
.rt mark{background:color-mix(in srgb,#ffd43b 50%,transparent);color:inherit;border-radius:.15em;padding:0 .08em}
.rt code{font-family:var(--mono);font-size:.86em;background:color-mix(in srgb,var(--text) 8%,transparent);border-radius:.25em;padding:.04em .28em}
.rt s,.rt strike,.rt del{text-decoration-color:color-mix(in srgb,currentColor 70%,transparent)}
.cv-node.text.sel,.cv-node.text.hit,.cv-node.text.linkfrom{border-radius:6px;outline-offset:4px}
.cv-node.text small{display:block;font-family:var(--font);font-size:13px;line-height:1.4;font-weight:400;color:var(--text3);margin-top:6px;white-space:nowrap}
.editing{outline:2px solid var(--accent);outline-offset:3px;border-radius:4px;cursor:text;-webkit-user-select:text;user-select:text;white-space:pre-wrap}
.htmlnode{border-radius:12px;overflow:hidden;background:var(--card);box-shadow:0 0 0 1px var(--line),var(--shadow)}
.htmlnode .hh{height:30px;display:flex;align-items:center;gap:6px;padding:0 10px;font-size:11.5px;background:var(--codebg);border-bottom:1px solid var(--line);cursor:move;white-space:nowrap}
.htmlnode .hh b{font-weight:600;flex:1;overflow:hidden;text-overflow:ellipsis}
.htmlnode .hh .tb{height:22px;min-width:22px}
.htmlnode .hh .tb svg.i{width:13px;height:13px}
.live{font-size:10.5px;color:#2a9d5c;display:flex;align-items:center;gap:4px}
.live::before{content:"";width:6px;height:6px;border-radius:50%;background:#34c759}
.live.paused{color:var(--text3)}.live.paused::before{background:var(--text3)}
.htmlnode iframe,.htmlnode .snap{width:100%;height:calc(100% - 30px);border:0;display:block;background:#fff}
.htmlnode .snap{background-size:cover;background-position:top center}
.htmlnode.missing .snap{background:var(--codebg);display:flex;align-items:center;justify-content:center;color:var(--text3)}
.elabel{position:absolute;transform:translate(-50%,-50%);padding:2px 9px;border-radius:10px;background:var(--win);box-shadow:0 0 0 1px var(--line2);font-size:11px;color:var(--text2);z-index:3;white-space:nowrap;cursor:pointer}
.elabel.on{box-shadow:0 0 0 1.5px var(--accent);color:var(--text)}
.elabel.edit{min-width:40px;box-shadow:0 0 0 2px var(--accent)}
.elabel .editing{outline:0}
.mnode{position:absolute;white-space:nowrap;font-size:13px;border-radius:8px;display:flex;align-items:center;justify-content:center;cursor:default;transition:box-shadow .12s}
.mnode.d0{background:var(--text);color:var(--win);font-size:16px;font-weight:600;border-radius:12px}
.mnode.d1{background:var(--bc);color:#fff;font-weight:600}
.mnode.d2{background:color-mix(in srgb,var(--bc) 12%,var(--card));color:var(--text);box-shadow:inset 0 0 0 1px color-mix(in srgb,var(--bc) 30%,transparent)}
.mnode.msel,.mo.msel{box-shadow:0 0 0 2px var(--win),0 0 0 4px var(--accent)}
.mnode.hit,.mo.hit{box-shadow:0 0 0 3px #ffb020}
.mnode .editing{outline-offset:6px;min-width:20px;text-align:center}
.mnode.dragging{opacity:.35}
.mnode.drop,.mo.drop{box-shadow:0 0 0 2px var(--win),0 0 0 4px #34c759}
.m-add,.m-fold{position:absolute;z-index:4;transform:translate(-50%,-50%);border-radius:50%;display:flex;align-items:center;justify-content:center}
.m-add{width:20px;height:20px;background:var(--accent);color:var(--on-accent);box-shadow:0 2px 6px rgba(0,0,0,.18)}
.m-add:hover{transform:translate(-50%,-50%) scale(1.15)}
.m-add svg.i{width:13px;height:13px;stroke-width:2.2}
.m-fold{min-width:16px;height:16px;padding:0 4px;border-radius:8px;background:var(--card);box-shadow:0 0 0 1.5px var(--bc);color:var(--bc);font-size:10px;font-weight:700}
.m-fold svg.i{width:10px;height:10px;stroke-width:2.4}
.m-fold.folded{background:var(--bc);color:#fff}
.topic-ghost{position:absolute;z-index:90;pointer-events:none;padding:4px 10px;border-radius:8px;background:var(--text);color:var(--win);font-size:12px;opacity:.85;white-space:nowrap;box-shadow:0 6px 16px rgba(0,0,0,.2)}
.topic-ghost.ok{background:#2a9d5c;color:#fff;opacity:1}
.mind-outline .mo{height:28px;display:flex;align-items:center;gap:6px;font-size:13px;white-space:nowrap;border-radius:6px;padding-right:6px}
.mind-outline .mo.d0{font-weight:700;font-size:15px}
.mind-outline .mo.d1{font-weight:600}
.mind-outline .mo i{width:6px;height:6px;border-radius:50%;background:var(--bc);flex:none}
.flow-t{font-family:var(--font)}

/* chrome */
.cv-top{position:absolute;left:16px;top:14px;right:16px;z-index:5;display:flex;gap:6px;align-items:center;pointer-events:none}
.cv-top>*{pointer-events:auto}
.chip{height:28px;display:flex;align-items:center;gap:6px;padding:0 10px;border-radius:8px;background:var(--menu);-webkit-backdrop-filter:blur(14px);backdrop-filter:blur(14px);box-shadow:0 0 0 1px var(--line);font-size:12px;color:var(--text2);white-space:nowrap;flex:none}
.chip:hover{color:var(--text);box-shadow:0 0 0 1px var(--line2)}
.chip i{width:8px;height:8px;border-radius:3px;background:var(--c)}
.chip.on{background:var(--accent);color:var(--on-accent)}
.chip svg.i{width:13px;height:13px}
.chips{display:flex;gap:6px;min-width:0;overflow:hidden;pointer-events:auto}
.cv-hint{font-size:12px;color:var(--text2);background:var(--menu);padding:5px 10px;border-radius:8px;box-shadow:0 0 0 1px var(--line);margin-left:auto;white-space:nowrap;flex:none}
.dock{position:absolute;left:50%;bottom:22px;transform:translateX(-50%);display:flex;align-items:center;gap:2px;padding:5px;border-radius:14px;background:var(--menu);-webkit-backdrop-filter:blur(20px);backdrop-filter:blur(20px);box-shadow:0 0 0 1px var(--line),0 12px 30px rgba(0,0,0,.14);z-index:6}
.dock .tb{width:34px;height:34px;border-radius:9px}
.dock .tb.on{background:var(--accent);color:var(--on-accent)}
.dock .dsep{width:1px;height:22px;background:var(--line2);margin:0 4px}
.dock .tb.more{position:relative}
.dock .tb.more::after{content:"";position:absolute;right:4px;bottom:4px;border:3px solid transparent;border-right-color:currentColor;border-bottom-color:currentColor;border-radius:1px;opacity:.55}
.dock .tray-t{width:auto;padding:0 5px 0 8px;gap:1px}
.dock .tray-t svg.i+svg.i{width:12px;height:12px;opacity:.6}
.dock .tray-t.open{background:var(--hover);color:var(--text)}
.dock-tray{display:flex;align-items:center;gap:2px;max-width:0;overflow:hidden;opacity:0;transition:max-width .22s cubic-bezier(.2,.8,.2,1),opacity .16s,margin .22s}
.dock-tray.open{max-width:140px;opacity:1;margin-left:4px}
.dock-tray .tb{flex:none}
.cv-br{position:absolute;right:18px;bottom:22px;z-index:6;display:flex;align-items:center;gap:8px}
.cv-info{position:relative;padding:3px;border-radius:10px;background:var(--menu);box-shadow:0 0 0 1px var(--line),var(--shadow)}
.cv-info .tb{width:28px;height:28px;border-radius:7px;color:var(--text3)}
.cv-info:hover .tb{background:var(--hover);color:var(--text)}
.cv-info svg.i{width:16px;height:16px}
.cv-tips{position:absolute;right:0;bottom:calc(100% + 8px);padding:8px 12px;border-radius:10px;background:var(--menu);-webkit-backdrop-filter:blur(24px) saturate(1.6);backdrop-filter:blur(24px) saturate(1.6);box-shadow:0 0 0 .5px rgba(0,0,0,.18),0 10px 28px rgba(0,0,0,.16);font-size:12px;line-height:24px;white-space:nowrap;opacity:0;visibility:hidden;transform:translateY(4px);transition:opacity .12s,transform .12s,visibility .12s;pointer-events:none}
.cv-info:hover .cv-tips{opacity:1;visibility:visible;transform:none}
.cv-tips div{display:flex;justify-content:space-between;gap:24px}
.cv-tips b{font-weight:500;color:var(--text)}
.cv-tips span{color:var(--text3)}
.cv-zoom{display:flex;align-items:center;gap:2px;padding:3px;border-radius:10px;background:var(--menu);box-shadow:0 0 0 1px var(--line),var(--shadow)}
.cv-zoom .pct{font-size:11.5px;color:var(--text2);width:44px;height:28px;text-align:center;border-radius:7px}
.cv-zoom .pct:hover{background:var(--hover);color:var(--text)}
/* Ink: only the stroked path receives selection events. The input surface shields live web embeds. */
.ink-node,.ink-draft{position:absolute;z-index:4;overflow:visible;pointer-events:none}
.ink-draft{left:0;top:0;width:1px;height:1px}
.ink-node.erasing{visibility:hidden}
.ink-node.sel{border-radius:5px}
.canvas[data-tool-mode=select] .ink-hit{pointer-events:stroke;cursor:move}
.ink-surface{position:absolute;inset:0;z-index:3;cursor:crosshair}
.canvas:not([data-tool-mode=brush],[data-tool-mode=eraser]) .ink-cursor{display:none}
.ink-cursor{position:absolute;pointer-events:none;transform:translate(-50%,-50%);border-radius:50%;box-shadow:0 0 0 1px #fff,0 0 0 2px #0005;z-index:4}
.canvas:has(.ink-cursor:not([hidden])) .ink-surface{cursor:none}
.canvas:is(.space,.panning) .ink-surface{cursor:grab}
.canvas:is(.space,.panning) .ink-surface:active{cursor:grabbing}
.ink-panel{position:absolute;left:16px;top:calc(50% - 14px);transform:translateY(-50%);width:214px;padding:14px 17px 18px;z-index:6;border-radius:16px;background:var(--menu);-webkit-backdrop-filter:blur(24px);backdrop-filter:blur(24px);box-shadow:0 0 0 1px var(--line),0 6px 24px #28231814}
.ink-head,.ink-types,.ink-label,.ink-widths,.ink-panel button{display:flex;align-items:center}
.ink-panel button{justify-content:center;cursor:pointer}
.ink-panel button:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
.ink-head{margin-right:-6px}
.ink-head strong{margin-right:auto;font-size:15px}
.ink-head .ink-delete{color:#e34a46}
.ink-types{gap:3px;padding:3px;background:var(--hover);border-radius:9px;margin-top:12px}
.ink-types button{flex:1;gap:5px;height:31px;color:var(--text2);border-radius:6px}
.ink-types button[aria-pressed=true]{background:var(--card);box-shadow:0 1px 4px #16172b1f;color:var(--text);font-weight:550}
.ink-sample{display:block;width:100%;height:64px;margin-top:12px;border-radius:10px;border:1px solid var(--line);background:radial-gradient(circle,var(--line2) .7px,transparent .95px) var(--win);background-size:12px 12px}
.ink-label{justify-content:space-between;font-weight:500;margin:17px 0 10px}
.ink-label span{font-size:12px;color:var(--text2);font-weight:400;font-variant-numeric:tabular-nums}
.ink-colors{display:grid;grid-template-columns:repeat(4,28px);justify-content:space-between;row-gap:11px;padding:2px 3px}
.ink-colors button{border-radius:50%;background:var(--ink);height:28px;width:28px;color:white}
.ink-colors button:first-child{color:var(--win)}
.ink-colors button:nth-child(7){color:#594500}
.ink-colors button[aria-pressed=true]{box-shadow:0 0 0 2px var(--card),0 0 0 4px var(--ink)}
.ink-colors button:hover{transform:scale(1.06)}
.ink-colors .i{stroke-width:2.8}
.ink-widths{gap:6px}
.ink-widths button{flex:1;height:32px;border:1px solid var(--line2);border-radius:8px}
.ink-widths button:hover,.ink-types button:hover{background-color:var(--hover)}
.ink-widths button[aria-pressed=true]{border-color:var(--accent);color:var(--accent);background:var(--sel)}
.ink-widths i{width:20px;border-radius:8px;background:currentColor}
.ink-panel input{display:block;appearance:none;-webkit-appearance:none;background:transparent;width:100%;height:16px;margin:0;cursor:pointer}
.ink-panel input::-webkit-slider-runnable-track{height:5px;border-radius:4px;background:linear-gradient(90deg,var(--accent) var(--percent),var(--line2) var(--percent))}
.ink-panel input::-webkit-slider-thumb{appearance:none;-webkit-appearance:none;height:16px;width:16px;margin-top:-5.5px;background:white;border:1px solid #0001;border-radius:50%;box-shadow:0 1px 5px #0003}

/* Keep the dock and zoom controls clear of one another, including the expanded diagram tray. */
.canvas[data-kind=canvas] .cv-br{bottom:27px}
.canvas[data-kind=canvas] .menu{max-height:calc(100% - 85px);overflow-y:auto}
@media(max-width:1040px){
  .canvas[data-kind=canvas] .cv-br{bottom:80px}
}
@media(max-width:760px),(max-height:580px){
  .canvas[data-kind=canvas] .cv-br{top:11px;bottom:auto;right:16px}
  .canvas[data-kind=canvas] .cv-top{right:188px}
  .canvas[data-kind=canvas] .cv-hint{display:none}
  .canvas[data-kind=canvas] .cv-tips{top:calc(100% + 8px);bottom:auto}
  .canvas[data-kind=canvas] .chips{overflow-x:auto;scrollbar-width:none}
  .canvas[data-kind=canvas] .chips::-webkit-scrollbar{display:none}
  .ink-panel{top:auto;bottom:78px;left:50%;transform:translateX(-50%);width:min(526px,calc(100% - 24px));padding:11px 14px;display:grid;grid-template-columns:154px 1fr auto;gap:10px 13px;align-items:center}
  .ink-label,.ink-head strong,.ink-sample{display:none}
  .ink-head{grid-area:1/3}
  .ink-types{margin-top:0;grid-area:1/1}
  .ink-colors{grid-area:1/2;display:flex;padding:0}
  .ink-colors button{width:22px;height:22px}
  .ink-widths{grid-area:2/1}
  .ink-panel input{grid-area:2/2/3/4}
}
@media(max-width:360px){
  .canvas[data-kind=canvas] .dock .tb{width:30px}
}
@media(max-width:540px){
  .ink-panel{grid-template-columns:1fr 1fr auto}
  .ink-types{grid-area:1/1/2/3}
  .ink-colors{grid-area:2/1/3/4;padding:1px 3px}
  .ink-widths{grid-area:3/1}
  .ink-panel input{grid-area:3/2/4/4}
  .ink-widths i{width:16px}
}
.cv-drawer{position:absolute;left:16px;top:56px;bottom:88px;width:264px;z-index:7;background:var(--menu);-webkit-backdrop-filter:blur(24px);backdrop-filter:blur(24px);border-radius:14px;box-shadow:0 0 0 .5px rgba(0,0,0,.18),0 14px 40px rgba(0,0,0,.16);display:flex;flex-direction:column;animation:pop .15s}
.cv-drawer .dh{display:flex;align-items:center;gap:6px;padding:12px 12px 8px;font-weight:600}
.cv-drawer .dh span{flex:1}
.ins-seg{display:flex;background:var(--hover);border-radius:8px;padding:2px;margin:0 12px 8px}
.ins-seg button{flex:1;height:24px;border-radius:6px;color:var(--text2);font-size:12px}
.ins-seg button.on{background:var(--card);color:var(--text);box-shadow:0 1px 2px rgba(0,0,0,.12)}
.dr-types{display:flex;gap:4px;margin:0 12px 8px}
.dr-types button{height:22px;padding:0 9px;border-radius:11px;font-size:11.5px;color:var(--text2);box-shadow:0 0 0 1px var(--line2)}
.dr-types button:hover{color:var(--text)}
.dr-types button.on{background:var(--text);color:var(--win);box-shadow:none}
.pv-filter{height:28px;border-radius:7px;background:var(--hover);display:flex;align-items:center;gap:6px;padding:0 8px;color:var(--text3);margin:0 12px 8px}
.pv-filter input{border:0;outline:0;background:transparent;flex:1;min-width:0}
.pv-filter svg.i{width:13px;height:13px}
.dr-list{flex:1;overflow:auto;padding:0 6px 10px}
.dr-h{font-size:11px;color:var(--text3);font-weight:600;padding:8px 8px 4px}
.dr-dir{display:flex;align-items:center;gap:5px;height:28px;padding-right:8px;border-radius:7px;cursor:default;white-space:nowrap;color:var(--text2);font-size:12px;font-weight:500}
.dr-dir:hover{background:var(--hover);color:var(--text)}
.dr-dir .nm{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis}
.dr-dir svg.chev{width:11px;height:11px;flex:none;color:var(--text3)}
.dr-dir svg.fd{width:14px;height:14px;flex:none;color:var(--text3)}
.dr-dir .ct{font-size:10.5px;color:var(--text3);font-variant-numeric:tabular-nums}
.dr-item{display:flex;align-items:center;gap:8px;height:30px;padding:0 8px;border-radius:8px;cursor:grab;white-space:nowrap}
.dr-item:hover{background:var(--hover)}
.dr-item .nm{flex:1;overflow:hidden;text-overflow:ellipsis}
.dr-tip{font-size:11px;color:var(--text3);padding:8px 14px 12px;border-top:1px solid var(--line);line-height:1.6}
.dr-empty{padding:40px 0;color:var(--text3);text-align:center}
.lico{width:22px;height:22px;border-radius:6px;display:flex;align-items:center;justify-content:center;background:color-mix(in srgb,var(--c) 16%,transparent);color:color-mix(in srgb,var(--c) 85%,var(--text));flex:none}
.lico svg.i{width:13px;height:13px}
.cv-empty{position:absolute;left:50%;top:44%;transform:translate(-50%,-50%);text-align:center;color:var(--text3);line-height:1.8;z-index:2;pointer-events:none}
.cv-empty b{display:block;font-family:var(--font);font-size:22px;color:var(--text2);margin-bottom:6px}
.dropzone{position:absolute;inset:10px;z-index:35;border:2px dashed var(--accent);border-radius:16px;background:color-mix(in srgb,var(--accent) 7%,transparent);display:flex;align-items:center;justify-content:center;pointer-events:none}
.dropzone span{background:var(--accent);color:var(--on-accent);padding:9px 16px;border-radius:10px;font-weight:600;box-shadow:0 8px 24px rgba(0,0,0,.18);display:flex;gap:8px;align-items:center}
.marquee{position:absolute;z-index:8;border:1px solid var(--accent);background:var(--sel);pointer-events:none;border-radius:2px}
.menu{position:absolute;z-index:80;min-width:210px;padding:5px;border-radius:10px;background:var(--menu);-webkit-backdrop-filter:blur(24px) saturate(1.6);backdrop-filter:blur(24px) saturate(1.6);box-shadow:0 0 0 .5px rgba(0,0,0,.2),0 12px 32px rgba(0,0,0,.18);font-size:13px;animation:pop .12s ease-out}
.mi{height:28px;display:flex;align-items:center;gap:9px;padding:0 9px;border-radius:6px;white-space:nowrap;width:100%;text-align:left}
.mi:hover{background:var(--accent);color:var(--on-accent)}
.mi .sc{margin-left:auto;color:var(--text3);font-size:12px;padding-left:20px}
.mi:hover .sc{color:inherit;opacity:.8}
.mi svg.i{width:15px;height:15px}
.mi-sep{height:1px;background:var(--line2);margin:5px 8px}
.mi-h{font-size:11px;color:var(--text3);padding:4px 9px 2px}
.menu.row{display:flex;gap:2px;min-width:0;border-radius:12px}
.menu.row .mr{width:34px;height:34px;border-radius:8px;display:flex;align-items:center;justify-content:center;color:var(--text2)}
.menu.row .mr:hover{background:var(--hover);color:var(--text)}
.menu.row .mr.on{background:var(--accent);color:var(--on-accent)}
.menu.row .mr svg.i{width:19px;height:19px}
.menu.row .mr .sw{width:18px;height:18px;border-radius:50%;box-shadow:inset 0 0 0 1px rgba(0,0,0,.12)}
.menu.row .mr.on .sw{box-shadow:0 0 0 2px var(--win),0 0 0 3.5px var(--text)}
.menu.row:has(.sw) .mr{width:28px;height:28px}
.menu.row:has(.sw) .mr.on{background:none}
/* selection toolbar */
.selbar{position:absolute;z-index:60;transform:translateX(-50%);display:flex;align-items:center;gap:2px;height:36px;padding:0 4px;border-radius:11px;background:var(--menu);-webkit-backdrop-filter:blur(24px) saturate(1.6);backdrop-filter:blur(24px) saturate(1.6);box-shadow:0 0 0 .5px rgba(0,0,0,.18),0 8px 24px rgba(0,0,0,.14);white-space:nowrap;animation:pop .1s ease-out}
.selbar .sb{height:28px;min-width:28px;padding:0 6px;border-radius:7px;display:flex;align-items:center;justify-content:center;gap:4px;color:var(--text2);font-size:12px}
.selbar .sb:hover{background:var(--hover);color:var(--text)}
.selbar .sb.on{background:color-mix(in srgb,var(--accent) 16%,transparent);color:var(--accent)}
.selbar .sb.danger:hover{background:color-mix(in srgb,#e5484d 14%,transparent);color:#e5484d}
.selbar .sb[disabled]{opacity:.35;pointer-events:none}
.selbar .sb svg.i{width:16px;height:16px}
.selbar .sb-dot{width:15px;height:15px;border-radius:50%;box-shadow:inset 0 0 0 1px rgba(0,0,0,.15)}
.selbar .sb-sep{width:1px;height:18px;background:var(--line2);margin:0 3px}
.selbar .sb-count{font-size:12px;color:var(--text2);padding:0 6px}
.selbar .sb-num{min-width:22px;padding:0;text-align:center;font-variant-numeric:tabular-nums}
.selbar .sb-b{font-weight:700;font-size:14px}
.selbar .sb-m{font-size:14px;min-width:26px}.selbar .sb-b{font-weight:800}.selbar .sb-i{font-style:italic;font-family:Georgia,serif}.selbar .sb-s{text-decoration:line-through}
.selbar>svg.i{width:13px;height:13px;color:var(--text3)}
.selbar .sb-sel{height:26px;max-width:120px;border:0;border-radius:7px;background:var(--hover);color:var(--text);font:inherit;font-size:12px;padding:0 6px}

/* card (spec/v7/02-library.md §3) */
.card{--c:#7d8a99;position:relative;height:256px;border-radius:14px;background:var(--card);box-shadow:var(--shadow);display:flex;flex-direction:column;overflow:hidden;transition:transform .2s cubic-bezier(.2,.8,.2,1),box-shadow .2s;isolation:isolate}
.card::after{content:"";position:absolute;inset:0;border-radius:inherit;box-shadow:inset 0 0 0 1px var(--line);pointer-events:none;z-index:3}
.card .thumb{flex:1;position:relative;overflow:hidden;min-height:0}
.card .meta{padding:10px 13px 11px;background:var(--card);position:relative;z-index:1}
.card .name{font-size:13px;font-weight:500;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.card .sub{font-size:11.5px;color:var(--text3);margin-top:3px;display:flex;align-items:center;gap:6px;white-space:nowrap}
.badge{font-family:var(--mono);font-size:9.5px;font-weight:600;letter-spacing:.4px;text-transform:uppercase;padding:1px 5px;border-radius:4px;color:color-mix(in srgb,var(--c) 80%,var(--text));background:color-mix(in srgb,var(--c) 14%,transparent)}
.pinmark{position:absolute;top:10px;left:10px;z-index:4;width:22px;height:22px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(255,255,255,.85);-webkit-backdrop-filter:blur(8px);backdrop-filter:blur(8px);color:#d0533f;box-shadow:0 1px 3px rgba(0,0,0,.12)}
body.dark .pinmark{background:rgba(40,40,42,.85)}
.pinmark svg.i{width:12px;height:12px;stroke-width:1.8}
.th-md{position:absolute;inset:0;display:flex;flex-direction:column;background:color-mix(in srgb,var(--c) 5%,var(--paper))}
.th-md .cover{height:44%;flex:none;background-size:cover;background-position:center}
.th-md .paper{flex:1;padding:16px 16px 0;position:relative;overflow:hidden;-webkit-mask-image:linear-gradient(#000 70%,transparent);mask-image:linear-gradient(#000 70%,transparent)}
.th-md .rule{width:22px;height:3px;border-radius:2px;background:var(--c);margin-bottom:12px}
.th-md .emo{font-size:22px;margin-bottom:8px}
.th-md .h{font-family:var(--font);font-size:19px;font-weight:600;line-height:1.28;letter-spacing:-.2px;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}
.th-md .ex{font-size:11.5px;line-height:1.65;color:var(--text2);margin-top:8px}
.art{position:relative}
.art::after{content:"";position:absolute;inset:0;opacity:.35;mix-blend-mode:overlay;pointer-events:none;background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='160' height='160'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.85' numOctaves='2' stitchTiles='stitch'/></filter><rect width='100%' height='100%' filter='url(%23n)'/></svg>")}
.th-img{position:absolute;inset:0;background-size:cover;background-position:center}
.th-code{position:absolute;inset:0;background:var(--codebg);padding:14px 14px 0;-webkit-mask-image:linear-gradient(#000 65%,transparent);mask-image:linear-gradient(#000 65%,transparent)}
.th-code pre{margin:0;font-family:var(--mono);font-size:10.5px;line-height:1.65;color:var(--text2);white-space:pre}
.hk{color:var(--hl-k)}.hs{color:var(--hl-s)}.hn{color:var(--hl-n)}.hb{color:var(--hl-b)}.hc{color:var(--hl-c);font-style:italic}
.th-html{position:absolute;inset:12px 12px 0;border-radius:8px 8px 0 0;background:var(--card);box-shadow:0 0 0 1px var(--line),0 6px 16px rgba(0,0,0,.06);overflow:hidden}
.th-html .bar{height:18px;display:flex;align-items:center;gap:4px;padding:0 7px;background:var(--codebg);border-bottom:1px solid var(--line)}
.th-html .bar i{width:5px;height:5px;border-radius:50%;background:var(--line2)}
.th-html .bar span{flex:1;margin-left:6px;height:8px;border-radius:4px;background:var(--line)}
.th-html .shot{position:absolute;inset:18px 0 0;background-size:cover;background-position:top center}
.th-html .hero{height:70px;margin:8px;border-radius:6px;padding:12px;background:radial-gradient(40% 50% at 72% 38%,#ffe3b0 0%,#ffb877 30%,transparent 62%),radial-gradient(120% 80% at 10% 110%,#e2788b 0%,transparent 60%),linear-gradient(170deg,#3b4677 0%,#7a5a8c 55%,#e9a18a 100%)}
.th-html .hero b{display:block;width:60%;height:9px;border-radius:3px;background:rgba(255,255,255,.95)}
.th-html .hero s{display:block;width:40%;height:6px;border-radius:3px;background:rgba(255,255,255,.65);margin-top:7px}
.th-html .row{display:flex;gap:6px;margin:0 8px}
.th-html .row div{flex:1;height:42px;border-radius:5px;background:var(--codebg);box-shadow:inset 0 0 0 1px var(--line)}
.th-pdf{position:absolute;inset:0;background:color-mix(in srgb,#e5484d 6%,var(--paper));overflow:hidden}
.th-pdf .pg{position:absolute;left:20%;right:20%;top:18px;bottom:-12px;background:#fff;border-radius:3px;box-shadow:0 1px 2px rgba(0,0,0,.1),0 6px 16px rgba(0,0,0,.08);padding:16px 14px;background-size:cover;background-position:top center}
.th-pdf .pg.b{transform:rotate(5deg) translate(10px,4px);opacity:.7}
.th-pdf .pt{height:7px;width:70%;background:#2a2a2a;border-radius:2px;margin-bottom:10px}
.th-pdf .pl{height:3px;background:#ddd;border-radius:2px;margin-top:6px}
.th-pdf .pf{position:absolute;right:10px;bottom:10px;z-index:2;font:700 10px var(--mono);color:#fff;background:#e5484d;padding:2px 6px;border-radius:4px}
.th-svg{position:absolute;inset:0;background:var(--paper);background-size:cover;background-position:center}
.th-svg svg{width:100%;height:100%}
.th-other{position:absolute;inset:0;display:flex;flex-direction:column;gap:6px;align-items:center;justify-content:center;color:var(--text3);background:var(--paper);font-family:var(--mono);font-size:11px}
.th-other svg.i{width:30px;height:30px;stroke-width:1.2}
.kind-tag{position:absolute;right:10px;bottom:10px;z-index:2;display:flex;align-items:center;gap:4px;font-size:10.5px;font-weight:600;padding:3px 7px;border-radius:6px;background:var(--card);box-shadow:0 1px 3px rgba(0,0,0,.1);color:var(--text2)}
.kind-tag svg.i{width:11px;height:11px}
.card.t-folder{background:transparent;box-shadow:none;overflow:visible}
.card.t-folder::after{display:none}
.card.t-folder .meta{background:transparent;padding-left:4px}
.fv{position:relative;flex:1}
.fv .papers{position:absolute;left:12%;right:12%;top:8px;bottom:40%}
.fv .pp{position:absolute;bottom:0;width:46%;height:118%;border-radius:7px;background:var(--paper);box-shadow:0 0 0 1px var(--line),0 2px 6px rgba(0,0,0,.07);overflow:hidden;background-size:cover;background-position:center;transition:transform .28s cubic-bezier(.2,.8,.2,1)}
.fv .pp:nth-child(1){left:0;transform:rotate(-8deg)}
.fv .pp:nth-child(2){left:27%;transform:rotate(1deg) translateY(-6px);z-index:1}
.fv .pp:nth-child(3){right:0;transform:rotate(8deg)}
.card.t-folder:hover .pp:nth-child(1){transform:rotate(-12deg) translate(-6px,-10px)}
.card.t-folder:hover .pp:nth-child(2){transform:rotate(1deg) translateY(-18px)}
.card.t-folder:hover .pp:nth-child(3){transform:rotate(12deg) translate(6px,-10px)}
.fv .pp .ln{height:3px;border-radius:2px;background:var(--line2);margin:5px 8px 0}
.fv .pp .ln.t{height:5px;width:60%;background:var(--text3);margin-top:10px;opacity:.6}
.fv .back{position:absolute;left:0;right:0;top:20px;bottom:0;border-radius:6px 14px 14px 14px;background:color-mix(in srgb,var(--c) 55%,#000 8%)}
.fv .back::before{content:"";position:absolute;left:0;top:-12px;width:40%;height:16px;border-radius:8px 12px 0 0;background:inherit}
.fv .front{position:absolute;left:0;right:0;top:46%;bottom:0;border-radius:12px 12px 14px 14px;padding:12px 14px;display:flex;align-items:flex-end;justify-content:space-between;z-index:2;background:linear-gradient(180deg,color-mix(in srgb,var(--c) 70%,#fff 30%),color-mix(in srgb,var(--c) 88%,#fff 12%));box-shadow:0 -1px 0 rgba(255,255,255,.35) inset,0 6px 18px rgba(0,0,0,.08);color:#fff;transform-origin:bottom;transition:transform .28s}
body.dark .fv .front{filter:saturate(.75) brightness(.82)}
.card.t-folder:hover .fv .front{transform:perspective(600px) rotateX(-10deg)}
.fv .front .big{font-family:var(--font);font-size:30px;font-weight:600;line-height:1;text-shadow:0 1px 2px rgba(0,0,0,.12)}
.fv .front .big small{font-family:var(--font);font-size:11px;font-weight:500;opacity:.85;margin-left:3px}
.fv .front .emo{font-size:20px}
.card.missing .thumb,.card.missing .fv{filter:grayscale(1);opacity:.45}
.card.missing .name{color:var(--text3)}
.miss{position:absolute;left:0;right:0;top:0;bottom:56px;z-index:5;display:flex;flex-direction:column;gap:8px;align-items:center;justify-content:center;text-align:center}
.miss b{font-size:12px;color:var(--text2);background:var(--card);padding:3px 9px;border-radius:7px;box-shadow:0 0 0 1px var(--line2)}
.miss .acts{display:flex;gap:6px}
.miss button{font-size:11.5px;height:24px;padding:0 9px;border-radius:7px;background:var(--card);box-shadow:0 0 0 1px var(--line2);color:var(--text)}
.miss button:hover{background:var(--accent);color:var(--on-accent);box-shadow:none}
.card.pending .thumb{background:var(--paper)}
`;

let injected = false;
export function injectStyles(doc: Document = document) {
  if (injected) return;
  injected = true;
  const st = doc.createElement('style');
  st.id = 'king-board-css';
  st.textContent = css;
  doc.head.appendChild(st);
}
