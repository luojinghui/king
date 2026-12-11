# FileOne

原生 macOS 本地文件工作台（SwiftUI + AppKit + WebKit）。需求见 [spec](spec/README.md)，设计稿见 [design](design/)。

## 环境

- macOS 26+，Swift 6.2+（Command Line Tools 即可，无需 Xcode）
- 依赖：[swift-markdown](https://github.com/swiftlang/swift-markdown)（首次构建需联网拉取）

## 构建与运行

```bash
scripts/bundle.sh            # release 构建并打包为 build/FileOne.app（ad-hoc 签名）
scripts/bundle.sh debug      # debug 构建
open build/FileOne.app
scripts/test.sh              # 运行 FileOneCore 单元测试
```

装了 Xcode 后也可以直接用 Xcode 打开 `Package.swift`。

## 结构

| 目录 | 内容 |
| --- | --- |
| `Sources/FileOneCore` | 与界面无关的逻辑：文件类型、编解码、Markdown 渲染与大纲、JSON 格式化、语法高亮、链接历史、标签溢出、命名 |
| `Sources/FileOne/Model` | 工作区（标签、统一打开流程、历史、保存/冲突、文件操作）、文档会话、Files 树、项目与 Recents 持久化、设置 |
| `Sources/FileOne/Views` | 工作区布局、标签栏、路径栏、左栏、Files、大纲、查看器与编辑器、新建弹窗、设置 |
| `Sources/FileOne/App` | 应用入口、菜单命令、窗口外观与关闭处理 |

数据位置：设置存于 `UserDefaults`（`com.xylink.fileone`），项目、Recents 和会话存于 `~/Library/Application Support/FileOne/`。
