import AppKit

// Rebuild the app artwork with `swift Scripts/Icon.swift path/to/StudyOverlay.iconset`.
let base = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
let navy = NSColor(srgbRed: 0.02, green: 0.22, blue: 0.36, alpha: 1)
let ocean = NSColor(srgbRed: 0.02, green: 0.48, blue: 0.65, alpha: 1)
let mint = NSColor(srgbRed: 0.20, green: 0.84, blue: 0.76, alpha: 1)

func draw(_ n: Int, url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x:x, y:y, width:width, height:height), xRadius:radius, yRadius:radius)
    }
    func shadow(_ offset: CGFloat, _ blur: CGFloat) {
        let s = NSShadow()
        s.shadowBlurRadius = blur * CGFloat(n) / 1024
        s.shadowOffset = .init(width:0, height:-offset * CGFloat(n) / 1024)
        s.shadowColor = navy.withAlphaComponent(0.48)
        s.set()
    }
    let bg = rounded(100, 100, 824, 824, 188)
    NSGraphicsContext.saveGraphicsState()
    shadow(14, 23)
    navy.setFill(); bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors:[ocean,navy])!.draw(in:bg, angle:-50)
    NSColor.white.withAlphaComponent(0.24).setStroke(); bg.lineWidth = 3; bg.stroke()
    NSGraphicsContext.saveGraphicsState()
    ctx.cgContext.translateBy(x: 467,y: 558)
    ctx.cgContext.rotate(by: .pi / 13)
    let back = rounded(-231,-184,468,386,76)
    NSGradient(colors:[mint,NSColor(srgbRed:0.65,green:1,blue:0.9,alpha:1)])!.draw(in:back,angle:80)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    shadow(12,21)
    let bubble = rounded(282,308,504,374,76)
    bubble.move(to:.init(x:354,y:316))
    bubble.line(to:.init(x:354,y:242))
    bubble.curve(to:.init(x:376,y:232), controlPoint1:.init(x:354,y:227), controlPoint2:.init(x:366,y:225))
    bubble.line(to:.init(x:491,y:316))
    bubble.close()
    NSColor.white.setFill(); bubble.fill()
    NSGraphicsContext.restoreGraphicsState()
    let arrow = NSBezierPath()
    arrow.move(to:.init(x:413,y:495)); arrow.line(to:.init(x:653,y:495))
    arrow.move(to:.init(x:563,y:589)); arrow.line(to:.init(x:658,y:495)); arrow.line(to:.init(x:563,y:401))
    arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round; arrow.lineWidth=53
    ocean.setStroke(); arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to:url)
}
for n in [16,32,128,256,512] {
    for k in [1,2] {
        let name = "icon_\(n)x\(n)" + (k == 2 ? "@2x" : "") + ".png"
        try draw(n*k, url:base.appendingPathComponent(name))
    }
}
