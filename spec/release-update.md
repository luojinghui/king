# King 自动构建与自动升级

> 状态：已实施（Sparkle 2 + GitHub Actions + 自签证书，即原方案的第二阶段）。

## 1. 整体流程

```
1. 在 CHANGELOG.md 的 ## [Unreleased] 下写好本次改动
2. scripts/release.sh             # 默认升次版本号，如 1.0.38 → 1.1.0
   ├─ 把 CHANGELOG 中的 Unreleased 归到 ## [1.1.0] - 日期 下
   ├─ 把 Info.plist 改成 1.1.0
   ├─ 提交 chore(release): v1.1.0，并打 tag v1.1.0
   └─ 确认后 push 分支和 tag
            │
            ▼
GitHub Actions  .github/workflows/release.yml（由 tag v* 或手动 workflow_dispatch 触发，默认 runner 为 macos-26-intel）
  └─ 若 GitHub 托管 Runner 排队超时，也可本机执行 scripts/publish-local.sh v1.1.0（或 scripts/release.sh --local）完成同等双架构构建、签名与发布
   1. 校验 tag 和 Info.plist 的版本一致
   2. 把自签证书导入临时钥匙串
   3. UNIVERSAL=1 scripts/bundle.sh：arm64 和 x86_64 各编一次，再用 lipo 合并，
      嵌入 Sparkle.framework，从内到外签名
   4. 打包：King-x.y.z.zip 给自动更新用；King-x.y.z.dmg 给首次安装用，
      dmg 里带 Applications 快捷方式
   5. 从 CHANGELOG 摘出本版本的说明，生成 appcast.xml（EdDSA 签名，内嵌 Markdown 更新说明）
   6. 创建 GitHub Release，上传 zip、dmg、appcast.xml
            │
            ▼
已安装的 King（Sparkle + 自定义界面 AppUpdater / UpdateBadge）
   SUFeedURL = https://github.com/luojinghui/king/releases/latest/download/appcast.xml
   启动时检查一次，之后每 24 小时检查一次（也可以手动检查）→ 比较 CFBundleVersion
   → 发现新版本后立即在后台下载；侧栏底部、明暗切换按钮左侧出现进度环
   → 校验 EdDSA 并解压后，图标变为高亮箭头，并自动弹出提示（版本号和更新说明）
     「重启并安装」：立即重启升级
     「退出时安装」：图标保留，退出 King 时自动安装
   侧栏隐藏时改用弹窗提示。下载失败时图标变为橙色，点击可重试。
   调试：设置环境变量 KING_CHECK_UPDATES_ON_LAUNCH=1 启动，会立即检查更新，并在 stderr 打印 [KingUpdater] 日志
```

GitHub 会把 `releases/latest/download/<文件名>` 自动跳转到最新正式 Release 里的同名附件，所以不需要 GitHub Pages。tag 里带 `-` 的版本（如 `v1.2.0-beta.1`）会发成 prerelease，不算 latest，普通用户收不到。

## 2. 涉及文件

| 文件 | 作用 |
| --- | --- |
| `Package.swift` | 依赖 Sparkle（≥ 2.6.0）；给可执行文件加 rpath `@executable_path/../Frameworks` |
| `Sources/FileOne/App/AppUpdater.swift` | 用 `SPUUpdater` 加自定义 `SPUUserDriver` 实现 King 自己的更新界面；不是从 `.app` 运行（如 `swift run`）时自动停用 |
| `FileOneApp.swift` | 启动时创建更新器；在 App 菜单里加「检查更新…」 |
| `Sources/FileOne/Views/Sidebar/UpdateBadge.swift` | 侧栏底部的更新图标：显示进度环、就绪或失败状态，点击弹出提示 |
| `SettingsPanes.swift`（`AboutPane`） | 「检查更新」按钮，显示当前更新状态和上次检查时间；「自动检查更新」开关（默认开） |
| `Resources/Info.plist` | `SUFeedURL`、`SUPublicEDKey`、`SUEnableAutomaticChecks`、`SUScheduledCheckInterval` |
| `scripts/bundle.sh` | 支持 `UNIVERSAL=1` 打双架构包；嵌入 Sparkle；从内到外签名；签名身份自动选择 |
| `scripts/release.sh` | 发版：版本校验、CHANGELOG 归档、提交、打 tag、push（加 `--local` 可直接调用本地发布） |
| `scripts/publish-local.sh` | 本地一键双架构构建、签名、打包（zip/dmg）、生成 `appcast.xml` 并上传 GitHub Release（支持 `gh` CLI 或 `GITHUB_TOKEN`，`--dry-run` 仅本地出包） |
| `.github/workflows/release.yml` | CI 构建与发布（默认 `macos-26-intel`，带 SwiftPM 缓存，支持 `workflow_dispatch` 按 tag/runner 手动补发） |
| `CHANGELOG.md` | 更新说明的唯一来源 |

