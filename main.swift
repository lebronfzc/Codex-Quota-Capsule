import AppKit

private struct QuotaSnapshot {
    let remainingPercent: Int
    let resetDate: Date?
    let updatedAt: Date
}

private final class QuotaReader {
    private let sessionsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/sessions", isDirectory: true)

    func readWeeklyQuota() -> QuotaSnapshot? {
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var files: [(URL, Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            files.append((url, values.contentModificationDate ?? .distantPast))
        }

        for (url, modifiedAt) in files.sorted(by: { $0.1 > $1.1 }).prefix(40) {
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }

            for line in text.split(separator: "\n").reversed() {
                guard line.contains("rate_limits"),
                      let lineData = String(line).data(using: .utf8),
                      let root = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let payload = root["payload"] as? [String: Any],
                      let limits = payload["rate_limits"] as? [String: Any]
                else { continue }

                let windows = [limits["primary"], limits["secondary"]]
                for case let window as [String: Any] in windows {
                    guard let minutes = number(window["window_minutes"]), minutes >= 6_000,
                          let used = number(window["used_percent"]) else { continue }
                    let remaining = max(0, min(100, Int((100 - used).rounded())))
                    let reset = number(window["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                    let timestamp = (root["timestamp"] as? String).flatMap(ISO8601DateFormatter().date)
                    return QuotaSnapshot(remainingPercent: remaining, resetDate: reset, updatedAt: timestamp ?? modifiedAt)
                }
            }
        }
        return nil
    }

    private func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }
}

private final class CapsuleView: NSView {
    let label = NSTextField(labelWithString: "正在读取额度…")
    private let gradientLayer = CAGradientLayer()
    var onPrimaryClick: (() -> Void)?
    var onQuit: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = false
        gradientLayer.cornerRadius = 18
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        gradientLayer.colors = [
            NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.67, alpha: 0.94).cgColor,
            NSColor(calibratedRed: 0.76, green: 0.28, blue: 0.78, alpha: 0.94).cgColor
        ]
        layer?.insertSublayer(gradientLayer, at: 0)
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 10
        layer?.shadowOffset = NSSize(width: 0, height: -2)

        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
    }

    func setQuotaColor(remaining: Int) {
        if remaining <= 5 {
            gradientLayer.colors = [NSColor.systemRed.cgColor, NSColor.systemPink.cgColor]
        } else if remaining <= 20 {
            gradientLayer.colors = [NSColor.systemOrange.cgColor, NSColor.systemPink.cgColor]
        } else {
            gradientLayer.colors = [
                NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.67, alpha: 0.94).cgColor,
                NSColor(calibratedRed: 0.76, green: 0.28, blue: 0.78, alpha: 0.94).cgColor
            ]
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { onPrimaryClick?() }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let quit = NSMenuItem(title: "退出额度胶囊", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func quitApp() { onQuit?() }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let reader = QuotaReader()
    private var panel: NSPanel!
    private var capsule: CapsuleView!
    private var timer: Timer?
    private var snapshot: QuotaSnapshot?
    private var showingDetails = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        createPanel()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func createPanel() {
        let size = NSSize(width: 156, height: 36)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 24)
        panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hasShadow = false
        capsule = CapsuleView(frame: NSRect(origin: .zero, size: size))
        capsule.onPrimaryClick = { [weak self] in self?.toggleDetails() }
        capsule.onQuit = { NSApp.terminate(nil) }
        panel.contentView = capsule
        panel.orderFrontRegardless()
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let latest = reader.readWeeklyQuota()
            DispatchQueue.main.async {
                self.snapshot = latest
                self.render()
            }
        }
    }

    private func toggleDetails() {
        showingDetails.toggle()
        render()
    }

    private func render() {
        guard let snapshot else {
            capsule.label.stringValue = "暂未获取额度"
            capsule.toolTip = "先在 Codex 中完成一次对话，额度数据就会出现"
            resize(width: 146)
            return
        }

        let remaining = snapshot.remainingPercent
        if showingDetails, let reset = snapshot.resetDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm 重置"
            capsule.label.stringValue = formatter.string(from: reset)
            resize(width: 174)
        } else {
            capsule.label.stringValue = "本周剩余 \(remaining)%"
            resize(width: 146)
        }

        let age = RelativeDateTimeFormatter()
        age.locale = Locale(identifier: "zh_CN")
        capsule.toolTip = "数据更新于\(age.localizedString(for: snapshot.updatedAt, relativeTo: Date()))；点击查看重置时间，右键退出"
        capsule.setQuotaColor(remaining: remaining)
    }

    private func resize(width: CGFloat) {
        guard abs(panel.frame.width - width) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.x += frame.width - width
        frame.size.width = width
        panel.setFrame(frame, display: true, animate: true)
    }
}

let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
