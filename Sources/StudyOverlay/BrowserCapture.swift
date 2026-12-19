import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

struct BrowserShot {
    let data: Data
    let mimeType: String
    /// Global Quartz coordinates, in points, with the origin at the top left of the primary display.
    let frame: CGRect
    let bundleID: String
    fileprivate let source: BrowserWindow?

    init(data: Data, mimeType: String, frame: CGRect, bundleID: String, source: BrowserWindow? = nil) {
        self.data = data
        self.mimeType = mimeType
        self.frame = frame
        self.bundleID = bundleID
        self.source = source
    }
}

enum CaptureFailure: String, Error {
    case permission = "SCR"
    case unsupportedApp = "APP"
    case noWindow = "WIN"
    case changed = "CHG"
    case capture = "CAP"
    case encoding = "IMG"

    // Keep all window lookup failures under WIN in the overlay. Only these fixed
    // diagnostic labels may go into the local log, never a system error or window data.
    case noCandidate = "none"
    case tooSmall = "size"
    case windowList = "list"
    case shareableList = "sck"

    var code: String {
        switch self {
        case .noCandidate, .tooSmall, .windowList, .shareableList: return Self.noWindow.rawValue
        default: return rawValue
        }
    }

    var detail: String? {
        guard code == Self.noWindow.rawValue else { return nil }
        return self == .noWindow ? "target" : rawValue
    }

    var message: String {
        switch self {
        case .permission: return "Разрешите запись экрана в системных настройках."
        case .unsupportedApp: return "Откройте упражнение в поддерживаемом браузере."
        case .noWindow, .noCandidate, .tooSmall, .windowList, .shareableList:
            return "Не удалось определить переднее окно браузера."
        case .changed: return "Окно изменилось. Повторите запрос."
        case .capture: return "Не удалось получить снимок окна."
        case .encoding: return "Не удалось подготовить изображение."
        }
    }
}

/// Short-lived identity of the selected window. The optional title is compared only locally.
struct BrowserWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let bundleID: String
    let frame: CGRect
    private let title: String?

    static let supportedBundles: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.operasoftware.OperaAir",
        "company.thebrowser.Browser", "company.thebrowser.dia", "ru.yandex.desktop.yandex-browser",
        "com.vivaldi.Vivaldi", "app.zen-browser.zen"
    ]

    /// Keep Quartz's front-to-back order within the active browser process. A nonactivating
    /// panel in another app can be on layer zero too. Never search behind an ambiguous
    /// browser window for a different page.
    static func select(in records: [[String: Any]], pid: pid_t, bundleID: String) throws -> Self {
        guard supportedBundles.contains(bundleID), pid > 0 else { throw CaptureFailure.unsupportedApp }
        for record in records {
            guard let owner = record[kCGWindowOwnerPID as String] as? pid_t else {
                throw CaptureFailure.noWindow
            }
            guard owner == pid else { continue }
            guard let layer = record[kCGWindowLayer as String] as? Int else { throw CaptureFailure.noWindow }
            guard layer == 0 else { continue }
            guard let onScreen = record[kCGWindowIsOnscreen as String] as? Bool,
                  let alpha = record[kCGWindowAlpha as String] as? Double, (0...1).contains(alpha) else {
                throw CaptureFailure.noWindow
            }
            guard onScreen, alpha > 0 else { continue }
            guard let id = record[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID,
                  let bounds = record[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.origin.x.isFinite, frame.origin.y.isFinite,
                  frame.width.isFinite, frame.height.isFinite,
                  frame.size.width > 0, frame.size.height > 0 else {
                throw CaptureFailure.noWindow
            }
            // A tiny layer-zero window might be a browser utility panel.
            guard frame.width >= 240, frame.height >= 160 else { throw CaptureFailure.tooSmall }
            return Self(id: id, pid: pid, bundleID: bundleID, frame: frame,
                        title: record[kCGWindowName as String] as? String)
        }
        throw CaptureFailure.noCandidate
    }

    func pixelSize(nativeScale: CGFloat) throws -> CGSize {
        guard nativeScale.isFinite, nativeScale > 0 else { throw CaptureFailure.capture }
        let scale = min(nativeScale, 2048 / max(frame.width, frame.height))
        let width = (frame.width * scale).rounded()
        let height = (frame.height * scale).rounded()
        guard width >= 1, height >= 1 else { throw CaptureFailure.capture }
        return CGSize(width: width, height: height)
    }
}

@MainActor
enum BrowserCapture {
    // Freeze the target in the hotkey/mouse callback, before the first async hop.
    static func prepare() -> @MainActor () async throws -> BrowserShot {
        let selection = Result { try currentWindow() }
        return { try await capture(try selection.get()) }
    }

    private static func capture(_ target: BrowserWindow) async throws -> BrowserShot {
        try verify(target)
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            try Task.checkCancellation()
            throw CGPreflightScreenCaptureAccess() ? CaptureFailure.shareableList : .permission
        }

        let matches = content.windows.filter { $0.windowID == target.id }
        guard matches.count == 1, let window = matches.first,
              window.isOnScreen, window.isActive, window.windowLayer == 0, window.frame == target.frame,
              window.owningApplication?.processID == target.pid,
              window.owningApplication?.bundleIdentifier == target.bundleID else {
            throw CaptureFailure.changed
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let pixels = try target.pixelSize(nativeScale: CGFloat(filter.pointPixelScale))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        configuration.preservesAspectRatio = true
        configuration.scalesToFit = true
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.shouldBeOpaque = true
        if #available(macOS 14.2, *) { configuration.includeChildWindows = false }

        try verify(target)
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            try Task.checkCancellation()
            throw CGPreflightScreenCaptureAccess() ? CaptureFailure.capture : .permission
        }
        try verify(target)
        let data = try await jpegData(image)
        try verify(target)
        return BrowserShot(data: data, mimeType: "image/jpeg", frame: target.frame,
                           bundleID: target.bundleID, source: target)
    }

    /// Check again after the network round trip, without requesting another image.
    static func isFrontmost(_ shot: BrowserShot) -> Bool {
        guard let source = shot.source else { return false }
        return (try? currentWindow()) == source
    }

    private static func verify(_ expected: BrowserWindow) throws {
        try Task.checkCancellation()
        do {
            guard try currentWindow() == expected else { throw CaptureFailure.changed }
        } catch CaptureFailure.unsupportedApp {
            throw CaptureFailure.changed
        }
    }

    private static func currentWindow() throws -> BrowserWindow {
        guard let app = NSWorkspace.shared.frontmostApplication, app.isActive, !app.isHidden,
              let bundleID = app.bundleIdentifier, BrowserWindow.supportedBundles.contains(bundleID) else {
            throw CaptureFailure.unsupportedApp
        }
        guard CGPreflightScreenCaptureAccess() else { throw CaptureFailure.permission }
        guard let records = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { throw CaptureFailure.windowList }
        return try BrowserWindow.select(in: records, pid: app.processIdentifier, bundleID: bundleID)
    }

    nonisolated private static func jpegData(_ image: CGImage) async throws -> Data {
        try Task.checkCancellation()
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw CaptureFailure.encoding }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { throw CaptureFailure.encoding }
        return data as Data
    }
}