## 3. 签名

- **代码签名**用自签证书「King Self Signed」（有效期 20 年）。每个版本的 designated requirement 都是 `identifier "com.xylink.fileone" and certificate root = H"473b55bc…"`，保持不变，所以升级后钥匙串、文件访问等系统授权不会重新弹窗。本地构建和 CI 构建用的是同一张证书。
- **`bundle.sh` 的签名身份**：优先用环境变量 `SIGN_IDENTITY`；没设置时，钥匙串里有「King Self Signed」就用它，没有就退回 ad-hoc。
- **Hardened runtime** 只在 `SIGN_IDENTITY` 以 `Developer ID` 开头时才开启。自签证书没有 Team ID，开了会触发库校验，导致 Sparkle.framework 加载失败。
- **更新包签名**用 Sparkle 的 EdDSA 密钥，公钥写在 `SUPublicEDKey`。**这把私钥丢了，已安装的用户就再也收不到更新。**
- **首次安装**会被 Gatekeeper 拦截，因为没有经过 Apple 公证：
  - 可以在「系统设置 → 隐私与安全性」里点「仍要打开」；
  - 或者执行 `xattr -dr com.apple.quarantine /Applications/King.app`。
  - 之后通过 Sparkle 安装的更新不会再被拦截。
- **以后换成 Developer ID 加公证时**，只需要改 CI 的证书和 `SIGN_IDENTITY`，再加上 `notarytool` 和 `stapler` 两步。已安装的用户正常收到更新即可，不用重装。

### 密钥存放

| 内容 | 位置 |
| --- | --- |
| Sparkle 私钥 | 登录钥匙串（account `king`）；备份在 `~/.king-release/sparkle_ed25519_private.key` |
| 自签证书 | 登录钥匙串；备份在 `~/.king-release/king-codesign.{p12,p12.password,key,crt}` |
| GitHub Secrets | `SPARKLE_ED_PRIVATE_KEY`、`KING_CODESIGN_P12`（p12 的 base64 编码）、`KING_CODESIGN_P12_PASSWORD` |

**请把 `~/.king-release/` 再备份一份到密码管理器。**

## 4. 版本号

- Sparkle 比较的是 `CFBundleVersion`，只有远端版本**更大**才会提示升级。
- 本地「构建 app」仍然每次把补丁号加 1（1.0.38 → 1.0.39 …）。
- 正式版默认升**次版本号**（`release.sh` 不带参数时为 1.0.x → 1.1.0），这样总能盖过本地的补丁号构建。也可以指定版本号，比如 `scripts/release.sh 2.0.0`。
- 本地构建的版本号比最新正式版高时，不会收到更新，直到发布更高的正式版，属于正常现象。

## 5. 首次配置（只需做一次）

1. 打开 GitHub 仓库的 **Settings → Secrets and variables → Actions → New repository secret**，添加：
   - `SPARKLE_ED_PRIVATE_KEY`：填 `~/.king-release/sparkle_ed25519_private.key` 的内容
   - `KING_CODESIGN_P12`：填 `~/.king-release/king-codesign.p12.base64` 的内容
   - `KING_CODESIGN_P12_PASSWORD`：填 `~/.king-release/king-codesign.p12.password` 的内容
2. 确认仓库的 **Settings → Actions → General → Workflow permissions** 允许读写，或者至少不阻止 workflow 里声明的 `contents: write`。

## 6. 验收

1. 发布 `v1.1.0`，确认 Actions 成功，Release 里有 zip、dmg、appcast.xml。浏览器打开 `releases/latest/download/appcast.xml`，能看到 1.1.0。
2. 安装 1.1.0 的 dmg，`codesign -dr - /Applications/King.app` 的输出应包含 `certificate root = H"473b55bc…"`。
3. 在 CHANGELOG 里写点改动，发布 `v1.2.0`。在 King 里「检查更新…」，应弹出 1.2.0 和更新说明，确认后自动重启到 1.2.0。
4. 断网时检查更新，应提示失败，App 不崩溃。

## 7. 本地已验证

- 双架构构建：`UNIVERSAL=1 scripts/bundle.sh` 产出 `x86_64 arm64`，用 Command Line Tools 就能构建，不需要 Xcode。
- 自签名正确，`codesign --verify --deep --strict` 通过；运行时能从 `Contents/Frameworks` 加载 Sparkle。
- `generate_appcast` 能生成带 `sparkle:edSignature` 的条目，内嵌 `sparkle:format="markdown"` 的更新说明。
- `release.sh`：版本号不大于当前版本时拒绝；`## [Unreleased]` 为空时拒绝；CHANGELOG 归档、提交、打 tag 都正常。
