import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale, side = CGFloat(pixels)
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        let bounds = NSRect(x: side * 0.06, y: side * 0.06, width: side * 0.88, height: side * 0.88)
        let shape = NSBezierPath(roundedRect: bounds, xRadius: side * 0.20, yRadius: side * 0.20)
        NSGradient(starting: NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.38, alpha: 1),
                   ending: NSColor(calibratedRed: 0.37, green: 0.30, blue: 0.78, alpha: 1))!.draw(in: shape, angle: 55)
        NSColor.white.withAlphaComponent(0.12).setStroke(); shape.lineWidth = max(1, side * 0.003); shape.stroke()
        let disc = NSBezierPath(ovalIn: NSRect(x: side * 0.19, y: side * 0.19, width: side * 0.62, height: side * 0.62))
        NSColor.white.withAlphaComponent(0.09).setFill(); disc.fill()
        NSColor.white.withAlphaComponent(0.17).setStroke(); disc.lineWidth = side * 0.007; disc.stroke()
        let heights: [CGFloat] = [0.15, 0.28, 0.42, 0.23, 0.34]
        for (index, height) in heights.enumerated() {
            let rect = NSRect(x: side * (0.29 + CGFloat(index) * 0.085), y: side * (0.5 - height / 2), width: side * 0.045, height: side * height)
            let bar = NSBezierPath(roundedRect: rect, xRadius: side * 0.0225, yRadius: side * 0.0225)
            NSColor.white.withAlphaComponent(0.96).setFill(); bar.fill()
        }
        image.unlockFocus()
        let tiff = image.tiffRepresentation!, bitmap = NSBitmapImageRep(data: tiff)!
        bitmap.size = NSSize(width: size, height: size)
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
