import AppKit
// Dessine l'icône d'Encoche : un Mac stylisé avec son encoche qui s'ouvre.
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let r = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.16, green: 0.17, blue: 0.24, alpha: 1),
                    NSColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1)])!.draw(in: bg, angle: -90)
// halo coloré
ctx.saveGState()
bg.addClip()
let glow = NSGradient(colors: [NSColor(red: 1, green: 0.55, blue: 0.2, alpha: 0.55), .clear])!
glow.draw(fromCenter: NSPoint(x: 512, y: 640), radius: 0, toCenter: NSPoint(x: 512, y: 640), radius: 420, options: [])
ctx.restoreGState()
// encoche « ouverte »
let notch = NSBezierPath()
let top: CGFloat = 924, w: CGFloat = 560, h: CGFloat = 300, x0 = 512 - w / 2
notch.move(to: NSPoint(x: x0 - 30, y: top))
notch.curve(to: NSPoint(x: x0, y: top - 30), controlPoint1: NSPoint(x: x0, y: top), controlPoint2: NSPoint(x: x0, y: top))
notch.line(to: NSPoint(x: x0, y: top - h + 70))
notch.curve(to: NSPoint(x: x0 + 70, y: top - h), controlPoint1: NSPoint(x: x0, y: top - h), controlPoint2: NSPoint(x: x0, y: top - h))
notch.line(to: NSPoint(x: x0 + w - 70, y: top - h))
notch.curve(to: NSPoint(x: x0 + w, y: top - h + 70), controlPoint1: NSPoint(x: x0 + w, y: top - h), controlPoint2: NSPoint(x: x0 + w, y: top - h))
notch.line(to: NSPoint(x: x0 + w, y: top - 30))
notch.curve(to: NSPoint(x: x0 + w + 30, y: top), controlPoint1: NSPoint(x: x0 + w, y: top), controlPoint2: NSPoint(x: x0 + w, y: top))
notch.close()
ctx.saveGState(); bg.addClip(); NSColor.black.setFill(); notch.fill(); ctx.restoreGState()
// trois « modules » dans l'encoche
let colors: [NSColor] = [.systemPink, .systemOrange, .systemPurple]
for (i, c) in colors.enumerated() {
    let cx = x0 + 120 + CGFloat(i) * 160
    let dot = NSBezierPath(roundedRect: NSRect(x: cx - 55, y: top - 220, width: 110, height: 110), xRadius: 30, yRadius: 30)
    c.setFill(); dot.fill()
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
