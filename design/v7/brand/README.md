# King v7 · 左上角小团子（r3 · 待评审）

需求：[spec/v7/15-brand-motion.md](../../../spec/v7/15-brand-motion.md)。交互原型：用浏览器打开 [index.html](index.html)。

r2 只保留 r1 的方案 A，去掉了皇冠、跳字、流光。左边是实际尺寸，右边放大 2.4 倍，两边可以同时交互。顶部可以切换状态（平时 / AI 执行中 / AI 完成 / 睡觉）、8 套主题、深浅色、「减少动态效果」，还能显示活动区。

## r3 新增：找 King 玩

小团子会跑到「King」旁边，转身面向它，随机做一件事。字母挂在阻尼弹簧上，被撞后会自然地晃两下再停：

- **顶一下**：后缩蓄力，向前一顶，g → n → i → K 像多米诺一样依次歪倒再弹回。
- **推一推**：身体前倾、小脚倒腾、使劲推，字母被慢慢挤歪；松手时整排弹回，它自己往后一仰，冒出一滴汗。
- **顶起 g**：起跳用头顶 g，g 保持正立，轻轻弹起再落回原位。

触发方式：悬停「King」，或者平时每次停留后约有 15% 的机率自己去玩。原型顶部的「找 King 玩」按钮可以指定其中一种。

## r2 改了什么

| 项 | r1 | r2 |
| --- | --- | --- |
| 尺寸 | 22 × 20 pt，蹲在 King 右侧固定位置 | 26 × 28 pt（身体 24 × 20），加了小脚和头顶小芽 |
| 活动范围 | 原地 | King 右侧到搜索按钮之间来回散步，向上可以溢出 12 pt 给跳跃用 |
| 造型 | 纯色团子 | 径向渐变高光、地面阴影（跳起时缩小）、眼睛高光、小嘴、腮红 |
| 互动 | 悬停跳、眼睛跟随 | 悬停 King 时眯眼笑着跳一下；点它冒爱心；鼠标在左栏内时看着鼠标，走路时看着前进方向 |
| AI 执行中 | 原地摇摆 | 小跑回 King 旁边，小芽变成旋转的 ✦，原地小步颠 |
| AI 完成 | —— | 连跳两下，冒出一颗 ✦ |
| 睡觉 | 闭眼冒 z | 趴扁、小芽耷拉、小圆嘴、飘出 z |

## 截图

| 稿 | 内容 |
| --- | --- |
| [01-idle](01-idle.png) | 平时：在活动区中间散步 |
| [02-busy](02-busy.png) | AI 执行中 |
| [03-sleep](03-sleep.png) | 睡觉 |
| [04-dark](04-dark.png) | 深色模式 + 暮紫主题 |
| [05-bump](05-bump.png) | 顶一下：字母依次歪倒 |
| [05-push](05-push.png) | 推一推：字母被挤歪 |
| [05-flip](05-flip.png) | 顶起 g |

截图只是动画中的一帧。重新生成截图（在本目录执行）：

```bash
CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$CH" --headless=new --hide-scrollbars --force-device-scale-factor=2 --window-size=1300,640 \
  --virtual-time-budget=700 --screenshot=01-idle.png "file://$PWD/index.html?shot=1&st=idle"
# st：idle busy sleep；加 &dark=1&theme=dusk 生成深色模式截图
# 找 King 玩的定格：?shot=1&play=bump|push|flip；实时演示：?auto=bump|push|flip
```
