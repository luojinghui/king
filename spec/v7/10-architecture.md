# 10 技术方案

## 1. 结论

**沿用现有的 Swift 工程（SwiftUI + AppKit），采用「原生外壳 + Web 创作区」的混合架构。** 不改用 Electron 或 Tauri 重写，也不追求全原生。

- **原生（Swift）负责**：窗口、工具栏、左栏、检查器、卡片画廊、项目目录大纲、设置、对话框、文件系统、授权、元数据、身份索引、缩略图、快速打开索引、拖放、菜单与快捷键。
- **Web（运行在 WKWebView 中的 TypeScript 包）负责**：Markdown 编辑（已有的 Milkdown）、源码编辑器（CodeMirror 6）、HTML 分栏预览、**画布引擎（无限画板 + 图解画板）**。
- 两侧通过**类型化的 JSON 消息桥**通信。原生是文件的唯一写入方，Web 侧只持有内存中的文档状态。

## 2. 方案对比

| 维度 | A. 全原生 SwiftUI / AppKit | **B. 原生外壳 + Web 创作区（推荐）** | C. Tauri（Rust + WebView） | D. Electron |
| --- | --- | --- | --- | --- |
| 与现有代码的关系 | 延续 | **延续**：v6 已有 6.5k 行 Swift，以及 Milkdown 桥接 | 重写外壳和文件服务 | 全部重写 |
| 画廊、目录树、设置的原生体验 | 最好 | **最好**（这部分仍是原生） | 一般（Web 模拟） | 一般 |
| 画布引擎（节点、连线、自动布局、可交互的 HTML 嵌入） | **难**：需要自研渲染、命中测试、文字编辑；HTML 嵌入只能为每个节点开一个 WKWebView，内存和性能都差 | **易**：DOM + SVG 已被原型验证；HTML 嵌入就是同一个 WebView 中的 iframe | 易 | 易 |
| 代码编辑器 | 中：NSTextView 能做，但多光标、语言支持、查找替换要自研 | **易**：CodeMirror 6 | 易 | 易 |
| 包体积 / 内存 | 最小 | **小**：WebKit 是系统自带的，前端包约 1–2 MB | 小 | 大（约 150 MB+） |
| 文件权限、书签、FSEvents、Quick Look、拖放 | 原生 | **原生** | 需要通过 Rust 插件实现 | 需要通过 Node 实现 |
| 原型到实现的距离 | 远 | **近**：原型中的画布、卡片和图解代码可以直接作为 Web 侧的参考实现 | 近 | 近 |
| 风险 | 画布工期不可控 | 桥接协议与状态一致性（见 §6） | 迁移成本高 | 体积大、原生质感差 |

选 B 的理由：v7 的难点在画布和编辑器，这两块是 Web 技术的强项；而文库的浏览和管理（画廊、目录树、拖放、授权）是原生的强项，现有代码也已经覆盖了一部分。B 方案把每一块都交给最擅长的技术。

## 3. 总体架构

