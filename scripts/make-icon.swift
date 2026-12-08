// Draws the ClaudeStrip logo (1024×1024 PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S), flipped: false) { _ in
    // macOS-style squircle background
    let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.15, blue: 0.14, alpha: 1),
               ending: NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.07, alpha: 1))!.draw(in: bg, angle: -90)

    // Touch Bar strip
    let strip = NSRect(x: 168, y: 372, width: 688, height: 280)
    NSColor(calibratedWhite: 0.0, alpha: 1).setFill()
    NSBezierPath(roundedRect: strip, xRadius: 56, yRadius: 56).fill()
    NSColor(calibratedWhite: 1, alpha: 0.10).setStroke()
    let border = NSBezierPath(roundedRect: strip.insetBy(dx: 3, dy: 3), xRadius: 53, yRadius: 53)
    border.lineWidth = 6; border.stroke()

    // Two meters: session (top, coral) and week (bottom, green)
    let meters: [(CGFloat, NSColor, CGFloat)] = [
        (544, NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1), 0.72),
        (426, NSColor(calibratedRed: 0.36, green: 0.78, blue: 0.47, alpha: 1), 0.40),
    ]
    for (y, c, f) in meters {
        let track = NSRect(x: 236, y: y, width: 552, height: 54)
        NSColor(calibratedWhite: 1, alpha: 0.14).setFill()
        NSBezierPath(roundedRect: track, xRadius: 27, yRadius: 27).fill()
        var fill = track; fill.size.width *= f
        c.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 27, yRadius: 27).fill()
    }
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
