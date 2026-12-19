import AppKit

/// Both panels always pass mouse events through to the underlying application.
@MainActor
final class Overlay: NSObject {
    private let textPanel = HintPanel()
    private let dotPanel = HintPanel()
    private let textView = HintView()
    private let dotView = DotView()
    private let onDot: () -> Void
    private var hoverTimer: Timer?
    var onDwellChanged: (Bool) -> Void = { _ in }
    private var dwell = DotDwell()
    private var placement: OverlayPlacement?
    private var showing = false
    private var fade: Task<Void, Never>?
    private var displayID: CGDirectDisplayID?
    private var rows: [(String, Bool)] = []
    private var fontSize: CGFloat = 10
    private var color = NSColor.hintColor("c4c4c4")
    private var corner = "bottomRight"
    private var insets = CGPoint.zero

    init(onDot: @escaping () -> Void) {
        self.onDot = onDot
        super.init()
        textPanel.contentView = textView
        textPanel.alphaValue = 0
        dotPanel.contentView = dotView
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged(_:)), name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        layout()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleCursor() }
        }
        hoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit {
        hoverTimer?.invalidate()
        fade?.cancel()
        MainActor.assumeIsolated {
            textPanel.orderOut(nil)
            dotPanel.orderOut(nil)
        }
    }

    func configure(size: Double, hex: String, corner: String, insetX: Double, insetY: Double) {
        fontSize = size.isFinite && size > 0 ? size : 10
        color = .hintColor(hex)
        self.corner = corner
        insets = CGPoint(x: insetX.isFinite ? insetX : 0, y: insetY.isFinite ? insetY : 0)
        layout()
    }

    /// Quartz window bounds are in points with the main display's top left at (0, 0).
    func target(windowFrame: CGRect) {
        guard !windowFrame.isEmpty, !windowFrame.isInfinite else { return }
        var largestArea: CGFloat = 0
        for screen in NSScreen.screens {
            guard let id = screen.hintDisplayID else { continue }
            let overlap = CGDisplayBounds(id).intersection(windowFrame)
            let area = overlap.width * overlap.height
            if area > largestArea {
                displayID = id
                largestArea = area
            }
        }
        layout()
    }

    func show(_ rows: [(String, Bool)]) {
        guard !rows.isEmpty else { hide(immediate: true); return }
        cancelPartialDwell()
        self.rows = rows
        showing = true
        textView.pages = nil
        layout()
        textPanel.orderFrontRegardless()
        animate(to: 1)
    }

    func advancePage() -> Bool {
        guard showing, let placement, let pages = textView.pages, pages.advance() else { return false }
        cancelPartialDwell()
        displayPage(pages, at: placement)
        return true
    }

    func hide(immediate: Bool) {
        cancelPartialDwell()
        showing = false
        if immediate {
            fade?.cancel()
            fade = nil
            clearText()
        } else {
            animate(to: 0)
        }
    }

    private func clearText() {
        textPanel.alphaValue = 0
        textPanel.orderOut(nil)
        rows.removeAll()
        textView.pages = nil
    }

    private func animate(to end: CGFloat) {
        // AppKit animator completions can outlive a reversal. Only this task
        // writes alpha, and cancellation is checked after every suspension.
        fade?.cancel()
        let start = textPanel.alphaValue
        if start == end {
            if end == 0 { clearText() }
            return
        }
        let began = ContinuousClock.now
        fade = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let fraction = min(1, (ContinuousClock.now - began) / .milliseconds(150))
                let eased = fraction * fraction * (3 - 2 * fraction)
                self.textPanel.alphaValue = start + (end - start) * eased
                if fraction == 1 {
                    if end == 0 { self.clearText() }
                    return
                }
                do { try await Task.sleep(for: .milliseconds(8)) }
                catch { return }
            }
        }
    }

    @objc private func screenChanged(_ notification: Notification) {
        layout()
    }

    private func layout() {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.hintDisplayID == displayID })
            ?? NSScreen.main ?? screens.first else { return }
        displayID = screen.hintDisplayID
        let next = OverlayPlacement(frame: screen.visibleFrame, corner: corner, insets: insets)
        if placement?.dot != next.dot {
            updateDwell(DotDwell(placedUnderCursor: next.contains(NSEvent.mouseLocation)))
            dotPanel.setFrame(next.dot, display: true)
        }
        placement = next
        dotPanel.orderFrontRegardless()
        guard !rows.isEmpty else { return }
        let pages = HintPages(rows: rows, fontSize: fontSize, color: color, placement: next)
        if let old = textView.pages {
            pages.restorePage(containing: old.characterRange(of: old.pages[old.index]).location)
        }
        textView.pages = pages
        displayPage(pages, at: next)
    }

    private func displayPage(_ pages: HintPages, at placement: OverlayPlacement) {
        textView.needsDisplay = true
        textPanel.setFrame(placement.textFrame(height: pages.height), display: true)
    }

    private func sampleCursor() {
        guard let placement else { return }
        let point = NSEvent.mouseLocation
        let inside = dotPanel.isVisible && placement.contains(point)
        // Poll at 15 Hz away from the dot. Restore 60 Hz on approach so leaving
        // the circle immediately clears the ring, even during a drag.
        if !placement.dot.insetBy(dx: -36, dy: -36).contains(point) {
            hoverTimer?.fireDate = Date(timeIntervalSinceNow: 1.0 / 15)
        }
        var next = dwell
        let fire = next.sample(inside: inside, pressed: inside && NSEvent.pressedMouseButtons != 0,
                               showing: showing, now: .now)
        updateDwell(next, fire: fire)
    }

    private func cancelPartialDwell() {
        var next = dwell
        // The pointer can enter between timer ticks, before the first hold sample.
        next.presentationChanged(inside: placement?.contains(NSEvent.mouseLocation) == true)
        updateDwell(next)
    }

    private func updateDwell(_ next: DotDwell, fire: Bool = false) {
        let wasHolding = dwell.isHolding
        dwell = next
        if dotView.progress != next.progress { dotView.progress = next.progress }
        // Latch before invoking client code. Keep the gesture's context alive through onDot.
        if fire { onDot() }
        if wasHolding != next.isHolding { onDwellChanged(next.isHolding) }
    }
}

private extension NSScreen {
    var hintDisplayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

private extension NSColor {
    static func hintColor(_ hex: String) -> NSColor {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "#" { value.removeFirst() }
        let rgb = (value.count == 6 ? UInt32(value, radix: 16) : nil) ?? 0xc4c4c4
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private final class HintPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        ignoresMouseEvents = true
        hasShadow = false
        animationBehavior = .none
        isFloatingPanel = true
        // Join other apps' full-screen Spaces, but keep modal panels and menus above us.
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
    }
}

private final class HintView: NSView {
    override var isFlipped: Bool { true }
    var pages: HintPages?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        pages?.draw(in: bounds)
    }
}

private final class DotView: NSView {
    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4))
        NSColor(white: 0.96, alpha: 0.94).setFill()
        dot.fill()
        NSColor(white: 0.24, alpha: 0.7).setStroke()
        dot.lineWidth = 1
        dot.stroke()
        guard progress > 0 else { return }

        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: 7.5, startAngle: 90,
                       endAngle: 90 - progress * 360, clockwise: true)
        ring.lineCapStyle = .round
        ring.lineWidth = 2.8
        ring.stroke()
        NSColor.white.setStroke()
        ring.lineWidth = 1.5
        ring.stroke()
    }
}
