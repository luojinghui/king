# <img src="Resources/AppIcon-1024.png" width="44" alt="" align="absmiddle"> King

简体中文 · [English](README.en.md) · macOS 26+ · [MIT](LICENSE)

**在 Mac 上整理本地文件、写 Markdown，把分散在不同文件夹里的资料放到同一张无限画板上。**

![King 卡片视图设计稿，左侧是文件夹，中央展示文档和图片预览](design/v7/01-gallery.png)

| 暮紫主题 · 深色模式 | 无限画板 · 文件与便签 |
| --- | --- |
| [![深色主题设计稿](design/v7/14-theme-dusk-dark.png)](design/v7/14-theme-dusk-dark.png) | [![无限画板设计稿](design/v7/05-canvas.png)](design/v7/05-canvas.png) |

*以上为界面设计稿。还可以查看 [文档大纲](design/v7/02-document.png) 和 [Git 差异视图](design/v7/git/01-changes.png)。*

## 从找资料到写方案

- **找文件**　按 `⌘K` 搜索文件名、路径或 Markdown 标题。即使只记得章节名，也能找到那篇文档。
- **读写文档**　在卡片和列表之间切换，预览图片和 PDF。写作时可全屏隐藏侧栏，8 套主题都支持浅色和深色。
- **串联想法**　把项目文档和截图引用到画板上，用便签、连线和流程图梳理思路。双击卡片打开原文件，无需复制或移动。
- **审阅改动**　在 Git 差异视图中折叠未改动的段落，逐处查看修改。

在「设置 → AI」中选择本机 CLI，或配置兼容 OpenAI Chat Completions 的 API。填写服务地址（如 `https://api.openai.com/v1`）、模型 ID 和 API Key，点击「测试连接」或「保存并使用」。配置保存在 macOS 钥匙串中。

按 `⌘J` 打开助手，在输入框中切换服务。API 模式会发送消息、近期对话和主动添加的附件，用 `@` 引用要发送的文本文件。当前文档不会自动上传。本机 CLI 还可以修改文件和执行命令。

## 浏览与搜索性能

King 在后台更新搜索索引，重新打开文件夹时会复用未变化的缩略图。

本机实测，在 **10,000 条已索引的模拟记录**中搜索，平均每次查询约 **1 毫秒**。[测试](Tests/KingServicesTests/QuickOpenIndexTests.swift#L49)不含首次索引和界面显示时间，实际速度因设备和文件而异。

<details>
<summary>在 macOS 26 或更高版本上从源码运行</summary>

安装包含 Swift 6.2 或更高版本的 Xcode 命令行工具后，在终端运行以下命令。打包脚本会自动递增补丁版本号。

```bash
git clone https://github.com/luojinghui/king.git
cd king
scripts/bundle.sh
open build/King.app
```

</details>

## MIT 许可证

King 采用 [MIT 许可证](LICENSE)。你可以免费使用、修改和分发 King，也可以用于商业项目。分发软件副本或其重要部分时，请保留原版权声明和许可声明。软件按现状提供，不附带任何担保。
