// Renders docs/brand/bije-logo.svg onto a centred, opaque, white 1024x1024 app icon.
// Usage: swift ios/scripts/make-appicon.swift <input.svg> <output.png> [mark|full]
//   mark (default): only the blue "B" speech-bubble mark, the dark "Bije" wordmark is dropped
//                   (unreadable at home-screen size).
//   full:           the whole logo, wordmark included.
import AppKit
import CoreGraphics

let side = 1024
let contentFraction = 0.62      // the logo's longest side takes 62% of the icon
let alphaThreshold: UInt8 = 40  // ignore the SVG's faint anti-aliasing fringe when measuring

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

func rgbaContext(width: Int, height: Int) -> CGContext {
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("cannot create context") }
    return ctx
}

/// Bounding box (in top-left-origin pixel coordinates) of pixels matching `isInk`.
func inkBounds(_ ctx: CGContext, isInk: (UInt8, UInt8, UInt8, UInt8) -> Bool) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
    let w = ctx.width, h = ctx.height
    let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            if isInk(p[i], p[i + 1], p[i + 2], p[i + 3]) {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
    }
    return maxX < 0 ? nil : (minX, minY, maxX, maxY)
}

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else { fail("usage: make-appicon.swift <input.svg> <output.png> [mark|full]") }
let mode = args.count == 4 ? args[3] : "mark"
guard mode == "mark" || mode == "full" else { fail("mode must be mark or full") }
// Premultiplied RGBA: the mark is the blue ink (blue clearly above red), the wordmark is near-black.
func isLogoInk(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> Bool {
    guard a >= alphaThreshold else { return false }
    return mode == "full" || Int(b) > Int(r) + 60
}
guard let svg = NSImage(contentsOf: URL(fileURLWithPath: args[1])), svg.size.width > 0 else { fail("cannot load \(args[1])") }

// 1. Rasterise the whole SVG canvas at 2x and find where the logo really is (it is off-centre in the canvas).
let scale = 2.0
let canvasW = Int(svg.size.width * scale), canvasH = Int(svg.size.height * scale)
let raster = rgbaContext(width: canvasW, height: canvasH)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: raster, flipped: false)
svg.draw(in: NSRect(x: 0, y: 0, width: canvasW, height: canvasH))
NSGraphicsContext.restoreGraphicsState()
guard let logoBox = inkBounds(raster, isInk: isLogoInk) else { fail("the SVG rendered no visible pixels") }
guard let full = raster.makeImage(),
      let cropped = full.cropping(to: CGRect(x: logoBox.minX, y: logoBox.minY,
                                             width: logoBox.maxX - logoBox.minX + 1,
                                             height: logoBox.maxY - logoBox.minY + 1)) else { fail("crop failed") }

// 2. Draw the cropped logo centred on an opaque white square.
let icon = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
icon.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
icon.fill(CGRect(x: 0, y: 0, width: side, height: side))
let fit = Double(side) * contentFraction / Double(max(cropped.width, cropped.height))
let drawW = Double(cropped.width) * fit, drawH = Double(cropped.height) * fit
icon.interpolationQuality = .high
icon.draw(cropped, in: CGRect(x: (Double(side) - drawW) / 2, y: (Double(side) - drawH) / 2, width: drawW, height: drawH))

// 3. Verify: the non-white pixels must be centred (±3 px) with a margin on every side.
guard let inkBox = inkBounds(icon, isInk: { r, g, b, _ in Int(r) + Int(g) + Int(b) < 3 * 235 }) else { fail("icon is blank") }
let left = inkBox.minX, right = side - 1 - inkBox.maxX, top = inkBox.minY, bottom = side - 1 - inkBox.maxY
print("logo bounds in icon: x \(inkBox.minX)...\(inkBox.maxX), y \(inkBox.minY)...\(inkBox.maxY); margins L\(left) R\(right) T\(top) B\(bottom)")
guard abs(left - right) <= 3, abs(top - bottom) <= 3 else { fail("logo is not centred") }
guard min(left, right, top, bottom) >= 100 else { fail("logo touches the edge (margin < 100 px)") }

// 4. Write the PNG (no alpha channel: App Store icons must be opaque).
let out = URL(fileURLWithPath: args[2])
guard let dest = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil) else { fail("cannot write \(args[2])") }
CGImageDestinationAddImage(dest, icon.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { fail("PNG encoding failed") }
print("wrote \(out.path) (\(side)x\(side), opaque)")
