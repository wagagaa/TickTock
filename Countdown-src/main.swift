import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settingsWindow: NSWindow!
    private var floatingPanel: NSPanel?
    private var countdownTimer: Timer?
    private var endDate: Date?
    private var statusItem: NSStatusItem?
    private var timeLabel: NSTextField?
    private var running = false

    // MARK: - 生命周期
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        buildSettingsWindow()
        openSettings()
    }

    // 关闭设置窗口不退出程序（菜单栏常驻，可随时重新打开）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    // MARK: - 菜单栏图标
    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem?.button else { return }
        button.title = "⏱"
        button.target = self
        button.action = #selector(openSettings)
    }

    // MARK: - 设置窗口
    private func buildSettingsWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 170),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "倒计时"
        win.center()
        win.isReleasedWhenClosed = false
        let c = win.contentView!

        let title = NSTextField(labelWithString: "设置倒计时")
        title.font = NSFont.boldSystemFont(ofSize: 16)
        title.frame = NSRect(x: 24, y: 126, width: 280, height: 22)
        c.addSubview(title)

        let label = NSTextField(labelWithString: "时长（分钟）：")
        label.frame = NSRect(x: 24, y: 84, width: 120, height: 20)
        c.addSubview(label)

        let input = NSTextField(string: "45")
        input.tag = 1
        input.frame = NSRect(x: 130, y: 78, width: 90, height: 28)
        input.font = NSFont.systemFont(ofSize: 16)
        input.alignment = .center
        c.addSubview(input)

        let unit = NSTextField(labelWithString: "分钟")
        unit.frame = NSRect(x: 226, y: 84, width: 60, height: 20)
        c.addSubview(unit)

        let start = NSButton(title: "开始", target: self, action: #selector(startCountdown))
        start.frame = NSRect(x: 24, y: 28, width: 120, height: 32)
        start.bezelStyle = .rounded
        start.keyEquivalent = "\r"
        c.addSubview(start)

        let hint = NSTextField(labelWithString: "默认 45 分钟 · 开始后显示悬浮窗")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 160, y: 36, width: 170, height: 18)
        c.addSubview(hint)

        settingsWindow = win
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    // MARK: - 开始 / 倒计时
    @objc private func startCountdown() {
        let input = settingsWindow.contentView!.viewWithTag(1) as! NSTextField
        let minutes = Double(input.stringValue.trimmingCharacters(in: .whitespaces)) ?? 45
        let totalSeconds = max(1, minutes * 60)

        endDate = Date().addingTimeInterval(totalSeconds)
        running = true
        settingsWindow.orderOut(nil)
        showFloatingPanel()
        updateTime()

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(
            timeInterval: 0.5, target: self,
            selector: #selector(updateTime), userInfo: nil, repeats: true
        )
    }

    private func showFloatingPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 96),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 96))
        root.wantsLayer = true
        root.layer?.cornerRadius = 16
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.separatorColor.cgColor

        let caption = NSTextField(labelWithString: "剩余时间")
        caption.font = NSFont.systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.frame = NSRect(x: 0, y: 64, width: 220, height: 16)
        root.addSubview(caption)

        let t = NSTextField(labelWithString: "--:--")
        t.font = NSFont.monospacedDigitSystemFont(ofSize: 40, weight: .semibold)
        t.alignment = .center
        t.frame = NSRect(x: 0, y: 16, width: 220, height: 48)
        root.addSubview(t)
        timeLabel = t

        let stop = NSButton(title: "×", target: self, action: #selector(stopCountdown))
        stop.frame = NSRect(x: 190, y: 66, width: 22, height: 22)
        stop.bezelStyle = .inline
        stop.font = NSFont.systemFont(ofSize: 14)
        root.addSubview(stop)

        panel.contentView = root
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - 110, y: f.maxY - f.height * 0.35))
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        floatingPanel = panel
    }

    @objc private func updateTime() {
        guard let end = endDate else { return }
        let remaining = end.timeIntervalSinceNow
        if remaining <= 0 {
            fireTimeUp()
            return
        }
        let total = Int(ceil(remaining))
        timeLabel?.stringValue = String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func fireTimeUp() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        endDate = nil
        running = false
        timeLabel?.stringValue = "时间到！"
        timeLabel?.textColor = .systemRed
        NSSound(named: "Glass")?.play()
        floatingPanel?.orderFrontRegardless()
    }

    @objc private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        endDate = nil
        running = false
        floatingPanel?.orderOut(nil)
        floatingPanel = nil
        timeLabel = nil
        openSettings()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
