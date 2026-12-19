import AppKit
import XCTest
@testable import StudyOverlay

final class OverlayTests: XCTestCase {
    func testOneSecondDwellTriggersOnceUntilExit() {
        let start = ContinuousClock.now
        var state = DotDwell()
        func tick(_ ms: Int, inside: Bool = true, pressed: Bool = false) -> Bool {
            state.sample(inside: inside, pressed: pressed, showing: false, now: start + .milliseconds(ms))
        }
        for i in 0...9 {
            XCTAssertFalse(tick(i * 100))
            XCTAssertEqual(state.progress, Double(i) / 10, accuracy: 0.0001)
        }
        XCTAssertFalse(tick(999))
        XCTAssertTrue(tick(1000))
        XCTAssertEqual(state.progress, 1)
        XCTAssertFalse(tick(1050, pressed: true))
        for i in 11...40 { XCTAssertFalse(tick(i * 100)) }
        XCTAssertFalse(tick(4100, inside: false))
        XCTAssertEqual(state.progress, 0)
        for i in 42...51 { XCTAssertFalse(tick(i * 100)) }
        XCTAssertTrue(tick(5200))
    }

    func testPresentationChangesBeforeFirstSampleAndImmediatelyAfterTrigger() {
        var state = DotDwell()
        let start = ContinuousClock.now
        func tick(_ i: Int, inside: Bool = true) -> Bool {
            state.sample(inside: inside, pressed: false, showing: false, now: start + .milliseconds(i * 100))
        }
        state.presentationChanged(inside: true)
        for i in 0...12 {
            XCTAssertFalse(tick(i))
            XCTAssertFalse(state.isHolding)
        }
        XCTAssertFalse(tick(13, inside: false))
        state.presentationChanged(inside: false)
        for i in 14...23 { XCTAssertFalse(tick(i)) }
        XCTAssertTrue(tick(24))
        state.presentationChanged(inside: true)
        XCTAssertEqual(state.progress, 1)
        XCTAssertFalse(tick(25))
        XCTAssertEqual(state.progress, 1)
    }

    func testChangedAnswerPressOrPauseCannotTriggerANewRequestUntilExit() {
        for interruption in ["hide", "replacement", "press", "pause", "visibility"] {
            var state = DotDwell()
            let start = ContinuousClock.now
            for i in 0...8 {
                XCTAssertFalse(state.sample(inside: true, pressed: false, showing: true,
                                            now: start + .milliseconds(100 * i)))
            }
            XCTAssertTrue(state.isHolding)
            if interruption == "replacement" || interruption == "hide" {
                state.presentationChanged(inside: true)
                XCTAssertFalse(state.isHolding)
            }
            let resume = start + .milliseconds(interruption == "pause" ? 3500 : 900)
            let visible = interruption != "hide" && interruption != "visibility"
            for i in 0...18 {
                XCTAssertFalse(state.sample(inside: true, pressed: interruption == "press" && i == 0,
                                            showing: visible, now: resume + .milliseconds(100 * i)))
                XCTAssertFalse(state.isHolding)
                XCTAssertEqual(state.progress, 0)
            }
            XCTAssertFalse(state.sample(inside: false, pressed: false, showing: visible, now: resume + .seconds(2)))
            XCTAssertFalse(state.sample(inside: true, pressed: false, showing: visible, now: resume + .seconds(3)))
            XCTAssertTrue(state.isHolding)
        }
    }

    func testPlacedUnderStationaryPointerRequiresExitAndPartialExitResetsProgress() {
        var state = DotDwell(placedUnderCursor: true)
        let start = ContinuousClock.now
        func tick(_ i: Int, inside: Bool = true) -> Bool {
            state.sample(inside: inside, pressed: false, showing: false, now: start + .milliseconds(i * 100))
        }
        for i in 0...15 {
            XCTAssertFalse(tick(i))
            XCTAssertFalse(state.isHolding)
        }
        XCTAssertFalse(tick(16, inside: false))
        for i in 17...25 { XCTAssertFalse(tick(i)) }
        XCTAssertTrue(state.isHolding)
        XCTAssertFalse(tick(26, inside: false))
        XCTAssertFalse(state.isHolding)
        XCTAssertEqual(state.progress, 0)
        for i in 27...36 { XCTAssertFalse(tick(i)) }
        XCTAssertTrue(tick(37))
        XCTAssertFalse(state.isHolding)
    }

