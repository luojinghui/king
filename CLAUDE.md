# 项目规则

## 构建 App

当用户说「构建app」「构建 App」「打包 app」等时，按顺序执行以下步骤，全部完成后再汇报：

1. `scripts/bundle.sh` 构建 `build/King.app`（默认 release，会自动递增补丁版本号）。
2. 退出正在运行的 King：`osascript -e 'quit app "King"' 2>/dev/null || true`，必要时 `pkill -x King || true`。
3. 同步到系统应用目录：`rm -rf /Applications/King.app && ditto build/King.app /Applications/King.app`。
4. 打开：`open /Applications/King.app`。

任一步失败就停止，并把错误输出告诉用户。汇报时写明新版本号。
