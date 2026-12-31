import AppKit
import Foundation

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let canvas = NSRect(x: 0, y: 0, width: size, height: size)
NSColor.clear.setFill()
canvas.fill()

let plateRect = NSRect(x: 72, y: 72, width: 880, height: 880)
let platePath = NSBezierPath(roundedRect: plateRect, xRadius: 196, yRadius: 196)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0x18 / 255.0, green: 0x7A / 255.0, blue: 0xD2 / 255.0, alpha: 1),
    NSColor(calibratedRed: 0x0B / 255.0, green: 0x4D / 255.0, blue: 0x8E / 255.0, alpha: 1),
])!
gradient.draw(in: platePath, angle: -90)

NSColor.white.setStroke()
NSColor.white.setFill()

let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 452, y: 782))
arrow.line(to: NSPoint(x: 572, y: 782))
arrow.line(to: NSPoint(x: 572, y: 504))
arrow.line(to: NSPoint(x: 724, y: 504))
arrow.line(to: NSPoint(x: 512, y: 312))
arrow.line(to: NSPoint(x: 300, y: 504))
arrow.line(to: NSPoint(x: 452, y: 504))
arrow.close()
arrow.lineWidth = 14
arrow.lineJoinStyle = .round
arrow.lineCapStyle = .round
arrow.fill()
arrow.stroke()

let baseBar = NSBezierPath(roundedRect: NSRect(x: 264, y: 206, width: 496, height: 68), xRadius: 34, yRadius: 34)
baseBar.fill()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to render icon PNG\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
try png.write(to: URL(fileURLWithPath: outputPath))
