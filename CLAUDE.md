# 项目规则

## 构建 App

当用户说「构建app」「构建 App」「打包 app」等时，按顺序执行以下步骤，全部完成后再汇报：

1. `scripts/bundle.sh` 构建 `build/King.app`（默认 release，会自动递增补丁版本号）。
2. 退出正在运行的 King：`osascript -e 'quit app "King"' 2>/dev/null || true`，必要时 `pkill -x King || true`。
3. 同步到系统应用目录：`rm -rf /Applications/King.app && ditto build/King.app /Applications/King.app`。
4. 打开：`open /Applications/King.app`。

任一步失败就停止，并把错误输出告诉用户。汇报时写明新版本号。

## 发布正式版

当用户说「发版」「发布正式版」「发 release」等时（详见 `spec/release-update.md`）：

1. 确认 `CHANGELOG.md` 的 `## [Unreleased]` 已写好本次改动，没有就先根据提交记录补写并让用户确认。
2. 工作区需干净；执行 `scripts/release.sh [X.Y.Z]`（默认升次版本号），push 前向用户确认。
3. push 后告知 Actions 与 Release 链接；GitHub Actions 自动构建双架构包并发布，已安装的 King 通过 Sparkle 自动收到更新。

改动需要进 CHANGELOG 的功能时，顺手在 `## [Unreleased]` 下补一条。
