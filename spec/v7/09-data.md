# 09 数据、文件格式与持久化

## 1. 存储位置

| 数据 | 位置 | 随文库同步 |
| --- | --- | --- |
| 用户文件 | 文库目录、项目目录 | — |
| 文库元数据（置顶、颜色、封面、标签、描述、手动顺序、emoji） | `<文库>/.king/meta.json` | ✓ |
| 文库回收站 | `<文库>/.king/trash/`（保留原相对路径）+ `trash.json`（删除时间、原路径） | ✓ |
| 文件身份索引 | `<文库>/.king/ids.json` | ✓ |
| 画板文件 | 文库或项目中的 `.kcanvas` / `.kflow` | ✓ |
| 项目列表、项目书签、项目元数据 | `~/Library/Application Support/King/projects.json` | ✗ |
| 会话（窗口、导航历史、相机、草稿索引） | `~/Library/Application Support/King/session.json` | ✗ |
| 编辑草稿 | `~/Library/Application Support/King/drafts/<文件ID>.draft` | ✗ |
| 最近记录 | `~/Library/Application Support/King/recents.json` | ✗ |
| 偏好设置 | UserDefaults | ✗ |
| 缩略图与快速打开索引 | `~/Library/Caches/King/` | ✗（可重建） |

> 沿用 v6 的 `Library`、`FileReference` 书签机制。v6 存放在 `Application Support/FileOne/` 中的数据，在首次启动 v7 时迁移到 `King/`，项目条目一并迁移（见 §7）。

## 2. 文件身份

元数据、引用和最近记录都需要一个在改名或移动之后仍然有效的文件身份。

- **文库文件**：每个文件分配一个 UUID，作为主键。`ids.json` 维护 `UUID → 相对路径` 的映射，并附带用于找回的指纹：`fileResourceIdentifier`、大小、修改时间、内容前 4 KB 的哈希。
  - 应用内的改名和移动：同步更新映射。
  - 外部改动（FSEvents）：路径失效时，先在同一卷内用 `fileResourceIdentifier` 匹配，再用指纹匹配；都匹配不上时标记为缺失。
  - 同时尝试把 UUID 写入扩展属性 `com.king.id` 作为辅助线索（同步服务可能会丢弃扩展属性，因此不能依赖它）。
- **项目文件**：身份 = 项目 ID + 相对路径，并附带安全作用域书签。项目文件不写入任何扩展属性。
- **外部单独打开的文件**：沿用 v6 的 `FileReference`（路径 + 书签）。

## 3. meta.json

```json
{
  "version": 1,
  "items": {
    "6F1C…": { "pinned": true, "color": "blue", "cover": "art:dusk", "tags": ["v7", "方案"], "emoji": null },
    "A93B…": { "color": "amber", "desc": "v7 改造：文库、卡片画廊与画板", "sort": "m", "order": ["…UUID…"] }
  }
}
```

- 键为文件 UUID。`cover` 取值为 `art:<预设>`、`file:<UUID>`（文库中的图片）或 `first-image`。
- 写入方式：先写临时文件再原子替换；更新时合并，做到每个字段的「后写者胜出」；如果检测到同步服务产生的冲突副本（如 `meta 2.json`），就按字段合并后删除副本。

## 4. 画板文件格式

`.kcanvas` 和 `.kflow` 都是 UTF-8 JSON，使用同一个 schema，只是 `kind` 不同：

