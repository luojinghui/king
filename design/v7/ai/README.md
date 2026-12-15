# King v7 · 本地 AI 助手（r3 · 待评审）

需求：[spec/v7/13-ai.md](../../../spec/v7/13-ai.md)。交互原型：用浏览器打开 [index.html](index.html)，顶部场景按钮可以切换状态，点击工具栏右上角 `✦ AI` 可直接开关底部输入框。

## 要点

| # | 需求 | 落地方式 |
| --- | --- | --- |
| 1 | 默认隐藏，右上角炫酷 `✦ AI` 入口 | 打开文档默认不展示底部输入框；顶部工具栏右上角新增流光渐变 `✦ AI` 入口，点击（或 `⌘J`）后显示输入框，再点收起 |
| 2 | 仅检测本机 ACP CLI，默认中档模型 | 自动探测 `codex`（`gpt-5.4`）、`grok`（`grok-4`）、`google`（`agy`/`gemini`，`gemini-3-pro`），统一通过 ACP 调用 |
| 3 | 底部极简 ChatGPT 风格输入框 | 固定在正文底部，仅保留模型切换、思考等级（低/中/高）、展开/收起图标与发送按钮；默认自动注入当前文件路径 |
| 4 | 支持 `/指令` 与 `/skills` | 输入 `/` 向上弹出当前 ACP CLI 提供的斜杠指令与技能补全 |
| 5 | 上方可展开 1/3 输出面板与差异查看 | 输入框上方展开约正文 1/3 高度输出面板；文档被编辑后在**面板顶部**显示行数变动与「查看完整差异」入口（无撤销/保留，以 AI 操作为准），点击后在正文内查看红删绿增 Diff |
| 6 | 极简设置与 King MCP | 设置 → AI 仅保留本机 ACP CLI 检测与 King MCP Server（支持一键复制配置） |

## 截图

| 稿 | 内容 |
| --- | --- |
| [01-default-hidden](01-default-hidden.png) | 默认状态：隐藏底部输入框，右上角工具栏展示炫酷 `✦ AI` 入口 |
| [02-input-open](02-input-open.png) | 点击右上角 `✦ AI` 后：底部显示极简 ChatGPT 风格输入框，右上角按钮高亮 |
| [03-panel-output](03-panel-output.png) | 上方展开 1/3 输出面板：面板顶部显示 `+14 −5` 与「查看完整差异」入口 |
| [04-diff-view](04-diff-view.png) | 点击「查看完整差异」后：正文区显示文档内部红删绿增 Diff |
| [05-model-thinking](05-model-thinking.png) | 向上弹出模型（Codex / Grok / Google）与思考等级（低 / 中 / 高）选择器 |
| [06-slash-skills](06-slash-skills.png) | 输入 `/` 弹出当前 ACP CLI 的 `/指令` 与 `/skills` 补全菜单 |
| [07-settings-ai](07-settings-ai.png) | 设置 → AI：Codex / Grok / Google ACP 检测与 King MCP Server |
| [08-panel-dark](08-panel-dark.png) | 深色模式 |

重新生成截图（在本目录执行）：

```bash
CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CH" --headless=new --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,1000 \
  --virtual-time-budget=1500 --screenshot=01-default-hidden.png "file://$PWD/index.html?shot=default"
# shot：default input output diff picker slash settings；附加 &dark=1 为深色
```
