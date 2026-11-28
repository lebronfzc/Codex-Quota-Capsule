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
    static let size = NSSize(width: 112, height: 112)
    private let sparkle = NSImageView()
    private var hoverArea: NSTrackingArea?
    private var isHovered = false
    private let faceMask = CAShapeLayer()
    private let quotaLabel = NSTextField(labelWithString: "本周剩余")
    private let percentLabel = NSTextField(labelWithString: "--%")
    private let backgroundLayer = CAGradientLayer()
    private let borderMaskLayer = CAShapeLayer()
    private let borderShimmerLayer = CAGradientLayer()
    private let progressTrackLayer = CAShapeLayer()
    private let progressGradientLayer = CAGradientLayer()
    private let progressMaskLayer = CAShapeLayer()
    private var hasQuota = false
    private var remainingPercent = 0
    private var resetText: String?
    private var detailTimer: Timer?
    var onQuit: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        backgroundLayer.mask = faceMask
        backgroundLayer.startPoint = CGPoint(x: 0.15, y: 0.05)
        backgroundLayer.endPoint = CGPoint(x: 0.85, y: 0.95)
        backgroundLayer.colors = activeColors
        layer?.insertSublayer(backgroundLayer, at: 0)
        layer?.shadowOpacity = 0

        configureContent()
        configureEffects()
        startShimmer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved, .enabledDuringMouseDrag],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
        if let window { updateHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func mouseEntered(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    private func updateHover(at point: CGPoint) {
        setHovered(NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).contains(point))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        backgroundLayer.colors = hovered ? hoverColors : activeColors
        borderMaskLayer.lineWidth = hovered ? 2.5 : 1.5
        sparkle.alphaValue = hovered ? 1 : 0.82
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
        borderShimmerLayer.frame = bounds
        borderMaskLayer.frame = bounds
        let face = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        faceMask.frame = bounds
        faceMask.path = face
        borderMaskLayer.path = face
        progressGradientLayer.frame = bounds
        progressMaskLayer.frame = bounds
        updateProgressPath()
    }

    private func configureContent() {
        quotaLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        quotaLabel.textColor = NSColor.white.withAlphaComponent(0.88)
        quotaLabel.alignment = .center
        quotaLabel.frame = NSRect(x: 16, y: 30, width: 80, height: 16)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 27, weight: .bold)
        percentLabel.textColor = .white
        percentLabel.alignment = .center
        percentLabel.frame = NSRect(x: 10, y: 46, width: 92, height: 36)

        sparkle.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        sparkle.contentTintColor = .white
        sparkle.imageScaling = .scaleProportionallyUpOrDown
        sparkle.frame = NSRect(x: 47, y: 80, width: 18, height: 16)
        sparkle.alphaValue = 0.82
        addSubview(sparkle)
        addSubview(quotaLabel)
        addSubview(percentLabel)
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
        progressTrackLayer.lineWidth = 2.5
        progressTrackLayer.lineCap = .round
        layer?.addSublayer(progressTrackLayer)

        progressGradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        progressGradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        progressGradientLayer.colors = [
            NSColor(calibratedRed: 0.54, green: 0.69, blue: 1.0, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.78, green: 0.48, blue: 1.0, alpha: 1).cgColor,
            NSColor.white.withAlphaComponent(0.95).cgColor
        ]
        progressMaskLayer.fillColor = NSColor.clear.cgColor
        progressMaskLayer.strokeColor = NSColor.black.cgColor
        progressMaskLayer.lineWidth = 2.5
        progressMaskLayer.lineCap = .round
        progressGradientLayer.mask = progressMaskLayer
        layer?.addSublayer(progressGradientLayer)
    }

    func update(snapshot: QuotaSnapshot?) {
        remainingPercent = snapshot?.remainingPercent ?? 0
        hasQuota = snapshot != nil
        if detailTimer == nil { showQuotaText() }
        updateProgressPath()
        guard let snapshot else {
            resetText = nil
            toolTip = nil
            return
        }

        if let reset = snapshot.resetDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "MM/dd HH:mm"
            resetText = formatter.string(from: reset)
        } else {
            resetText = nil
        }

        let age = RelativeDateTimeFormatter()
        age.locale = Locale(identifier: "zh_CN")
        toolTip = "数据更新于\(age.localizedString(for: snapshot.updatedAt, relativeTo: Date()))；右键退出"
    }

    private func updateProgressPath() {
        guard bounds.width > 0 else { return }
        let track = CGMutablePath()
        track.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY),
                     radius: min(bounds.width, bounds.height) / 2 - 7,
                     startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        progressTrackLayer.frame = bounds
        progressTrackLayer.path = track
        progressMaskLayer.path = track
        progressMaskLayer.strokeEnd = CGFloat(remainingPercent) / 100
    }

    private func showQuotaText() {
        quotaLabel.stringValue = hasQuota ? "本周剩余" : "等待同步"
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 27, weight: .bold)
        percentLabel.stringValue = hasQuota ? "\(remainingPercent)%" : "--%"
        percentLabel.frame = NSRect(x: 10, y: 46, width: 92, height: 36)
    }

    private func showResetTemporarily() {
        detailTimer?.invalidate()
        quotaLabel.stringValue = "额度重置"
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        percentLabel.stringValue = resetText ?? "重置时间未同步"
        percentLabel.frame = NSRect(x: 9, y: 52, width: 94, height: 19)
        detailTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.detailTimer = nil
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

    private var hoverColors: [CGColor] {
        [
            NSColor(calibratedRed: 0.42, green: 0.20, blue: 0.91, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.70, green: 0.37, blue: 1, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.57, green: 0.32, blue: 1, alpha: 1).cgColor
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
        let size = QuotaCapsuleView.size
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
