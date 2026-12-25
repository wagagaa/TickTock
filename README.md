# TickTock

面向学习场景的 macOS 菜单栏专注辅助工具。用倒计时划出一段不被打扰的学习时间，到点可补时收尾、给本次专注打分，再进入休息正计时，帮助养成稳定的学习节奏。

## 下载

最新版本：[v1.0.9](https://github.com/wagagaa/TickTock/releases/tag/v1.0.9)

| 平台 | 文件 | 链接 |
|------|------|------|
| macOS（Intel + Apple Silicon） | `TickTock.dmg` | [下载](https://github.com/wagagaa/TickTock/releases/download/v1.0.9/TickTock.dmg) |
| macOS（Intel + Apple Silicon） | `TickTock.zip` | [下载](https://github.com/wagagaa/TickTock/releases/download/v1.0.9/TickTock.zip) |

Universal 双架构，支持 macOS 11.0+。应用未签名/未公证，首次打开若被 Gatekeeper 拦截，右键 → 打开，或执行 `xattr -cr /Applications/TickTock.app`。

## 为什么适合学习

- **一段一段地学**：默认 45 分钟，贴近一节课的长度，也能按任务自由设定
- **不打断心流**：菜单栏常驻，悬浮窗可拖动、跨桌面置顶，切到教材或 IDE 也能随时看到剩余时间
- **题目没做完不慌**：到点可补时一次（+5 / +10 / +15 分钟或自定义），给当前这道题收个尾
- **复盘专注质量**：每轮结束打 1–5 分，慢慢看出什么时段、什么任务最容易走神
- **休息也有数**：打分后进入休息正计时，从 0 往上计，避免一刷手机就忘了回来

## 功能

- 菜单栏常驻（⏱ 图标），点击打开设置，关闭窗口不退出
- 自定义专注时长（分钟），默认 45 分钟
- 悬浮窗实时显示剩余时间，可拖动、跨桌面置顶
- 到点提示音 + 红色「时间到」状态
- **补时**：到点后可选择 +5 / +10 / +15 分钟或自定义，机会仅一次
- **打分**：补时或结束后给本次专注打分（1–5）
- **休息**：打分后进入休息正计时，从 0 开始累计
- **统计折线图**：休息态右上角「统计 ▾」展开，日 / 周 / 月三个 tab 切换查看专注趋势——日看今日 24 小时分布，周看本周周一至周日，月看本月每天；折线图带渐变填充、峰值高亮与汇总（总时长 · 次数 / 峰值时段），点「收起 ▴」恢复；默认收起

## 适用场景

背单词、刷题、写论文、看网课、备考复习，任何需要连续专注一段时间的学习任务。

## 源码

`Countdown-src/` 下有两个独立实现，二选一编译，不要同时编译：

| 文件 | 语言 | 说明 |
|------|------|------|
| `main.swift` | Swift | 精简版：设置 → 倒计时 → 到点，代码短、易改 |
| `main.m` | Objective-C | 完整版：额外包含补时、打分、休息正计时等状态机 |

仓库内的 `Countdown.app` 与 `CDTest.app` 是已编译的 arm64 构建产物，可直接运行。

## 编译

以 Swift 版为例，编译后替换 .app 内的可执行文件即可：

```bash
# Swift 版
swiftc -O Countdown-src/main.swift -o Countdown.app/Contents/MacOS/Countdown

# Objective-C 版（ARC + AppKit）
clang -fobjc-arc -framework AppKit Countdown-src/main.m \
  -o Countdown.app/Contents/MacOS/Countdown
```

若签名失效，重新签名：

```bash
codesign --force --deep --sign - Countdown.app
```

## 使用

1. 双击 `Countdown.app` 启动，菜单栏出现 ⏱ 图标，默认直接显示「休息中」浮窗
2. 点「重新学习」或菜单栏 ⏱ →「设置…」，按本轮学习任务输入时长（默认 45 分钟），点「开始」
3. 悬浮窗显示剩余时间；到点后按需补时，再给本次专注打分
4. 打分后进入休息正计时，点「重新学习」会打开时长设置界面，休息正计时继续显示，直到重新选好时长点「开始」进入下一轮；休息时点浮窗右上角「统计 ▾」可展开看专注统计折线图（日 / 周 / 月 tab 切换），中途想改设置或结束，点菜单栏 ⏱ →「设置…」

要求 macOS 11.0+，支持 Intel 与 Apple Silicon（Universal 双架构）。
