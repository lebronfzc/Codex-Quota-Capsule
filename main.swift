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

private final class QuotaCapsuleView: NSView {
    private let appIcon = NSImageView()
    private let planLabel = NSTextField(labelWithString: "PLUS")
    private let quotaLabel = NSTextField(labelWithString: "本周剩余")
    private let percentLabel = NSTextField(labelWithString: "--%")
    private let sparkleIcon = NSImageView()
    private let backgroundLayer = CAGradientLayer()
    private let borderMaskLayer = CAShapeLayer()
    private let borderShimmerLayer = CAGradientLayer()
    private let progressTrackLayer = CAShapeLayer()
    private let progressGradientLayer = CAGradientLayer()
    private let progressMaskLayer = CAShapeLayer()
    private var remainingPercent = 0
    private var resetText: String?
    private var detailTimer: Timer?
    var onQuit: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 27
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        backgroundLayer.cornerRadius = 27
        backgroundLayer.cornerCurve = .continuous
        backgroundLayer.startPoint = CGPoint(x: 0, y: 0.5)
        backgroundLayer.endPoint = CGPoint(x: 1, y: 0.5)
        backgroundLayer.colors = activeColors
        layer?.insertSublayer(backgroundLayer, at: 0)
        layer?.shadowOpacity = 0

