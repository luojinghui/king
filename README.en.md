# <img src="Resources/AppIcon-1024.png" width="44" alt="" align="absmiddle"> King

[简体中文](README.md) · English · macOS 26+ · [MIT](LICENSE)

**Organize local files, write Markdown, and bring documents from different folders together on an infinite canvas for Mac.**

![King gallery design with a folder sidebar and previews of documents and images](design/v7/01-gallery.png)

| Dusk theme in dark mode | Files and notes on an infinite canvas |
| --- | --- |
| [![Dark theme design](design/v7/14-theme-dusk-dark.png)](design/v7/14-theme-dusk-dark.png) | [![Infinite canvas design](design/v7/05-canvas.png)](design/v7/05-canvas.png) |

*These are design previews. Explore the [document outline](design/v7/02-document.png) and [Git diff viewer](design/v7/git/01-changes.png). The app interface is primarily in Chinese.*

## From research to a first draft

- **Find a file.** Press `⌘K` to search by file name, path, or Markdown heading. Even a chapter title can lead you back to a document.
- **Read and write.** Switch between gallery and list views to preview images and PDFs. Hide the sidebars for full-screen writing. All eight themes come in light and dark modes.
- **Connect ideas.** Link project files and screenshots on a canvas. Add sticky notes, draw connections, or sketch a flowchart. Double-click a card to open the original file right where it lives.
- **Review changes.** Fold unchanged sections in the Git diff viewer and step through edits one at a time.

Under Settings → AI, choose a local CLI or configure an OpenAI-compatible Chat Completions API. Enter the base URL (such as `https://api.openai.com/v1`), model ID and API key. You can test the connection before saving. King stores the configuration in macOS Keychain.

Press `⌘J` to open the assistant and switch providers. API mode sends your message, recent chat history and explicit attachments. Use `@` to include a text file. King leaves the current document out by default. Local CLIs can also edit files and run commands.

## Browsing and search performance

King updates its search index in the background and reuses thumbnails for unchanged files when you revisit a folder.

In a local [Quick Open benchmark](Tests/KingServicesTests/QuickOpenIndexTests.swift#L49), searches across **10,000 indexed sample entries** averaged **about 1 ms per query**. This excludes initial indexing and screen updates. Results vary by device and file collection.

<details>
<summary>Build from source on macOS 26 or later</summary>

Install the Xcode Command Line Tools with Swift 6.2 or later, then run these commands in Terminal. The packaging script increments the patch version.

```bash
git clone https://github.com/luojinghui/king.git
cd king
scripts/bundle.sh
open build/King.app
```

</details>

## MIT License

The [MIT License](LICENSE) lets you use, modify, and distribute King free of charge, including in commercial projects. Keep the copyright and permission notices in all copies or substantial portions of the software. King is provided as is, without warranty.
