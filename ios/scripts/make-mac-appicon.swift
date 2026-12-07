// Turns the iPhone app icon (a full-bleed 1024x1024 square, the system rounds it) into the Mac's:
// the artwork in a rounded square inset in a transparent canvas, with a soft shadow, following the
// macOS icon grid (824 pt body in 1024, corner radius about 185). Writes the sizes macOS asks for.
// Usage: swift ios/scripts/make-mac-appicon.swift <ios-icon.png> <appiconset-dir>
import AppKit
import CoreGraphics

let canvas: CGFloat = 1024
let body: CGFloat = 824
let cornerRadius: CGFloat = 185.4

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: make-mac-appicon.swift <ios-icon.png> <appiconset-dir>") }
guard let source = NSImage(contentsOfFile: arguments[1]),
      let sourceImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("cannot read \(arguments[1])")
}
let outputDirectory = URL(fileURLWithPath: arguments[2], isDirectory: true)

/// The 1024 master, drawn once; smaller sizes are drawn from it with high-quality interpolation.
func master() -> CGImage {
    let side = Int(canvas)
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("no context") }
    let inset = (canvas - body) / 2
    let rect = CGRect(x: inset, y: inset + 10, width: body, height: body)   // a little above centre, under its shadow
    let shape = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    // Shadow under the body (macOS icons sit on a soft drop shadow).
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    context.addPath(shape)
    context.setFillColor(NSColor.white.cgColor)
    context.fillPath()
    context.restoreGState()
    // The iPhone artwork clipped to the rounded square.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    context.interpolationQuality = .high
    context.draw(sourceImage, in: rect)
    context.restoreGState()
    guard let image = context.makeImage() else { fail("no image") }
    return image
}

func resized(_ image: CGImage, to side: Int) -> CGImage {
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("no context") }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let result = context.makeImage() else { fail("no image") }
    return result
}

func write(_ image: CGImage, to url: URL) {
    let representation = NSBitmapImageRep(cgImage: image)
    guard let data = representation.representation(using: .png, properties: [:]) else { fail("no png") }
    do { try data.write(to: url) } catch { fail("cannot write \(url.path): \(error)") }
}

let big = master()
for side in [16, 32, 64, 128, 256, 512, 1024] {
    let name = "AppIcon-mac-\(side).png"
    write(side == 1024 ? big : resized(big, to: side), to: outputDirectory.appendingPathComponent(name))
    print("wrote \(name)")
}
