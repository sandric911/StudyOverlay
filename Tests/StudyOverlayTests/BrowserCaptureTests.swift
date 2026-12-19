import CoreGraphics
import XCTest
@testable import StudyOverlay

final class BrowserCaptureTests: XCTestCase {
    private let pid: pid_t = 101
    private let safari = "com.apple.Safari"

    private func record(
        _ id: Int,
        owner: Int = 101, layer: Int = 0, onScreen: Bool = true, alpha: Double = 1,
        frame: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900),
        title: String = "Ejercicio"
    ) -> [String: Any] {
        [
            kCGWindowNumber as String: NSNumber(value: id),
            kCGWindowOwnerPID as String: NSNumber(value: owner),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowIsOnscreen as String: NSNumber(value: onScreen),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowBounds as String: frame.dictionaryRepresentation,
            kCGWindowName as String: title
        ]
    }

    private func select(_ records: [[String: Any]]) throws -> BrowserWindow {
        try BrowserWindow.select(in: records, pid: pid, bundleID: safari)
    }

    func testUsesFrontToBackOrderDespiteOverlayAndLargerWindowBehind() throws {
        let frame = CGRect(x: -970, y: 65, width: 880, height: 600)
        let window = try select([
            record(1, owner: 23, layer: 25), record(2, onScreen: false), record(3, alpha: 0),
            record(4, frame: frame), record(5)
        ])
        XCTAssertEqual(window.id, 4)
        XCTAssertEqual(window.frame, frame)
    }

    func testBraveChoosesFirstWindowOfActivePIDUnderForeignLayerZeroPanel() throws {
        let frame = CGRect(x: 86, y: 120, width: 900, height: 640)
        let first = record(3, frame: frame)
        let behind = record(4)
        let panel = record(1, owner: 202, frame: CGRect(x: 0, y: 0, width: 80, height: 40))
        let incomplete = [kCGWindowOwnerPID as String: NSNumber(value: 303)]
        let window = try BrowserWindow.select(in: [panel, incomplete, first, behind],
                                              pid: pid, bundleID: "com.brave.Browser")
        XCTAssertEqual(window.id, 3)
        XCTAssertEqual(window.pid, pid)
        XCTAssertEqual(window.frame, frame)
        // Appearing and disappearing foreign panels cannot invalidate the captured target.
        XCTAssertEqual(window, try BrowserWindow.select(in: [first, behind],
                                                        pid: pid, bundleID: "com.brave.Browser"))
    }

    func testRejectsForeignWindowsWhenNoNormalWindowBelongsToTheActivePID() {
        let foreign = record(1, owner: 202)
        for records in [[foreign], [foreign, record(2, layer: 25)], [foreign, record(3, onScreen: false)]] {
            XCTAssertThrowsError(try select(records)) {
                XCTAssertEqual($0 as? CaptureFailure, .noCandidate)
            }
        }
    }

    func testNeverFallsBackBehindSmallPanelOfTheActiveBrowser() {
        let panel = record(1, frame: CGRect(x: 100, y: 100, width: 70, height: 35))
        XCTAssertThrowsError(try select([record(7, owner: 202), panel, record(2)])) {
            XCTAssertEqual($0 as? CaptureFailure, .tooSmall)
        }
    }

    func testRejectsAmbiguousForegroundInsteadOfCapturingWindowBehind() {
        var noBounds = record(1)
        noBounds.removeValue(forKey: kCGWindowBounds as String)
        var noVisibility = record(1)
        noVisibility.removeValue(forKey: kCGWindowIsOnscreen as String)
        var noOwner = record(1)
        noOwner.removeValue(forKey: kCGWindowOwnerPID as String)
        let invalid = [record(1, frame: .zero), record(0), noBounds, noVisibility, noOwner, record(1, alpha: .nan)]
        for foreground in invalid {
            XCTAssertThrowsError(try select([record(7, owner: 202), foreground, record(2)])) {
                XCTAssertEqual($0 as? CaptureFailure, .noWindow)
            }
        }
        XCTAssertThrowsError(try select([]))
        XCTAssertThrowsError(try select([record(1, layer: 12)]))
    }

    func testWINDetailsUseOnlyFixedDiagnosticLabelsAndKeepTheOverlayCode() {
        let failures: [CaptureFailure] = [.noWindow, .noCandidate, .tooSmall, .windowList, .shareableList]
        XCTAssertEqual(failures.compactMap(\.detail), ["target", "none", "size", "list", "sck"])
        for failure in failures {
            XCTAssertEqual(failure.code, "WIN")
            XCTAssertEqual(CaptureFailure(rawValue: failure.code), .noWindow)
        }
        for failure in [CaptureFailure.permission, .unsupportedApp, .changed, .capture, .encoding] {
            XCTAssertNil(failure.detail)
            XCTAssertEqual(failure.code, failure.rawValue)
        }
    }

    func testRejectsUnsupportedBundleEvenWithMatchingPID() {
        for bundle in ["com.apple.finder", "com.google.Chrome.helper", "com.apple.Safari.other"] {
            XCTAssertThrowsError(try BrowserWindow.select(in: [record(1)], pid: pid, bundleID: bundle)) {
                XCTAssertEqual($0 as? CaptureFailure, .unsupportedApp)
            }
        }
    }

    func testWindowIdentityDetectsReorderingMovementAndTitleChanges() throws {
        let first = try select([record(1), record(2)])
        XCTAssertNotEqual(first, try select([record(2), record(1)]))
        XCTAssertNotEqual(first, try select([record(1, frame: first.frame.offsetBy(dx: 5, dy: 0))]))
        XCTAssertNotEqual(first, try select([record(1, title: "Página distinta")]))
        XCTAssertEqual(first, try select([record(1)]))
    }

    func testFullscreenRetinaIsBoundedAndOtherSizesKeepAspectRatio() throws {
        let full = try select([record(1)])
        XCTAssertEqual(try full.pixelSize(nativeScale: 2), CGSize(width: 2048, height: 1280))
        XCTAssertEqual(try full.pixelSize(nativeScale: 1), full.frame.size)
        let portrait = try select([record(2, frame: CGRect(x: 20, y: 15, width: 720, height: 1280))])
        XCTAssertEqual(try portrait.pixelSize(nativeScale: 2), CGSize(width: 1152, height: 2048))
        XCTAssertThrowsError(try full.pixelSize(nativeScale: 0))
        XCTAssertThrowsError(try full.pixelSize(nativeScale: .nan))
    }
}
