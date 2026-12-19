# King v7 设计稿（r3）

**目录是空间，文档是卡片，画板是思考的桌面。**

- 交互原型：用浏览器打开 [index.html](index.html)。顶部场景按钮可快速切换各个状态，右上「设计说明」汇总本轮调整。

## 本轮调整（r2）

| # | 需求 | 落地方式 |
| --- | --- | --- |
| 1 | 左下角：回收站、设置、深浅色 | 左栏底部一行图标：回收站（数量角标）· 深浅色切换 · 设置；去掉文库路径文案。设置包含通用、外观与主题、文库、项目、阅读与编辑、画板、快捷键、关于 |
| 2 | 移除右上角搜索 | ⌘F 按上下文查找：文档内高亮并定位（↩ / ⇧↩ 切换）；画板中定位节点和导图主题；目录中筛选卡片；项目中筛选文件。⌘K「快速打开」保留在左栏 |
| 3、4 | 全屏 | 窗口级全屏，只显示正文区：隐藏工具栏、左栏和检查器，右上角保留半透明按钮组（查找 / 大纲 / 编辑 / 退出），按 esc 退出。适用于文档和画板 |
| 5 | 多套主题色 | 8 套主题：纸墨、雾蓝、苔原、暮紫、陶土、樱粉、深海、石墨，每套都有浅色和深色两个版本 |
| 6 | 文库位置 | 默认 `~/Documents/King`。设置 → 文库 → 更改…，可以选择「移动现有文库」，并同步更新画板引用和最近记录 |
| 6' | 项目 | 原「外部项目」。正文区分为左右两栏：左侧目录大纲，右侧预览。只读浏览，可单选或多选后「复制到文库」（可保持目录结构）或「引用到画板」 |
| 7 | 拖入文件 | Finder 文件可拖到画廊、文件夹卡片或左栏任意目录完成导入；拖到画板时，文件复制到画板同目录的「附件」中并建立引用 |
| 8 | 无限画板 | 分组表示一条思路分支（类似 Figma 的 Section），从核心想法连出多条分支；可引用 md、txt、json、pdf 和图片，HTML 以可交互的网页嵌入；支持连线、连线标签、图层面板和分组导航；拖动分组时组内节点一起移动 |
| 9 | 图解画板 | 思维导图、流程图、时序图作为「图解区块」放在同一张画布上，可以互相连线，也能嵌入文件卡片。导图可在向右、向下、大纲三种形态间切换，支持 Tab / ↩ / ⌫ 编辑 |

## r3 补充

- 项目目录大纲工具：**聚焦当前文件**（⌥⌘L）· 全部折叠 · 全部展开 · **收起目录大纲**（⌥⌘0）。
- 项目文件可编辑：md、html、css、js、json、txt 的编辑入口、取消 / 完成按钮和草稿规则都与文库一致；HTML 为源码与实时预览并排；目录结构仍只读。
- 完整需求见 [spec/v7](../../spec/v7/README.md)。

## 项目 Git（r4 · 待评审）

分支切换与变更差异的设计稿单独放在 [git/](git/README.md)，需求见 [spec/v7/12-git.md](../../spec/v7/12-git.md)。

## 本地 AI 助手（r3 · 待评审）

默认隐藏输入框、右上角炫酷 `✦ AI` 入口、底部极简输入框、1/3 展开输出面板与内部差异查看的设计稿见 [ai/](ai/README.md)，需求见 [spec/v7/13-ai.md](../../spec/v7/13-ai.md)。

随处可用的 AI、后台任务与左栏 Agents 的设计稿见 [agents/](agents/README.md)，需求见 [spec/v7/14-agents.md](../../spec/v7/14-agents.md)。

## 无限画板 · 画笔（r1）

[打开 H5](brush/index.html) · [试用说明与截图](brush/README.md) · [需求与验收](../../spec/v7/16-canvas-brush.md)

## 截图

| 稿 | 内容 |
| --- | --- |
| [01-gallery](01-gallery.png) | 卡片画廊；左栏底部：回收站 / 外观 / 设置 |
| [02-document](02-document.png) | 文档阅读，右栏为大纲 |
| [03-find](03-find.png) | ⌘F 文档内查找，高亮并定位 |
| [04-fullscreen](04-fullscreen.png) | 全屏阅读：只有正文、右上按钮组和浮动大纲 |
| [05-canvas](05-canvas.png) | 无限画板：核心想法 → 分支分组，引用多种文件，右栏为图层 |
| [06-canvas-import](06-canvas-import.png) | 画板「引入文件」面板（文库 / 项目），项目文件带来源标记 |
| [07-canvas-fullscreen](07-canvas-fullscreen.png) | 画板全屏 |
| [08-diagram](08-diagram.png) | 图解画板：思维导图 + 流程图 + 时序图 + 便签 + 文件卡片 |
| [09-project](09-project.png) | 项目：目录大纲 + 预览，多选后批量复制或引用 |
| [10-drop-import](10-drop-import.png) | 从 Finder 拖入文件 |
| [11-settings-theme](11-settings-theme.png) | 设置 · 外观与主题 |
| [12-settings-library](12-settings-library.png) | 设置 · 更改文库位置 |
| [13-trash](13-trash.png) | 回收站 |
| [14-theme-dusk-dark](14-theme-dusk-dark.png) | 主题示例：暮紫 · 深色 |
| [15-theme-moss](15-theme-moss.png) | 主题示例：苔原 · 浅色（图解画板） |
| [16-project-edit](16-project-edit.png) | 项目文件编辑：HTML 源码与实时预览并排，编辑控件与文库一致（顶栏 取消 / 完成） |
| [17-project-collapsed](17-project-collapsed.png) | 收起目录大纲，预览区标题栏左侧出现展开按钮 |
| [18-project-locate](18-project-locate.png) | 聚焦当前文件：展开祖先目录、滚动到可见并高亮 |

重新生成截图：

```bash
CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CH" --headless=new --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,1000 \
  --virtual-time-budget=2500 --screenshot=01-gallery.png "file://$PWD/index.html?shot=gallery"
# shot：gallery doc find fullscreen canvas canvas-drawer canvas-full diagram project project-edit project-collapsed project-locate drop settings settings-lib trash
# 附加参数：&theme=paper|mist|moss|dusk|terra|sakura|ocean|graphite  &dark=1  &scroll=520
```
