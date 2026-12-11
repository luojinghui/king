# FileOne 产品与实现规格

FileOne 是面向个人使用的原生 macOS 本地文件工作台。核心流程是在 Finder、项目目录、路径菜单或最近记录中打开文件，在多个标签之间切换，查看内容，按需编辑并保存到原文件。

当前实现基线为 v6，任务均待开发。开工顺序和验收清单见[实施计划](09-delivery/README.md)。

## 界面参考

| 原型 | 涵盖内容 |
| --- | --- |
| [默认窗口 v6](../design/fileone-workspace-v6.png) | 紧凑标签、后退与前进、右下角缩放、Files 默认收起 |
| [Files 展开 v6](../design/fileone-files-expanded-v6.png) | HTML 预览、置顶文件树与折叠图标 |
| [标签溢出 v6](../design/fileone-tab-overflow-v6.png) | 下拉菜单密度和顺序。Files 置顶位置以展开稿为准 |
| [窄窗口 v6](../design/fileone-narrow-v6.png) | 左栏与 Files 收起、导航及窄窗口布局 |
| [全屏阅读 v6](../design/fileone-full-screen-v6.png) | 纯图标退出、可选大纲、右下角缩放 |
| [新建与 JSON v6](../design/fileone-new-file-v6.png) | 新建文件名和扩展名、JSON 格式化查看 |

规格定义界面行为。原型用于参考布局和视觉，图标含义以对应模块的规格为准。

## v6 开发对照

| 功能 | 约定 | 任务 |
| --- | --- | --- |
| 正文缩放 | 窗口和全屏均固定在正文视口右下角，默认 100%，双指缩放 80%–150%，点比例重置 | [ZOOM-01、ZOOM-02](06-reading-zoom/README.md) |
| Files 显示 | 默认收起，顶部普通文件夹切换。展开后标题与面包屑平行，标题、筛选固定 | [WS-02](01-workspace/README.md)、[NAV-03](02-file-navigation/README.md) |
| 文件树全部折叠 | 标题旁的带减号文件夹只折叠子目录，根目录和直接条目保留 | [NAV-03](02-file-navigation/README.md) |
| 紧凑标签 | 标签高 24 pt、间距 3 pt。悬停或键盘聚焦时显示关闭按钮，溢出按打开顺序排列 | [TAB-02](03-tabs/README.md) |
| 本地链接导航 | 标签左边固定后退与前进，恢复文件和锚点或滚动位置 | [TAB-04](03-tabs/README.md) |
| 可调宽左栏 | 拖拽竖向分隔线，最小 180 pt。窄窗默认收起，空间恢复时还原先前宽度 | [WS-04](01-workspace/README.md) |

## 功能模块

| 模块 | 功能介绍 |
| --- | --- |
| [01 工作区与工具栏](01-workspace/README.md) | 窗口分区、工具栏顺序、窄窗口、空状态和布局恢复 |
| [02 项目、最近文件和 Files](02-file-navigation/README.md) | 目录授权、历史记录、置顶文件树、路径与 Finder |
| [03 文件标签](03-tabs/README.md) | 标签去重、打开顺序、悬停关闭、溢出、草稿和链接历史 |
| [04 文件查看与编辑](04-content/README.md) | Markdown、HTML、JSON、JS、TXT、图片及未来查看器 |
| [05 Markdown 大纲](05-outline/README.md) | 标题层级、滚动定位、章节高亮和独立显示 |
| [06 缩放与全屏阅读](06-reading-zoom/README.md) | 双指捏合、80%–150%、点击恢复和全屏 |
| [07 文件操作](07-file-operations/README.md) | 新建、命名、重命名、废纸篓和外部修改 |
| [08 设置与持久化](08-settings/README.md) | 外观、默认新建目录、会话恢复与授权 |
| [09 实施计划与整体验收](09-delivery/README.md) | 任务顺序、依赖、集成场景和验收边界 |

## 实现基础

- 使用 SwiftUI 作为应用外壳，将 AppKit 的窗口、文件面板和文本编辑器接入需要原生能力的位置。
- 查看和编辑共用标签里的文档会话。标签保存文件身份、模式、草稿、定位及缩放。文件导航负责项目、历史和当前浏览位置。
- 以文件服务统一处理打开、保存、重命名和废纸篓操作。通过同一条打开流程接入文件树、最近记录、路径菜单和系统打开事件。
- 产品偏好写入设置存储。文件授权、打开顺序和会话恢复信息由单独的持久化层管理。
