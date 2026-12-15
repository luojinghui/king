# <img src="Resources/AppIcon-1024.png" width="44" alt="" align="absmiddle"> King

简体中文 · [English](README.en.md) · [MIT License](LICENSE)

**King 是一款面向 macOS 的本地文件工作台。你可以写 Markdown、查看 Git 变更，还能把不同项目的文件放到同一张无限画板上。**

写技术方案时，你可以把代码仓库里的 README、设计目录里的截图和一份参考 PDF 放在一起，用便签记下疑问，再画出调用流程。双击卡片就能打开原文件，文件仍保留在各自的目录里。

![King 无限画板设计稿，展示用分组和连线组织的文档、便签、网页与 PDF](design/v7/05-canvas.png)

*无限画板设计稿 · [卡片视图](design/v7/01-gallery.png) · [文档阅读](design/v7/02-document.png) · [Git 差异](design/v7/git/01-changes.png)*

## 主要功能

| 功能 | 用法 |
| --- | --- |
| 文件整理 | 在「空间」里以卡片形式浏览文件，给常用文档置顶或标色。按 `⌘K` 在空间和项目中搜索文件名或 Markdown 标题。 |
| 阅读与编辑 | 通过大纲跳转到 Markdown 章节，编辑代码和 HTML，格式化 JSON，预览图片、PDF 和音视频。编辑期间若其他应用改动了文件，King 会保留草稿并提示冲突。 |
| 无限画板 | 用分组和连线把文件卡片、便签和待办清单组织起来，也可以绘制思维导图、流程图和时序图。 |
| 项目与 Git | 把已有文件夹添加为「项目」，直接浏览和编辑原文件。在 Git 仓库里还可以切换分支、查看未提交的改动，或折叠没有变化的代码。 |

## 从源码运行

需要 **macOS 26 或更高版本**、**Swift 6.2 或更高版本**。安装 Xcode Command Line Tools 即可。首次构建需要联网下载 [swift-markdown](https://github.com/swiftlang/swift-markdown) 等依赖。仓库已包含编译好的 Web 资源，运行应用无需安装 Node.js。

```bash
git clone https://github.com/luojinghui/king.git
cd king
scripts/bundle.sh
open build/King.app
```

打包脚本默认构建 Release 版并进行本地签名（ad hoc）。每次编译成功后，脚本都会递增 `Resources/Info.plist` 中的补丁版本号。只想检查能否编译时，运行 `swift build` 即可。

## 把这份 README 放到画板上

1. 点击左栏「空间」旁的 **＋**，选择「无限画板…」，命名为「项目笔记」。
2. 按 `⇧⌘O` 添加项目，选择刚才克隆的 `king` 文件夹。
3. 在项目目录中右键点击 `README.md`，选择「引用到画板…」，选中「项目笔记」，勾选「完成后打开画板」并确认。
4. 在卡片旁添加一张便签，写下想试的功能。双击 README 卡片打开原文，按 `⌘[` 回到画板。

**引用还是复制？** 选择「引用到画板」会保留与原文件的关联。想单独修改一份文档时，选择「复制到空间…」，再编辑副本。

## 文件存在哪里

「空间」默认位于 `~/Documents/King`，可在「设置 → 空间」中更改。普通文档可以继续用 Finder 或其他编辑器打开。画板以 `.kcanvas` 文件保存，内容为 JSON。

备份空间时，请保留隐藏目录 `.king/`，其中包含置顶、颜色、排序等元数据和 King 回收站中的文件。画板引用的外部项目文件仍需单独备份。

## AI 助手（可选）

安装并登录支持的命令行工具（如 Codex、Grok 或 Gemini CLI），在「设置 → AI」中确认工具已就绪。打开文档后按 `⌘J`，即可针对当前文件提问。

King 会把当前文件路径和工作目录等信息交给所选工具。工具可能读写文件、执行命令，也可能将内容发送给模型服务商。处理敏感资料前，请先确认工具的权限和数据设置。

King 将最近 10 次对话保存在本机的 `~/Library/Application Support/King/ai-history.json`，可在 AI 面板的「历史记录」中查看或清空。

## 参与开发

应用界面使用 SwiftUI 和 AppKit，编辑器、画板和差异视图通过 WebKit 加载。Swift 包和可执行目标沿用 `FileOne` 这个名称，打包后的应用名为 King。

| 目录 | 内容 |
| --- | --- |
| [Sources/FileOne](Sources/FileOne/) | 应用入口、窗口导航、原生界面与 Web 组件之间的通信 |
| [Sources/FileOneCore](Sources/FileOneCore/) | 文件类型、文本编解码、Markdown 解析和差异计算 |
| [Sources/KingServices](Sources/KingServices/) | 文件操作、索引、画板存储、Git 和 AI 工具接入 |
| [web](web/README.md) | TypeScript 源码、Web 组件和浏览器调试说明 |

在仓库根目录运行 `scripts/test.sh` 执行 Swift 测试，运行 `scripts/bundle.sh debug` 打包调试版。

修改 Web 组件时，建议使用 Node.js 24 和 npm。从仓库根目录开始，依次检查类型、运行测试、更新 [Resources/Web](Resources/Web/) 并重新打包应用。

```bash
cd web
npm ci
npm run typecheck
npm test
npm run build
cd ..
scripts/bundle.sh debug
```

欢迎提交 Issue 或 Pull Request。报告问题时请附上 macOS 版本、复现步骤和预期结果。提交截图或示例文件前，请移除私人信息。
