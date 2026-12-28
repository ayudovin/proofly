// Draws the app icon. Run from the repository root: swift assets/make-icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()

    // Standard macOS icon body: 824 pt centered on a 1024 pt canvas.
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.42, green: 0.36, blue: 0.98, alpha: 1),
               ending: NSColor(srgbRed: 0.16, green: 0.18, blue: 0.62, alpha: 1))!.draw(in: body, angle: -90)

    // The letter P.
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 400, y: 400))
    p.line(to: NSPoint(x: 400, y: 775))
    p.line(to: NSPoint(x: 530, y: 775))
    p.appendArc(withCenter: NSPoint(x: 530, y: 665), radius: 110, startAngle: 90, endAngle: -90, clockwise: true)
    p.line(to: NSPoint(x: 400, y: 555))
    p.lineWidth = 92
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    NSColor.white.setStroke()
    p.stroke()

    // A spelling squiggle that ends in a check mark.
    let mark = NSBezierPath()
    mark.move(to: NSPoint(x: 270, y: 262))
    for i in 0..<3 {
        let x = 270 + CGFloat(i) * 96, up: CGFloat = i % 2 == 0 ? 58 : -58
        mark.curve(to: NSPoint(x: x + 96, y: 262), controlPoint1: NSPoint(x: x + 32, y: 262 + up), controlPoint2: NSPoint(x: x + 64, y: 262 + up))
    }
    mark.line(to: NSPoint(x: 612, y: 212))
    mark.line(to: NSPoint(x: 762, y: 382))
    mark.lineWidth = 58
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round
    NSColor(srgbRed: 0.35, green: 0.95, blue: 0.66, alpha: 1).setStroke()
    mark.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "Proofly-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "assets/AppIcon.icns"])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
