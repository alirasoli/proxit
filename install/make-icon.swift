import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let side: CGFloat = 1024

let image = NSImage(size: NSSize(width: side, height: side))
image.lockFocus()
guard let context = NSGraphicsContext.current?.cgContext else {
    exit(1)
}

context.clear(CGRect(x: 0, y: 0, width: side, height: side))

let inset: CGFloat = 66
let rect = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
let radius: CGFloat = 222
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 42
shadow.shadowOffset = NSSize(width: 0, height: -18)
shadow.set()
NSColor(srgbRed: 0.25, green: 0.22, blue: 0.62, alpha: 1).setFill()
path.fill()

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.53, green: 0.44, blue: 1.0, alpha: 1),
    NSColor(srgbRed: 0.20, green: 0.62, blue: 1.0, alpha: 1),
    NSColor(srgbRed: 0.10, green: 0.78, blue: 0.93, alpha: 1),
], atLocations: [0.0, 0.58, 1.0], colorSpace: .sRGB)!
gradient.draw(in: path, angle: -58)

NSGraphicsContext.saveGraphicsState()
path.addClip()
let highlight = NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.30),
    NSColor.white.withAlphaComponent(0.0),
])
highlight?.draw(in: NSBezierPath(ovalIn: CGRect(x: -120, y: side * 0.52, width: side * 1.1, height: side * 0.8)), relativeCenterPosition: .zero)
NSGraphicsContext.restoreGraphicsState()

NSColor.white.withAlphaComponent(0.30).setStroke()
path.lineWidth = 5
path.stroke()

let symbolConfig = NSImage.SymbolConfiguration(pointSize: 470, weight: .bold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white]))
if let symbol = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil)?
    .withSymbolConfiguration(symbolConfig) {
    let target = NSSize(width: 470, height: 470)
    let origin = NSPoint(x: (side - target.width) / 2, y: (side - target.height) / 2 - 6)
    let symbolShadow = NSShadow()
    symbolShadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    symbolShadow.shadowBlurRadius = 22
    symbolShadow.shadowOffset = NSSize(width: 0, height: -10)
    NSGraphicsContext.saveGraphicsState()
    symbolShadow.set()
    symbol.draw(in: NSRect(origin: origin, size: target))
    NSGraphicsContext.restoreGraphicsState()
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let data = rep.representation(using: .png, properties: [:]) else {
    exit(1)
}
try data.write(to: URL(fileURLWithPath: output))