```json
{
  "format": "king.board",
  "version": 1,
  "kind": "canvas",
  "camera": { "x": 60, "y": 80, "z": 0.8 },
  "nodes": [
    { "id": "fA", "k": "frame",  "x": 360, "y": 0, "w": 820, "h": 330, "title": "分支 A · 文库与画廊", "color": "blue" },
    { "id": "i1", "k": "idea",   "x": 0, "y": 330, "t": "文档即卡片", "sub": "King v7 核心想法" },
    { "id": "c1", "k": "card",   "x": 390, "y": 40, "ref": { "scope": "library", "id": "6F1C…", "path": "产品设计/2026/v7 改造方案.md" } },
    { "id": "c6", "k": "card",   "x": 1540, "y": 455, "ref": { "scope": "project", "project": "P-xy-web", "path": "docs/设计规范.md" } },
    { "id": "h1", "k": "html",   "x": 390, "y": 450, "w": 380, "h": 280, "ref": { "scope": "library", "id": "…", "path": "产品设计/2026/landing.html" } },
    { "id": "s1", "k": "sticky", "x": 900, "y": 60, "t": "目录是空间，\n文档是卡片。", "color": "yellow" },
    { "id": "p1", "k": "ink",    "x": 900, "y": 88, "brush": "pen", "color": "blue", "width": 4, "opacity": 1, "points": [[0, 0], [68, -2], [120, 1]] },
    { "id": "m1", "k": "mind",   "x": 0, "y": 0, "title": "v7 范围", "dir": "right", "color": "blue",
      "tree": { "id": "r", "t": "King v7", "c": [ { "id": "a", "t": "文库", "c": [] } ] } },
    { "id": "f1", "k": "flow",   "x": 600, "y": 0, "title": "拖入文件",
      "flow": { "nodes": [ { "id": "a", "k": "start", "x": 0, "y": 62, "w": 110, "h": 40, "t": "拖入文件" } ],
                "edges": [ ["a", "r", "b", "l", "标签"] ] } },
    { "id": "q1", "k": "seq",    "x": 600, "y": 330, "title": "引用到画板",
      "seq": { "parts": ["用户", "画板"], "msgs": [ [0, 1, "拖入 a.pdf"], [1, 0, "高亮", true] ] } }
  ],
  "edges": [ { "id": "e1", "a": "i1", "b": "fA", "l": "分支 A", "dash": false } ]
}
```

- [画笔](16-canvas-brush.md)的 `ink` 笔迹存在 `nodes` 中。`points` 是相对节点原点的画板坐标，允许负值和单点。
- 引用中的 `path` 是相对路径：文库引用相对于文库根目录，项目引用相对于项目根目录。文库引用以 `id` 为主、`path` 为辅；`path` 用于跨设备打开，以及 `id` 失效时的找回。
- 移动整个文库后，引用无需改写。
- 每次写盘时更新 `camera`（同时记录在会话中，以会话为准）。
- 版本升级：`version` 递增，读取时按顺序执行迁移函数；遇到未知的节点类型时原样保留并跳过渲染。
- **扩展**：`.kcanvas` 中可选嵌入 `preview.png`（base64）作为缩略图，供其他工具和 Quick Look 插件使用。

## 5. 引用关系

- **反向索引**：启动时扫描文库中的画板文件，建立 `文件 ID → [画板, 节点]` 的反向索引，用于检查器中的「被画板引用」列表和改名同步。保存画板时增量更新。
- **改名或移动**：文库内的引用不需要改写（按 `id` 查找），但会刷新 `path` 冗余字段。项目内的改名只能来自外部；外部改名后，按书签和指纹尝试找回，找不到时显示为缺失。
- 删除文件：引用保留，显示「已在回收站」；永久删除后显示「缺失」。

## 6. 会话

- 每个窗口保存：栏位状态与宽度、当前位置、导航栈（最多 50 条），以及每条历史的快照（[01 §6](01-shell.md)）、全屏状态。
- 每个文件保存：缩放比例、滚动锚点、是否处于编辑中、草稿 ID、大纲 / 信息分页。
- 每个画板保存：相机、选中节点。
- 每个项目保存：选中项、展开集合、大纲是否收起、筛选词。
- 启动时：先恢复窗口骨架，再异步解析各个位置；解析失败的位置回退到最近一个存在的祖先位置。

## 7. 从 v6 迁移

| v6 | v7 |
| --- | --- |
| Projects | 项目（保留书签，并升级为可读写授权；无法升级时，进入项目时提示重新授权） |
| Recents | 最近（仅保留文库内的文件；文库外的文件以「外部文件」的身份保留） |
| 打开的标签 | 丢弃。最后一个活动标签作为启动位置 |
| `newFileDirectory`（默认新建目录） | 如果用户改过且位置不是默认值，首次启动时询问「使用 X 作为文库？」 |

## 8. 开发任务

- [ ] **DATA-01** 文件身份服务（UUID、ids.json、指纹找回、扩展属性辅助）。验收：在 Finder 中改名、跨目录移动 100 个文件后，置顶和引用全部保持。
- [ ] **DATA-02** meta.json 读写、原子替换、冲突合并。
- [ ] **DATA-03** 画板 schema、读写、版本迁移。
- [ ] **DATA-04** 引用的反向索引与同步。
- [ ] **DATA-05** 会话保存与恢复。
- [x] **DATA-06** 缩略图缓存与快速打开索引（可重建）。
- [ ] **DATA-07** v6 → v7 数据迁移。
