import AppKit

/// A consumed or interrupted gesture cannot change its meaning while the pointer stays put.
struct DotDwell {
    private enum Phase {
        case ready
        case holding(start: ContinuousClock.Instant, last: ContinuousClock.Instant, showing: Bool)
        case waitingForExit
    }

    private var phase: Phase
    private(set) var progress: Double = 0

    init(placedUnderCursor: Bool = false) {
        phase = placedUnderCursor ? .waitingForExit : .ready
    }

    var isHolding: Bool {
        if case .holding = phase { return true }
        return false
    }

    mutating func presentationChanged(inside: Bool) {
        switch phase {
        case .waitingForExit: return // Keep the completed ring while onDot updates the answer.
        case .ready where !inside: return
        default: cancelUntilExit()
        }
    }

    private mutating func cancelUntilExit() {
        phase = .waitingForExit
        progress = 0
    }

    mutating func sample(inside: Bool, pressed: Bool, showing: Bool, now: ContinuousClock.Instant) -> Bool {
        guard inside else { self = DotDwell(); return false }
        guard !pressed else { cancelUntilExit(); return false }
        switch phase {
        case .waitingForExit:
            return false
        case .ready:
            phase = .holding(start: now, last: now, showing: showing)
            return false
        case let .holding(start, last, initiallyShowing):
            // Never credit time spent asleep or blocked on the main thread.
            guard initiallyShowing == showing, now >= last, now - last <= .milliseconds(200) else {
                cancelUntilExit()
                return false
            }
            progress = min(1, (now - start) / .seconds(1))
            if progress == 1 {
                phase = .waitingForExit
                return true
            }
            phase = .holding(start: start, last: now, showing: showing)
            return false
        }
    }
}

struct OverlayPlacement {
    let dot: CGRect
    let textArea: CGRect
    let right: Bool
    let top: Bool

    init(frame: CGRect, corner: String, insets: CGPoint) {
        right = corner == "bottomRight" || corner == "topRight"
        top = corner == "topRight" || corner == "topLeft"
        let radius: CGFloat = 9
        let gap: CGFloat = 3
        // Reserve room for a scroll bar and for at least one line plus the page number.
        let x = min(36 + max(0, insets.x.rounded()), max(36, frame.width - radius - gap - 128))
        let y = min(max(0, insets.y.rounded()), max(0, frame.height - 100))
        let edgeY = top ? frame.maxY - y : frame.minY + y
        let centerX = right ? frame.maxX - x : frame.minX + x
        dot = CGRect(x: centerX - radius, y: top ? edgeY - 2 * radius : edgeY,
                     width: 2 * radius, height: 2 * radius)
        let width = min(480, max(1, frame.width - x - radius - gap))
        let height = max(1, min(floor(frame.height / 3), frame.height - y))
        textArea = CGRect(x: right ? dot.minX - gap - width : dot.maxX + gap,
                          y: top ? edgeY - height : edgeY, width: width, height: height)
    }

    func textFrame(height: CGFloat) -> CGRect {
        let height = min(ceil(height), textArea.height)
        return CGRect(x: textArea.minX, y: top ? textArea.maxY - height : textArea.minY,
                      width: textArea.width, height: height)
    }

    func contains(_ point: CGPoint) -> Bool {
        hypot(point.x - dot.midX, point.y - dot.midY) <= dot.width / 2
    }
}

/// Lay out once and draw the original glyphs. No UTF-16 slicing or reflow on page changes.
@MainActor
final class HintPages {
    struct Page {
        let glyphs: NSRange
        let y: CGFloat
        let height: CGFloat
    }

    private let storage = NSTextStorage()
    private let manager = NSLayoutManager()
    private let color: NSColor
    private let right: Bool
    private let headerHeight: CGFloat
    private(set) var pages: [Page] = []
    private(set) var index = 0

    init(rows: [(String, Bool)], fontSize: CGFloat, color: NSColor, placement: OverlayPlacement) {
        self.color = color
        right = placement.right
        let style = NSMutableParagraphStyle()
        style.alignment = right ? .right : .left
        style.lineBreakMode = .byWordWrapping
        let font = NSFont.systemFont(ofSize: fontSize)
        storage.beginEditing()
        for (i, row) in rows.enumerated() {
            storage.append(NSAttributedString(string: (i == 0 ? "" : "\n") + row.0, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style,
                .underlineStyle: row.1 ? NSUnderlineStyle.single.rawValue : 0
            ]))
        }
        storage.endEditing()
        let size = placement.textArea.size
        let container = NSTextContainer(size: CGSize(width: size.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 1
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let all = manager.glyphRange(for: container)
        let totalHeight = ceil(manager.usedRect(for: container).maxY)
        guard totalHeight > size.height else {
            headerHeight = 0
            pages = [Page(glyphs: all, y: 0, height: max(1, totalHeight))]
            return
        }

        headerHeight = 15
        let available = size.height - headerHeight
        var firstGlyph = 0
        var origin: CGFloat = 0
        var bottom: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: all) { rect, _, _, glyphs, _ in
            if ceil(rect.maxY - origin) > available && glyphs.location > firstGlyph {
                self.pages.append(Page(glyphs: NSRange(location: firstGlyph, length: glyphs.location - firstGlyph),
                                       y: origin, height: ceil(bottom - origin)))
                firstGlyph = glyphs.location
                origin = rect.minY
            }
            bottom = rect.maxY
        }
        pages.append(Page(glyphs: NSRange(location: firstGlyph, length: NSMaxRange(all) - firstGlyph),
                          y: origin, height: ceil(bottom - origin)))
    }

    var height: CGFloat { headerHeight + pages[index].height }
    var number: String? { pages.count > 1 ? "\(index + 1) / \(pages.count)" : nil }

    func advance() -> Bool {
        guard index + 1 < pages.count else { return false }
        index += 1
        return true
    }

    func draw(in bounds: CGRect) {
        if let number {
            let label = NSAttributedString(string: number, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: color
            ])
            label.draw(at: CGPoint(x: right ? bounds.width - ceil(label.size().width) - 1 : 1, y: 0))
        }
        let page = pages[index]
        manager.drawGlyphs(forGlyphRange: page.glyphs, at: CGPoint(x: 0, y: headerHeight - page.y))
    }

    func restorePage(containing offset: Int) {
        if let found = pages.lastIndex(where: { characterRange(of: $0).location <= offset }) {
            index = found
        }
    }

    func characterRange(of page: Page) -> NSRange {
        manager.characterRange(forGlyphRange: page.glyphs, actualGlyphRange: nil)
    }
}
