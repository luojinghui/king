# King v7 · 项目 Git：分支与变更（r1 · 待评审）

需求：[spec/v7/12-git.md](../../../spec/v7/12-git.md)。交互原型：用浏览器打开 [index.html](index.html)，顶部场景按钮可以切换状态，右上「设计说明」汇总要点。

## 要点

| # | 需求 | 落地方式 |
| --- | --- | --- |
| 1 | 目录大纲底部查看当前分支，点击切换 | 大纲底栏左侧放分支胶囊 `⎇ 分支名 ⌄ ↑2 ↓1`；点击向上弹出分支列表（搜索、本地分支、远程分支），选中即切换。有未提交变更时弹出对话框：带着变更切换 / 储藏后切换 |
| 2 | 目录大纲查看 diff 列表 | 大纲顶部标题换成分段控件「文件 \| 变更 N」。变更页列出所有变更文件：状态字母 M/A/U/D/R、文件名、目录、+/− 行数；支持列表和按目录两种排布 |
| 3 | 点击后在右侧查看整个文件和 diff | 正文显示完整文件，删除行嵌入原位（红底），新增行绿底，行内改动的字符加深；两列行号；可切换「仅看变更」折叠未改动区域；⌥↑ / ⌥↓ 跳到上一处 / 下一处变更；右侧概览条标出变更位置 |
| + | 文件页联动 | 文件页中，有变更的文件按状态着色并显示字母，包含变更的文件夹显示小圆点 |

## 截图

| 稿 | 内容 |
| --- | --- |
| [01-changes](01-changes.png) | 变更页（列表）+ 差异视图「完整文件」 |
| [02-changes-only](02-changes-only.png) | 差异视图「仅看变更」：未改动区域折叠，当前变更块的行号高亮 |
| [03-tree](03-tree.png) | 变更页「按目录」排布 |
| [04-branch](04-branch.png) | 分支弹出框：搜索、本地分支（领先 / 落后）、远程分支、获取远程 |
| [05-dirty](05-dirty.png) | 有未提交变更时切换分支的对话框 |
| [06-switched](06-switched.png) | 切换完成提示条，胶囊更新为 main |
| [07-deleted](07-deleted.png) | 已删除文件：红色横幅 + HEAD 中的全文 |
| [08-image](08-image.png) | 图片变更：HEAD 与工作区并排对比 |
| [09-files](09-files.png) | 文件页的 Git 状态标记 |
| [10-clean](10-clean.png) | 工作区干净时的空状态 |
| [11-nogit](11-nogit.png) | 非 Git 项目：不显示分段控件和分支胶囊，与现状一致 |
| [12-changes-dark](12-changes-dark.png) | 深色模式 |

重新生成截图（在本目录执行）：

```bash
CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CH" --headless=new --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,1000 \
  --virtual-time-budget=1500 --screenshot=01-changes.png "file://$PWD/index.html?shot=changes"
# shot：changes changes-only tree branch dirty switched deleted image files clean nogit；附加 &dark=1 为深色
```
