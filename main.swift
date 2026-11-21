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

private final class QuotaCardView: NSView {
    private let appIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Codex")
    private let planLabel = NSTextField(labelWithString: "PLUS")
    private let statusIcon = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "当前稳定")
    private let percentLabel = NSTextField(labelWithString: "--%")
    private let quotaTitleLabel = NSTextField(labelWithString: "本周剩余")
    private let usedLabel = NSTextField(labelWithString: "正在读取额度…")
    private let clockIcon = NSImageView()
    private let resetLabel = NSTextField(labelWithString: "等待同步")
    private let gradientLayer = CAGradientLayer()
    private let ringTrackLayer = CAShapeLayer()
    private let ringGradientLayer = CAGradientLayer()
    private let ringProgressLayer = CAShapeLayer()
    var onQuit: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 25
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        gradientLayer.cornerRadius = 25
        gradientLayer.cornerCurve = .continuous
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.15)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.85)
        gradientLayer.locations = [0, 0.48, 1]
        gradientLayer.colors = [
            NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.85, alpha: 0.72).cgColor,
            NSColor(calibratedRed: 0.96, green: 0.45, blue: 0.72, alpha: 0.68).cgColor,
            NSColor(calibratedRed: 0.72, green: 0.46, blue: 0.90, alpha: 0.66).cgColor
        ]
        layer?.insertSublayer(gradientLayer, at: 0)
        layer?.borderColor = NSColor.white.withAlphaComponent(0.42).cgColor
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.14
        layer?.shadowRadius = 16
        layer?.shadowOffset = NSSize(width: 0, height: -4)

        configureLabels()
        configureIcons()
        layer?.addSublayer(ringTrackLayer)
        layer?.addSublayer(ringGradientLayer)
        startRingAnimation()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
        ringTrackLayer.frame = bounds
        ringGradientLayer.frame = bounds
        ringProgressLayer.frame = bounds
        let center = CGPoint(x: 72, y: 42)
        let radius: CGFloat = 25
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius,
                    startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        ringTrackLayer.path = path
        ringProgressLayer.path = path
    }

    private func configureLabels() {
        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = NSColor(calibratedWhite: 0.13, alpha: 0.94)
        titleLabel.frame = NSRect(x: 45, y: 85, width: 90, height: 22)

        planLabel.font = .systemFont(ofSize: 8.5, weight: .bold)
        planLabel.textColor = NSColor(calibratedWhite: 0.16, alpha: 0.82)
        planLabel.frame = NSRect(x: 46, y: 72, width: 60, height: 14)

        statusLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        statusLabel.textColor = NSColor(calibratedWhite: 0.14, alpha: 0.78)
        statusLabel.alignment = .right
        statusLabel.frame = NSRect(x: 278, y: 91, width: 62, height: 16)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        percentLabel.textColor = NSColor(calibratedWhite: 0.07, alpha: 0.96)
        percentLabel.alignment = .center
        percentLabel.frame = NSRect(x: 44, y: 33, width: 56, height: 20)

        quotaTitleLabel.font = .systemFont(ofSize: 14, weight: .heavy)
        quotaTitleLabel.textColor = NSColor(calibratedWhite: 0.08, alpha: 0.94)
        quotaTitleLabel.frame = NSRect(x: 132, y: 49, width: 110, height: 20)

        usedLabel.font = .systemFont(ofSize: 12, weight: .bold)
        usedLabel.textColor = NSColor(calibratedWhite: 0.12, alpha: 0.82)
        usedLabel.frame = NSRect(x: 132, y: 31, width: 150, height: 18)

        resetLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        resetLabel.textColor = NSColor(calibratedWhite: 0.14, alpha: 0.76)
        resetLabel.frame = NSRect(x: 149, y: 15, width: 188, height: 16)

        [titleLabel, planLabel, statusLabel, percentLabel, quotaTitleLabel, usedLabel, resetLabel].forEach(addSubview)
    }

    private func configureIcons() {
        let officialIconPath = "/Applications/ChatGPT.app/Contents/Resources/icon-codex-dark-color.png"
        if let officialIcon = NSImage(contentsOfFile: officialIconPath) {
            appIcon.image = officialIcon
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            appIcon.image = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "Codex")?.withSymbolConfiguration(symbolConfig)
            appIcon.contentTintColor = .white
        }
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.frame = NSRect(x: 15, y: 82, width: 24, height: 24)

        statusIcon.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "已同步")
        statusIcon.contentTintColor = NSColor(calibratedRed: 0.34, green: 0.68, blue: 0.48, alpha: 0.82)
        statusIcon.frame = NSRect(x: 270, y: 94, width: 7, height: 7)

        clockIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "重置时间")
        clockIcon.contentTintColor = NSColor(calibratedWhite: 0.22, alpha: 0.58)
        clockIcon.frame = NSRect(x: 137, y: 19, width: 12, height: 12)

        addSubview(appIcon)
        addSubview(statusIcon)
        addSubview(clockIcon)

        ringTrackLayer.fillColor = NSColor.clear.cgColor
        ringTrackLayer.strokeColor = NSColor.white.withAlphaComponent(0.30).cgColor
        ringTrackLayer.lineWidth = 6
        ringProgressLayer.fillColor = NSColor.clear.cgColor
        ringProgressLayer.strokeColor = NSColor.black.cgColor
        ringProgressLayer.lineWidth = 6
        ringProgressLayer.lineCap = .round
        ringGradientLayer.startPoint = CGPoint(x: 0.15, y: 0.15)
        ringGradientLayer.endPoint = CGPoint(x: 0.85, y: 0.85)
        ringGradientLayer.colors = ringColorsA
        ringGradientLayer.mask = ringProgressLayer
    }

    func update(snapshot: QuotaSnapshot?) {
        guard let snapshot else {
            percentLabel.stringValue = "--%"
            usedLabel.stringValue = "暂未获取额度"
            resetLabel.stringValue = "先在 Codex 中完成一次对话"
            statusLabel.stringValue = "等待同步"
            ringProgressLayer.strokeEnd = 0
            return
        }

        let remaining = snapshot.remainingPercent
        percentLabel.stringValue = "\(remaining)%"
        quotaTitleLabel.stringValue = "本周剩余"
        usedLabel.stringValue = "额度状态正常"
        statusLabel.stringValue = "当前稳定"
        ringProgressLayer.strokeEnd = CGFloat(remaining) / 100

        if let reset = snapshot.resetDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm 重置"
            resetLabel.stringValue = formatter.string(from: reset)
        } else {
            resetLabel.stringValue = "重置时间待同步"
        }

        let age = RelativeDateTimeFormatter()
        age.locale = Locale(identifier: "zh_CN")
        toolTip = "数据更新于\(age.localizedString(for: snapshot.updatedAt, relativeTo: Date()))；右键退出"
    }

    private var ringColorsA: [CGColor] {
        [
            NSColor(calibratedRed: 0.18, green: 0.58, blue: 0.98, alpha: 0.98).cgColor,
            NSColor(calibratedRed: 0.42, green: 0.84, blue: 0.94, alpha: 0.96).cgColor,
            NSColor.white.withAlphaComponent(0.94).cgColor
        ]
    }

    private var ringColorsB: [CGColor] {
        [
            NSColor.white.withAlphaComponent(0.96).cgColor,
            NSColor(calibratedRed: 0.66, green: 0.58, blue: 0.98, alpha: 0.96).cgColor,
            NSColor(calibratedRed: 0.22, green: 0.72, blue: 0.96, alpha: 0.98).cgColor
        ]
    }

    private func startRingAnimation() {
        let animation = CABasicAnimation(keyPath: "colors")
        animation.fromValue = ringColorsA
        animation.toValue = ringColorsB
        animation.duration = 8
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ringGradientLayer.add(animation, forKey: "slowColorFlow")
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
    private var card: QuotaCardView!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        createPanel()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func createPanel() {
        let size = NSSize(width: 356, height: 120)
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
        card = QuotaCardView(frame: NSRect(origin: .zero, size: size))
        card.onQuit = { NSApp.terminate(nil) }
        panel.contentView = card
        panel.orderFrontRegardless()
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let latest = reader.readWeeklyQuota()
            DispatchQueue.main.async {
                self.card.update(snapshot: latest)
            }
        }
    }
}

let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
