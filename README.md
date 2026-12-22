# TickTock

macOS 菜单栏常驻的专注倒计时工具。设置时长后以悬浮窗显示剩余时间，到点提示，可补时、打分并进入休息正计时。

## 下载

最新版本：[v1.0.0](https://github.com/wagagaa/TickTock/releases/tag/v1.0.0)

| 平台 | 文件 | 链接 |
|------|------|------|
| macOS（Intel + Apple Silicon） | `TickTock.dmg` | [下载](https://github.com/wagagaa/TickTock/releases/download/v1.0.0/TickTock.dmg) |
| macOS（Intel + Apple Silicon） | `TickTock.zip` | [下载](https://github.com/wagagaa/TickTock/releases/download/v1.0.0/TickTock.zip) |

Universal 双架构，支持 macOS 11.0+。应用未签名/未公证，首次打开若被 Gatekeeper 拦截，右键 → 打开，或执行 `xattr -cr /Applications/TickTock.app`。

## 功能

- 菜单栏常驻（⏱ 图标），点击打开设置，关闭窗口不退出
- 自定义专注时长（分钟），默认 45 分钟
- 悬浮窗实时显示剩余时间，可拖动、跨桌面置顶
- 到点提示音 + 红色「时间到」状态
- **补时**：到点后可选择 +5 / +10 / +15 分钟或自定义，机会仅一次
- **打分**：补时或结束后给本次专注打分（1–5）
- **休息**：打分后进入休息正计时，从 0 开始累计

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

1. 双击 `Countdown.app` 启动，菜单栏出现 ⏱ 图标
2. 点击图标打开设置窗口，输入专注时长，点「开始」
3. 悬浮窗显示倒计时；到点后按提示补时、打分或结束
4. 随时点菜单栏图标回到设置，或选择「退出倒计时」

要求 macOS 11.0+，支持 Intel 与 Apple Silicon（Universal 双架构）。