```text
┌────────────────────────── King.app (Swift 6.2, macOS 26) ──────────────────────────┐
│ App 层：KingApp · WindowController · Commands（菜单 / 快捷键）· Settings 窗口         │
├──────────────────────────────── UI（SwiftUI + AppKit） ─────────────────────────────┤
│ Toolbar · Sidebar(NSOutlineView) · GalleryView(LazyVGrid / NSCollectionView)        │
│ InspectorView · ProjectView(大纲 NSOutlineView + 预览) · FindBar · QuickOpen · Dialogs │
│ Viewers：ImageView · PDFView(PDFKit) · WebPreview(WKWebView)                        │
│ WebSurface（WKWebView 宿主，复用池）──► king-web.js：mdEditor / codeEditor / board     │
├──────────────────────────────── Domain / Services ──────────────────────────────────┤
│ LibraryStore · ProjectStore · FileIdentityService · MetadataStore(meta.json)        │
│ FileService（读写、编码、原子保存、回收站）· WatchService(FSEvents)                     │
│ ThumbnailService · SearchIndex · BoardStore(.kcanvas/.kflow) · ReferenceIndex       │
│ SessionStore · DraftStore · ThemeService(令牌) · MigrationService(v6→v7)             │
├──────────────────────────────── KingCore（纯逻辑，可单测） ─────────────────────────────┤
│ 文件类型、编码、Markdown 解析和大纲、JSON 格式化、命名与冲突、排序、Board schema、迁移      │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

### 3.1 Swift 包结构（在现有 Package.swift 上扩展）

| Target | 来源 | 内容 |
| --- | --- | --- |
| `KingCore` | 由 `FileOneCore` 改名并扩展 | 纯 Swift 逻辑：FileKind、TextCodec、Markdown 大纲、JSON 格式化、FileNaming、排序、`BoardDocument` Codable 模型与迁移、主题令牌模型 |
| `KingServices` | 新增，从 `FileOne/Model` 和 `Services` 中拆出 | 上表中的 Domain / Services 层，`@MainActor @Observable` 的 Store，以及 actor 形式的后台服务 |
| `King` | 由 `FileOne` 改名 | App 与 UI |
| `KingCoreTests`、`KingServicesTests` | 扩展现有测试 | 身份找回、meta 合并、画板迁移、命名冲突、迁移 |

> v6 的 `Workspace`（标签、统一打开流程、保存冲突）拆分为：`NavigationStack`（导航与快照）、`DocumentSessionStore`（文件会话与草稿）、`FileService`。`TabBarView`、`TabLayout`、`FilesPanel` 下线。

### 3.2 Web 包结构（由 `editor/` 扩展为 `web/`）

```text
web/
├── package.json            # esbuild 打包，产物提交到 Resources/Web（沿用 v6「Swift 构建无需 npm」的约定）
├── src/
│   ├── bridge/             # 消息协议的类型定义（由 schema 生成）、request/response、事件总线
│   ├── tokens/             # 主题令牌 → CSS 变量（与 Swift 共用同一个 tokens.json）
│   ├── md-editor/          # Milkdown Crepe（迁移现有 editor/src）
│   ├── code-editor/        # CodeMirror 6：语言包（md/html/css/js/ts/json/yaml）、查找替换、HTML 分栏预览
│   ├── board/              # 画布引擎
│   │   ├── engine/         # 相机、命中测试、选择、拖拽、吸附、撤销栈（命令模式）
│   │   ├── nodes/          # frame/idea/text/sticky/card/html/shape
│   │   ├── diagrams/       # mind（布局：d3-hierarchy）、flow（布局：elkjs 或 dagre）、seq（自研 SVG）
│   │   ├── card/           # 文件卡片渲染（与原生画廊卡片使用同一份视觉规范，见 §5）
│   │   └── io/             # Board schema 校验与迁移（与 Swift 侧的 schema 对齐）
│   └── shared/             # 查找高亮、快捷键、i18n
└── test/                   # vitest：布局、schema、命令撤销
```

**第三方依赖选型**

| 用途 | 选择 | 许可证 | 说明 |
| --- | --- | --- | --- |
| Markdown 编辑 | Milkdown Crepe（已在用） | MIT | 保持不变 |
| 代码编辑 | CodeMirror 6 | MIT | 体积小，可按需加载语言包，中文输入法处理成熟 |
| 画布 UI 框架 | **Preact + Signals**（推荐），或者原生 TS + 少量自研 diff | MIT | 节点数量在千级以内，DOM / SVG 足够。Preact 只有约 4 KB，且可以复用原型中的结构 |
| 节点编辑器底座（备选） | React Flow（@xyflow） | MIT | 平移缩放、选择、连线都是现成的，自定义节点方便。代价是引入 React（约 45 KB），且分组和区块需要适配。建议在 P3 的 spike 中与自研方案对比后再定 |
| 思维导图布局 | d3-hierarchy | ISC | tree / cluster 布局 |
| 流程图自动布局 | elkjs（可选 dagre） | EPL-2.0 / MIT | 分层布局与正交走线。注意 EPL 的许可要求；只作为打包依赖使用、不修改源码时风险较低 |
| 时序图 | 自研 SVG | — | 规则简单，原型已经实现 |

**不建议**：tldraw（生产环境需要商业许可证）、Excalidraw（手绘风格与产品气质不符，深度定制成本高）。

## 4. 原生与 Web 的边界

| 能力 | 归属 | 理由 |
| --- | --- | --- |
| 卡片画廊 | 原生 | 需要大量卡片的虚拟化滚动、原生拖放（从 Finder 拖入、拖到侧栏）、Quick Look、右键菜单、辅助功能 |
| 画板中的卡片 | Web | 画布中的节点必须在同一个渲染树里，才能支持缩放、连线和命中测试 |
| 卡片缩略图图像 | 原生生成，两侧共用 | ThumbnailService 生成 PNG（缓存在 Caches 中）。画廊直接显示；画板通过 `king-asset://thumb/<id>` 这种自定义 URL scheme 读取 |
| Markdown 阅读 | Web（与编辑共用一个 WebView） | v6 已经如此，渲染与编辑保持一致 |
| 代码阅读与编辑 | Web（CodeMirror 只读或可编辑模式） | 高亮和查找能力统一 |
| PDF / 图片 | 原生（PDFKit / NSImageView） | 系统能力最好 |
| HTML 预览 | 原生 WKWebView（独立实例，`file://` 只读访问所在目录） | 安全隔离 |
| 画板中的 HTML 嵌入 | Web 中的 iframe（`sandbox="allow-scripts"`，通过 `king-asset://file/<id>` 加载） | 不为每个嵌入开一个 WKWebView |
| 查找条 UI | 原生 | 在所有上下文中保持一致；具体执行交给各视图（Web 侧实现 `find(query, index)`） |
| 全屏浮动按钮、缩放胶囊 | 原生覆盖在 WebView 之上 | 位置和样式统一 |

