import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Sample {
    // Same verb order as mock.html. Each group uses yo, tú, él, nosotros, vosotros, ellos.
    static let keys = [
        "tengo tienes tiene tenemos tenéis tienen", "soy eres es somos sois son",
        "vivo vives vive vivimos vivís viven", "hablo hablas habla hablamos habláis hablan",
        "voy vas va vamos vais van", "estoy estás está estamos estáis están",
        "como comes come comemos coméis comen", "hago haces hace hacemos hacéis hacen",
        "quiero quieres quiere queremos queréis quieren", "leo lees lee leemos leéis leen"
    ].flatMap { $0.split(separator: " ").map(String.init) }

    static func key(_ number: Int) -> String? {
        guard number > 0, number <= keys.count else { return nil }
        return keys[number - 1]
    }

    static var page: URL? {
        if let page = Bundle.main.url(forResource: "mock", withExtension: "html") { return page }
        let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("mock.html")
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }

    /// Match the live capture size. Decode and encode only pixels, with no EXIF or path.
    static func selectedImage(_ url: URL) async throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        let buffer = NSMutableData()
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type as String),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let dest = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Issue("IMG", "Не удалось открыть выбранное изображение.") }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Issue("IMG", "Не удалось подготовить снимок.") }
        return buffer as Data
    }

    /// The connection test sends a synthetic question, never a user's window.
    @MainActor static func picture() throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 840, pixelsHigh: 230,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw Issue.format }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        CGRect(x: 0, y: 0, width: 840, height: 230).fill()
        ("Completa en presente" as NSString).draw(at: CGPoint(x: 38, y: 152),
            withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.darkGray])
        ("Yo ______ (tener) dos hermanos." as NSString).draw(at: CGPoint(x: 38, y: 60),
            withAttributes: [.font: NSFont.systemFont(ofSize: 42, weight: .medium), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Issue.format }
        return data
    }
}