        configureContent()
        configureEffects()
        startShimmer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
        borderShimmerLayer.frame = bounds
        borderMaskLayer.frame = bounds
        borderMaskLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                      cornerWidth: 26, cornerHeight: 26, transform: nil)
        progressGradientLayer.frame = bounds
        progressMaskLayer.frame = bounds
        updateProgressPath()
    }

    private func configureContent() {
        let officialIconPath = "/Applications/ChatGPT.app/Contents/Resources/icon-codex-dark-color.png"
        if let officialIcon = NSImage(contentsOfFile: officialIconPath) {
            appIcon.image = officialIcon
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            appIcon.image = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "Codex")?.withSymbolConfiguration(symbolConfig)
            appIcon.contentTintColor = .white
        }
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.frame = NSRect(x: 14, y: 15, width: 24, height: 24)

        quotaLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        quotaLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        quotaLabel.frame = NSRect(x: 50, y: 18, width: 72, height: 18)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .bold)
        percentLabel.textColor = .white
        percentLabel.alignment = .right
        percentLabel.frame = NSRect(x: 120, y: 15, width: 57, height: 23)

        planLabel.font = .systemFont(ofSize: 8, weight: .heavy)
        planLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        planLabel.alignment = .center
        planLabel.frame = NSRect(x: 198, y: 21, width: 32, height: 12)

        let sparkleConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        sparkleIcon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "发光状态")?.withSymbolConfiguration(sparkleConfig)
        sparkleIcon.contentTintColor = NSColor.white.withAlphaComponent(0.9)
        sparkleIcon.frame = NSRect(x: 229, y: 17, width: 18, height: 18)

        addSubview(appIcon)
        addSubview(quotaLabel)
        addSubview(percentLabel)
        addSubview(planLabel)
        addSubview(sparkleIcon)
    }

    private func configureEffects() {
        borderMaskLayer.fillColor = NSColor.clear.cgColor
        borderMaskLayer.strokeColor = NSColor.white.cgColor
        borderMaskLayer.lineWidth = 1.5
        borderShimmerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        borderShimmerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        borderShimmerLayer.colors = [
            NSColor.white.withAlphaComponent(0.12).cgColor,
            NSColor.white.withAlphaComponent(0.92).cgColor,
            NSColor.white.withAlphaComponent(0.12).cgColor
        ]
        borderShimmerLayer.locations = [-0.35, -0.15, 0.05]
        borderShimmerLayer.mask = borderMaskLayer
        layer?.addSublayer(borderShimmerLayer)

        progressTrackLayer.fillColor = NSColor.clear.cgColor
        progressTrackLayer.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        progressTrackLayer.lineWidth = 2
        progressTrackLayer.lineCap = .round
        layer?.addSublayer(progressTrackLayer)

        progressGradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        progressGradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        progressGradientLayer.colors = [
            NSColor(calibratedRed: 0.48, green: 0.26, blue: 1.0, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.78, green: 0.48, blue: 1.0, alpha: 1).cgColor,
            NSColor.white.withAlphaComponent(0.95).cgColor
        ]
        progressMaskLayer.fillColor = NSColor.clear.cgColor
        progressMaskLayer.strokeColor = NSColor.black.cgColor
        progressMaskLayer.lineWidth = 2
        progressMaskLayer.lineCap = .round
        progressGradientLayer.mask = progressMaskLayer
        layer?.addSublayer(progressGradientLayer)
    }

    func update(snapshot: QuotaSnapshot?) {
        guard let snapshot else {
            percentLabel.stringValue = "--%"
            quotaLabel.stringValue = "等待同步"
            remainingPercent = 0
            updateProgressPath()
            return
        }

        remainingPercent = snapshot.remainingPercent
        showQuotaText()
        updateProgressPath()

        if let reset = snapshot.resetDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm"
            resetText = formatter.string(from: reset) + " 重置"
        } else {
            resetText = nil
        }

        let age = RelativeDateTimeFormatter()
        age.locale = Locale(identifier: "zh_CN")
        toolTip = "数据更新于\(age.localizedString(for: snapshot.updatedAt, relativeTo: Date()))；右键退出"
    }

    private func updateProgressPath() {
        guard bounds.width > 0 else { return }
        let start = CGPoint(x: 50, y: 8)
        let fullEnd = CGPoint(x: bounds.width - 20, y: 8)
        let track = CGMutablePath()
        track.move(to: start)
        track.addLine(to: fullEnd)
        progressTrackLayer.path = track
        progressTrackLayer.frame = bounds

        let ratio = CGFloat(max(0, min(100, remainingPercent))) / 100
        let end = CGPoint(x: start.x + (fullEnd.x - start.x) * ratio, y: start.y)
        let progress = CGMutablePath()
        progress.move(to: start)
        progress.addLine(to: end)
        progressMaskLayer.path = progress
    }

    private func showQuotaText() {
        quotaLabel.stringValue = "本周剩余"
        quotaLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        quotaLabel.frame = NSRect(x: 50, y: 18, width: 72, height: 18)
        percentLabel.stringValue = "\(remainingPercent)%"
        percentLabel.isHidden = false
        planLabel.stringValue = "PLUS"
    }

    private func showResetTemporarily() {
        detailTimer?.invalidate()
        quotaLabel.stringValue = resetText ?? "重置时间未同步"
        quotaLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        quotaLabel.frame = NSRect(x: 50, y: 18, width: 145, height: 18)
        percentLabel.isHidden = true
        planLabel.stringValue = "重置"
        detailTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.showQuotaText()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { showResetTemporarily() }
        super.mouseDown(with: event)
    }

    private func startShimmer() {
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.35, -0.15, 0.05]
        sweep.toValue = [0.95, 1.15, 1.35]
        sweep.duration = 2.8
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        borderShimmerLayer.add(sweep, forKey: "borderSweep")
    }

    private var activeColors: [CGColor] {
        [
            NSColor(calibratedRed: 0.40, green: 0.16, blue: 0.96, alpha: 0.96).cgColor,
            NSColor(calibratedRed: 0.58, green: 0.26, blue: 1.0, alpha: 0.97).cgColor,
            NSColor(calibratedRed: 0.45, green: 0.18, blue: 0.92, alpha: 0.96).cgColor
        ]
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
    private var card: QuotaCapsuleView!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        createPanel()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func createPanel() {
        let size = NSSize(width: 260, height: 54)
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
        card = QuotaCapsuleView(frame: NSRect(origin: .zero, size: size))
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