**WebView 复用**：维护一个 `WebSurfacePool`，常驻 2 个实例（编辑器、画板），按需加载对应模块；切换文档时复用实例、替换内容，避免冷启动白屏。

## 5. 卡片视觉的一致性

「同一张卡片」原则要求原生画廊卡片和 Web 画板卡片看起来一致：

1. 卡片的视觉规范以 [02 §3](02-library.md) 为准，具体尺寸、圆角、字号、颜色都使用**设计令牌**。
2. `tokens.json`（主题色板、卡片强调色、圆角、间距、字号）是唯一来源。构建时生成两份产物：Swift 的 `DesignTokens.swift` 和 Web 的 `tokens.css`。
3. 缩略图内容（Markdown 标题和摘要、代码片段、图片、PDF 首页）由原生的 ThumbnailService 统一产出，结果为「图像 + 结构化摘要 JSON」，两侧使用同一份数据。
4. 卡片外框（圆角、描边、阴影、元信息行、置顶标记）由两侧各自实现，并用截图测试对齐（P2 验收）。

## 6. 桥接协议

- 传输：`WKScriptMessageHandlerWithReply` 处理 Web → 原生（支持 async/await 回复）；`callAsyncJavaScript` 处理原生 → Web。所有消息都带版本号 `v`。
- 消息定义集中写在 `bridge/schema.ts` 中，通过脚本生成 Swift 的 `Codable` 类型，保证两侧一致。

| 方向 | 消息 | 说明 |
| --- | --- | --- |
| 原生 → Web | `doc.load {id, kind, text, readOnly, theme, zoom}` | 载入文档或画板 |
| | `theme.set {tokens, dark}` | 切换主题 |
| | `find.run {q, index}` → `{count, index}` | 查找 |
| | `board.refUpdated {fileId, card}` | 被引用文件更新 |
| | `board.insertRefs {refs, at}` | 从引入面板或对话框插入引用 |
| Web → 原生 | `doc.changed {id, text, cursor}` | 编辑内容变化（防抖），原生写入草稿 |
| | `doc.save {id, text}` → `{ok, error}` | 保存（原生负责编码和原子写入） |
| | `board.changed {id, patch}` | 画布操作的增量补丁，原生 1 s 后写盘 |
| | `nav.open {ref, from:{camera, selection}}` | 打开引用文件，并附带返回快照 |
| | `asset.resolve {ref}` → `{url, card}` | 解析引用，得到卡片数据 |
| | `files.list {scope, query}` → `[file]` | 引入面板的文件列表 |
| | `ui.state {canUndo, selection, outline}` | 驱动检查器和工具栏状态 |