    func testPlacementAtAllCornersUsesVisibleFrameAndCircularHitArea() {
        let frame = CGRect(x: -1412, y: 58, width: 1400, height: 840)
        for corner in ["bottomLeft", "bottomRight", "topLeft", "topRight"] {
            let layout = OverlayPlacement(frame: frame, corner: corner, insets: .zero)
            let dot = layout.dot
            XCTAssertEqual(dot.size, CGSize(width: 18, height: 18))
            XCTAssertTrue(layout.contains(CGPoint(x: dot.midX, y: dot.midY)))
            XCTAssertFalse(layout.contains(dot.origin))
            XCTAssertEqual(corner.hasSuffix("Right") ? frame.maxX - dot.midX : dot.midX - frame.minX, 36)
            for height: CGFloat in [12, 250, 12_000] {
                let text = layout.textFrame(height: height)
                XCTAssertEqual(text.width, 480)
                XCTAssertLessThanOrEqual(text.height, frame.height / 3)
                XCTAssertTrue(frame.contains(text))
                XCTAssertEqual(layout.right ? dot.minX - text.maxX : text.minX - dot.maxX, 3)
                XCTAssertEqual(layout.top ? text.maxY : text.minY, layout.top ? frame.maxY : frame.minY)
            }
            let shifted = OverlayPlacement(frame: frame, corner: corner, insets: CGPoint(x: 1500, y: 1200))
            XCTAssertTrue(frame.contains(shifted.dot))
            XCTAssertTrue(frame.contains(shifted.textArea))
        }
    }

    @MainActor
    func testShortAnswerHasNoPageHeader() async {
        let layout = OverlayPlacement(frame: CGRect(x: 0, y: 0, width: 1000, height: 720),
                                      corner: "bottomRight", insets: .zero)
        let answer = HintPages(rows: [("1 → estás", true)], fontSize: 10, color: .white, placement: layout)
        XCTAssertNil(answer.number)
        XCTAssertFalse(answer.advance())
        XCTAssertLessThan(answer.height, 18)
    }

    @MainActor
    func testLargeUnicodeAnswerIsLosslessAndKeepsStableAnchorAcrossPages() async throws {
        let layout = OverlayPlacement(frame: CGRect(x: 0, y: 32, width: 1280, height: 720),
                                      corner: "bottomRight", insets: .zero)
        let rows = [(String(repeating: "sinEspacios", count: 1800), false),
                    (String(repeating: "👩🏽‍💻é👨‍👨‍👧‍👦a\u{301}🇪🇸", count: 1200), true),
                    (String(repeating: "一 строка\n", count: 150), false), ("Último.", true)]
        let source = rows.map(\.0).joined(separator: "\n")
        let answer = HintPages(rows: rows, fontSize: 10, color: .white, placement: layout)
        XCTAssertGreaterThan(answer.pages.count, 10)
        var offset = 0
        repeat {
            let range = answer.characterRange(of: answer.pages[answer.index])
            XCTAssertEqual(range.location, offset)
            XCTAssertGreaterThan(range.length, 0)
            let end = NSMaxRange(range)
            let text = source as NSString
            XCTAssertEqual(NSMaxRange(text.rangeOfComposedCharacterSequence(at: end - 1)), end)
            offset = end
            XCTAssertEqual(answer.number, "\(answer.index + 1) / \(answer.pages.count)")
            XCTAssertLessThanOrEqual(answer.height, layout.textArea.height)
            let page = layout.textFrame(height: answer.height)
            XCTAssertEqual(page.minY, layout.dot.minY)
            XCTAssertEqual(page.maxX + 3, layout.dot.minX)
        } while answer.advance()
        XCTAssertEqual(offset, source.utf16.count)
        XCTAssertFalse(answer.advance())
        XCTAssertEqual(answer.index, answer.pages.count - 1)
    }
}
