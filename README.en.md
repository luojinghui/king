# <img src="Resources/AppIcon-1024.png" width="44" alt="" align="absmiddle"> King

[简体中文](README.md) · English · [MIT License](LICENSE)

**King is a local file workspace for macOS. Write Markdown, review Git changes, and connect files from different projects on an infinite canvas.**

When drafting a technical proposal, you might need a README from a repository, screenshots from a design folder, and a PDF for reference. Put them on one canvas, add sticky notes for open questions, and sketch a sequence diagram. Double-click a file card to open the original. Each file stays in its own folder.

![King canvas design showing documents, sticky notes, a web page, and a PDF organized into connected groups](design/v7/05-canvas.png)

*Canvas design preview · [Gallery](design/v7/01-gallery.png) · [Document reader](design/v7/02-document.png) · [Git diff](design/v7/git/01-changes.png)*

## Features

- **Organize files.** Browse folders as a gallery, pin documents, and color-code cards. Press `⌘K` to search file names and Markdown headings across your space and projects.
- **Read and edit.** Navigate Markdown by heading, edit code and HTML, format JSON, and preview images, PDFs, audio, and video. If another app changes a file while you edit it, King keeps your draft and flags the conflict.
- **Map out ideas.** Group file cards, sticky notes, and checklists on an infinite canvas. Connect them with arrows or draw mind maps, flowcharts, and sequence diagrams.
- **Review changes.** Add an existing folder as a project to browse and edit files in place. In Git repositories, switch branches, review uncommitted changes, and fold unchanged sections of a diff.

## Build and run

Requires **macOS 26 or later** and **Swift 6.2 or later**. The Xcode Command Line Tools are sufficient. The first build needs an internet connection to fetch [swift-markdown](https://github.com/swiftlang/swift-markdown) and its dependencies. The repository includes the compiled web assets, so you can build the app without Node.js.

```bash
git clone https://github.com/luojinghui/king.git
cd king
scripts/bundle.sh
open build/King.app
```

The script creates an ad hoc signed release build by default. It increments the patch version in `Resources/Info.plist` after each successful compile. Use `swift build` for a compile check that leaves the version unchanged.

## Try it with this README

Most of the interface is in Chinese. The steps below include the labels you'll see in the app.

1. Click **＋** next to **空间** (Space) in the sidebar. Choose **无限画板…** (Infinite Canvas) and name it “Project notes”.
2. Press `⇧⌘O` to add a project. Select the `king` folder you just cloned.
3. Right-click `README.en.md` in the project tree. Choose **引用到画板…** (Add Reference to Canvas), select “Project notes”, check **完成后打开画板** (Open when done), and confirm.
4. Add a sticky note next to the card with a feature you want to try. Double-click the card to open this file, then press `⌘[` to return to the canvas.

**Reference or copy?** A reference points to the original file. To edit an independent copy, choose **复制到空间…** (Copy to Space) and work on the copy.

## Where your files live

Your space defaults to `~/Documents/King`. You can change its location in Settings → Space (空间). Your documents remain accessible in Finder and other editors. King saves canvases as JSON files with the `.kcanvas` extension.

Include the hidden `.king/` directory when backing up your space. It contains metadata such as pins, colors, and sort order, along with files in King's trash. Back up any external projects referenced by your canvases separately.

## Optional AI assistant

Install and sign in to a supported command-line tool such as Codex, Grok, or Gemini CLI. Check that King detects it in Settings → AI. Open a document and press `⌘J` to ask about it.

King passes context including the current file path and working directory to the selected tool. The tool may read and modify files, run commands, or send content to a model provider. Check its permissions and data settings before working with sensitive files.

King saves the 10 most recent conversations locally in `~/Library/Application Support/King/ai-history.json`. You can review or clear them in the AI panel's History menu (历史记录).

## Development

King uses SwiftUI and AppKit for the native interface and WebKit for editors, the canvas, and the diff viewer. The Swift package and executable target retain the name `FileOne`. The bundled app is named King.

| Directory | Contents |
| --- | --- |
| [Sources/FileOne](Sources/FileOne/) | App entry point, windows, navigation, and the native-to-web bridge |
| [Sources/FileOneCore](Sources/FileOneCore/) | File types, text encoding, Markdown parsing, and diffs |
| [Sources/KingServices](Sources/KingServices/) | File operations, indexing, canvas storage, Git, and AI integrations |
| [web](web/README.md) | TypeScript sources, web components, and browser debugging instructions |

From the repository root, run `scripts/test.sh` for the Swift tests or `scripts/bundle.sh debug` to package a debug build.

For web changes, we recommend Node.js 24 and npm. From the repository root, run the following commands to check the code, update [Resources/Web](Resources/Web/), and repackage the app.

```bash
cd web
npm ci
npm run typecheck
npm test
npm run build
cd ..
scripts/bundle.sh debug
```

Issues and pull requests are welcome. For bug reports, include your macOS version, steps to reproduce, and the expected behavior. Remove private information from screenshots and sample files before sharing.
