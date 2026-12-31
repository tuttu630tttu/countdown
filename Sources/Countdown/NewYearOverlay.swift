import AppKit
import CountdownCore

/// The full-screen show of `newyear`: the last ten seconds in big digits, then the greeting with confetti.
/// It never takes the keyboard, a click closes it, and it goes away by itself.
final class NewYearOverlay {
    let deadline: Date
    private let year: Int
    private var panels: [NSPanel] = []
    private var timer: Timer?
    private var celebrating = false
    private static let greetingSeconds: TimeInterval = 12

    init(deadline: Date, year: Int) {
        self.deadline = deadline
        self.year = year
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = NewYearView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.clicked = { [weak self] in self?.close() }
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            panels.append(panel)
        }
        update()
        for panel in panels { panel.orderFrontRegardless() }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }

    /// Ends the show. The object stays with the app, so that a click does not open it again for the same deadline.
    func close() {
        timer?.invalidate()
        timer = nil
        for panel in panels { panel.orderOut(nil) }
        panels = []
    }

    private func update() {
        let remaining = deadline.timeIntervalSinceNow
        if remaining > 0 {
            for view in views { view.show(text: "\(Int(ceil(remaining)))", caption: "\(year)年まで") }
        } else if celebrating {
            if remaining < -Self.greetingSeconds { close() }
        } else if remaining < -3 {
            close() // The Mac slept through midnight; like other timers, don't celebrate late.
        } else {
            celebrating = true
            for view in views {
                view.show(text: "\(year)", caption: "あけましておめでとうございます")
                view.startConfetti()
            }
        }
    }

    private var views: [NewYearView] { panels.compactMap { $0.contentView as? NewYearView } }
}

private final class NewYearView: NSView {
    var clicked: (() -> Void)?
    private var text = ""
    private var caption = ""

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked?() }

    func show(text: String, caption: String) {
        guard text != self.text || caption != self.caption else { return }
        self.text = text
        self.caption = caption
        setAccessibilityLabel("\(caption) \(text)")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.6).setFill()
        bounds.fill()
        let big = min(bounds.height * 0.42, bounds.width * 0.3)
        let small = min(bounds.height * 0.08, bounds.width * 0.055)
        draw(text, font: .monospacedDigitSystemFont(ofSize: big, weight: .bold), color: .white, centerY: bounds.midY - small * 0.6)
        draw(caption, font: .systemFont(ofSize: small, weight: .semibold), color: .systemYellow, centerY: bounds.midY + big * 0.62)
    }

    private func draw(_ string: String, font: NSFont, color: NSColor, centerY: CGFloat) {
        let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = line.size()
        line.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: centerY - size.height / 2))
    }

    func startConfetti() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let piece = NSImage(size: NSSize(width: 9, height: 15), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        guard let image = piece.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        wantsLayer = true
        let emitter = CAEmitterLayer()
        emitter.frame = bounds
        emitter.emitterShape = .line
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY + 20)
        emitter.emitterSize = CGSize(width: bounds.width, height: 1)
        emitter.beginTime = CACurrentMediaTime()
        let palette: [NSColor] = [.systemPink, .systemYellow, .systemBlue, .systemGreen, .systemPurple]
        emitter.emitterCells = palette.map { color in
            let cell = CAEmitterCell()
            cell.contents = image
            cell.color = color.cgColor
            cell.birthRate = 16
            cell.lifetime = 10
            cell.velocity = 220
            cell.velocityRange = 90
            cell.emissionLongitude = -.pi / 2
            cell.emissionRange = .pi / 5
            cell.yAcceleration = -60
            cell.spin = 2
            cell.spinRange = 5
            cell.scaleRange = 0.4
            return cell
        }
        layer?.addSublayer(emitter)
    }
}
