import AppKit
import CountdownCore

/// The full-screen show of `newyear`: the time left when opened early (⌃⌘F), the last ten seconds in big digits, then the greeting with lots of confetti, in
/// moving rainbow colours.
/// It never takes the keyboard, a click closes it, and it goes away by itself.
final class NewYearOverlay {
    let deadline: Date
    private let year: Int
    private var panels: [NSPanel] = []
    private var timer: Timer?
    private var celebrating = false
    private let sound = NewYearSound()
    private var lastCount: Int?
    /// Keeps the display awake while the show is up.
    private var activity: NSObjectProtocol?
    private(set) var isClosed = false
    /// Closed before the last ten seconds, so those still open it again.
    private(set) var closedEarly = false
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
            let view = NewYearView(frame: NSRect(origin: .zero, size: screen.frame.size), scale: screen.backingScaleFactor)
            view.clicked = { [weak self] in self?.close() }
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            panels.append(panel)
        }
        sound.prepare()
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                         reason: "年越しモード")
        update()
        for panel in panels { panel.orderFrontRegardless() }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit {
        timer?.invalidate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }

    /// Ends the show. The object stays with the app, so that a click does not open it again for the same deadline.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        closedEarly = deadline.timeIntervalSinceNow > TimeInterval(NewYearRequest.countdownSeconds)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        timer?.invalidate()
        timer = nil
        sound.stop()
        for panel in panels { panel.orderOut(nil) }
        panels = []
    }

    private func update() {
        let remaining = deadline.timeIntervalSinceNow
        if remaining > 0 {
            let count = Int(ceil(remaining))
            guard count != lastCount else { return }
            lastCount = count
            sound.playCount(count)
            let long = count > NewYearRequest.countdownSeconds
            let text = !long ? "\(count)" : count >= 3600
                ? String(format: "%d:%02d:%02d", count / 3600, count / 60 % 60, count % 60)
                : String(format: "%d:%02d", count / 60, count % 60)
            for view in views { view.show(text: text, caption: "\(year)年まで", pops: !long) }
        } else if celebrating {
            if remaining < -Self.greetingSeconds { close() }
        } else if remaining < -3 {
            close() // The Mac slept through midnight; like other timers, don't celebrate late.
        } else {
            celebrating = true
            sound.playFinale()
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
    /// Rainbow behind the digits and the caption; the text is its mask.
    private let textRainbow = CAGradientLayer()
    private let digits = CATextLayer()
    private let captionLayer = CATextLayer()
    private let border = CAGradientLayer()
    private var moves: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(frame: NSRect, scale: CGFloat) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor

        border.frame = bounds
        border.type = .conic
        border.startPoint = CGPoint(x: 0.5, y: 0.5)
        border.endPoint = CGPoint(x: 0.5, y: 0)
        let ring = CAShapeLayer()
        ring.frame = bounds
        ring.path = CGPath(rect: bounds, transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor.white.cgColor
        ring.lineWidth = max(24, bounds.height * 0.035) // half of it lies outside the screen
        border.mask = ring
        layer?.addSublayer(border)

        textRainbow.frame = bounds
        textRainbow.startPoint = CGPoint(x: 0, y: 0.5)
        textRainbow.endPoint = CGPoint(x: 1, y: 0.5)
        let mask = CALayer()
        mask.frame = bounds
        for line in [digits, captionLayer] {
            line.contentsScale = scale
            line.alignmentMode = .center
            mask.addSublayer(line)
        }
        textRainbow.mask = mask
        layer?.addSublayer(textRainbow)

        // The colours travel smoothly around the screen; nothing flashes.
        let hues = (0..<12).map { NSColor(calibratedHue: CGFloat($0) / 12, saturation: 0.75, brightness: 1, alpha: 1).cgColor }
        for gradient in [border, textRainbow] {
            gradient.colors = hues + [hues[0]]
            guard moves else { continue }
            let cycle = CAKeyframeAnimation(keyPath: "colors")
            cycle.values = (0...hues.count).map { shift in (0...hues.count).map { hues[($0 + shift) % hues.count] } }
            cycle.duration = 3
            cycle.repeatCount = .infinity
            gradient.add(cycle, forKey: "rainbow")
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked?() }

    func show(text: String, caption: String, pops: Bool = true) {
        guard text != self.text || caption != self.caption else { return }
        self.text = text
        self.caption = caption
        setAccessibilityLabel("\(caption) \(text)")
        // Long times such as 1:23:45 get smaller digits to fit the width.
        let big = min(bounds.height * 0.42, bounds.width * 0.3, bounds.width * 0.9 / (CGFloat(text.count) * 0.68))
        let small = min(bounds.height * 0.08, bounds.width * 0.055)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(digits, text, .monospacedDigitSystemFont(ofSize: big, weight: .heavy), centerY: bounds.midY - small * 0.6)
        set(captionLayer, caption, .systemFont(ofSize: small, weight: .bold), centerY: bounds.midY + big * 0.62)
        CATransaction.commit()
        guard pops, moves else { return }
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 1.25
        pop.toValue = 1
        pop.duration = 0.35
        pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
        textRainbow.add(pop, forKey: "pop")
    }

    private func set(_ line: CATextLayer, _ string: String, _ font: NSFont, centerY: CGFloat) {
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white])
        let height = ceil(attributed.size().height)
        line.string = attributed
        line.frame = CGRect(x: 0, y: centerY - height / 2, width: bounds.width, height: height)
    }

    /// Rain from the top edge, and cannons that keep firing from both bottom corners.
    func startConfetti() {
        guard moves else { return }
        let piece = NSImage(size: NSSize(width: 10, height: 16), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        guard let image = piece.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let rain = emitter(image, rate: 45, speed: 260, angle: -.pi / 2, spread: .pi / 5, gravity: -80)
        rain.emitterShape = .line
        rain.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY + 20)
        rain.emitterSize = CGSize(width: bounds.width, height: 1)
        layer?.insertSublayer(rain, below: textRainbow) // the greeting stays readable
        // Fast enough to reach near the top of any screen: v² = 2gh.
        let gravity: CGFloat = 700
        let speed = sqrt(2 * gravity * bounds.height * 0.85)
        for (x, angle) in [(bounds.minX, CGFloat.pi * 0.36), (bounds.maxX, CGFloat.pi * 0.64)] {
            let cannon = emitter(image, rate: 35, speed: speed, angle: angle, spread: .pi / 9, gravity: -gravity)
            cannon.emitterPosition = CGPoint(x: x, y: bounds.minY)
            layer?.insertSublayer(cannon, below: textRainbow)
        }
    }

    private func emitter(_ image: CGImage, rate: Float, speed: CGFloat, angle: CGFloat, spread: CGFloat, gravity: CGFloat) -> CAEmitterLayer {
        let emitter = CAEmitterLayer()
        emitter.frame = bounds
        emitter.beginTime = CACurrentMediaTime()
        emitter.emitterCells = (0..<8).map { index in
            let cell = CAEmitterCell()
            cell.contents = image
            cell.color = NSColor(calibratedHue: CGFloat(index) / 8, saturation: 0.8, brightness: 1, alpha: 1).cgColor
            cell.birthRate = rate
            cell.lifetime = 7
            cell.velocity = speed
            cell.velocityRange = speed * 0.35
            cell.emissionLongitude = angle
            cell.emissionRange = spread
            cell.yAcceleration = gravity
            cell.spin = 2
            cell.spinRange = 8
            cell.scaleRange = 0.5
            return cell
        }
        return emitter
    }
}