- 一致性规则：原生是磁盘状态的唯一写入方。Web 每次加载文档时拿到 `rev`；保存时回传 `rev`，原生比较磁盘版本，不一致时走冲突流程（[04 §5](04-documents.md)）。
- 安全：WebView 禁止任意网络访问（HTML 预览和网页嵌入除外，并且它们运行在受限的 iframe 或独立实例中）；本地资源只能通过自定义 scheme 按 ID 访问，不暴露任意路径。

## 7. 关键原生实现要点

| 主题 | 方案 |
| --- | --- |
| 画廊性能 | SwiftUI `LazyVGrid` 先行；如果遇到 1 万张以上卡片或复杂拖放的瓶颈，改用 `NSCollectionView`（通过 NSViewRepresentable 包装）。卡片视图做 Equatable 剪枝；缩略图异步加载，使用 LRU 缓存 |
| 文件夹卡片动效 | SwiftUI 的 rotation3DEffect 与 offset 组合；悬停动画 0.28 s |
| 目录树 / 项目大纲 | NSOutlineView（数据懒加载，支持大目录）；聚焦当前文件使用 `scrollRowToVisible` + 自定义高亮动画 |
| 拖放 | `NSItemProvider` / `Transferable`；区分内部拖拽（移动或复制）与外部文件拖入（导入）；拖到 WebView 时由原生拦截，再把落点转换成画布坐标交给 Web |
| 监听 | FSEvents（文库和各个项目分别注册）+ 防抖合并；变化交给身份服务和各 Store |
| 授权 | 文库与项目都使用安全作用域书签（可读写）；沙盒中声明 `com.apple.security.files.user-selected.read-write` 与 bookmarks.app-scope |
| 缩略图 | QuickLookThumbnailing 处理图片和 PDF；HTML 使用离屏 WKWebView 截图；Markdown 和代码由自研渲染器生成摘要；画板读取文件中嵌入的 preview，或由画布引擎导出 |
| 主题 | `ThemeService` 读取令牌，以 Environment 方式注入 SwiftUI，并通过 `theme.set` 推送给 Web |

## 8. 迁移路径（从 v6 代码出发）

1. **重构**：拆分 `Workspace`；把 target 改名为 `King*`；把 `editor/` 迁移到 `web/`，引入桥接 schema。
2. **外壳**：单行工具栏、左栏、检查器、导航栈（复用 v6 的 LinkHistory 思路）。
3. **文库**：身份服务、元数据、画廊与卡片、缩略图服务。
4. **编辑统一**：CodeMirror 接入，并与 Milkdown 共用 WebSurface。v6 的 `CodeTextView`（NSTextView）保留为降级路径，之后下线。
5. **项目视图**：重写 v6 的 Files 树，作为项目大纲。
6. **画布**：先做 Web 侧的引擎 spike（自研 Preact 方案与 React Flow 二选一，用 500 个节点做性能验证），再接入数据和桥接。
7. **图解**：依次接入思维导图、流程图、时序图。

## 9. 构建与质量

- 构建：`scripts/bundle.sh` 增加 `web` 构建步骤（可选，产物已提交）；CI 中检查 `Resources/Web` 的产物与源码一致。
- 测试：KingCore 和 KingServices 用 XCTest 做单测；Web 侧用 vitest 测布局、schema 和撤销栈；画廊与画板卡片做截图对比测试；P1 起提供 1 万个文件的大目录基准测试。
- 性能目标：冷启动到画廊可交互 < 800 ms；打开 Markdown（WebView 已预热）< 150 ms；500 个节点的画板平移保持 60 fps。
- 辅助功能：原生部分完整支持 VoiceOver 标签和键盘导航；画板节点提供 ARIA role 和标签，并保证键盘可达（**扩展**）。
