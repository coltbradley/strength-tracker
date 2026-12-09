// The Mac app icon from the iPhone's artwork (ST-168). The iPhone icon is the
// "Stride" light variant, `native/Icon/c-stride/light.svg`, rendered full-bleed
// to `native/App/Resources/Assets.xcassets/AppIcon.appiconset/icon-light.png`
// (1024 px, on the iPhone branch until ST-149). iOS masks that square itself;
// macOS does not, so this composes it into the macOS icon body: an 824 px
// rounded rectangle centred on a transparent 1024 canvas, with the system's
// soft drop shadow, then writes every size the Mac asset catalog lists.
//
//   swift native/Mac/make-icon.swift <icon-light.png> native/Mac/Assets.xcassets/AppIcon.appiconset
//
// The PNGs it writes are generated; change the artwork (or this script), never
// the PNGs.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let artwork = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    FileHandle.standardError.write("usage: swift make-icon.swift <icon-light.png> <AppIcon.appiconset>\n".data(using: .utf8)!)
    exit(64)
}
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)

// Apple's macOS icon grid at 1024: an 824 px body, corner radius 185.4,
// 100 px all round for the shadow.
let canvas = 1024.0, body = 824.0, radius = 185.4
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func context(_ px: Int) -> CGContext {
    CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// The master, at 1024.
let master: CGImage = {
    let ctx = context(Int(canvas))
    let inset = (canvas - body) / 2
    let rect = CGRect(x: inset, y: inset, width: body, height: body)
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    // the drop shadow, cast by the body shape
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.30))
    ctx.addPath(shape)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()
    // the artwork, clipped to the body
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(artwork, in: rect)
    ctx.restoreGState()
    return ctx.makeImage()!
}()

func write(_ image: CGImage, _ name: String) {
    let url = outDir.appendingPathComponent(name) as CFURL
    let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(name)") }
}

// (points, scale) as the macOS AppIcon set lists them.
let sizes: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for (points, scale) in sizes {
    let px = points * scale
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    let ctx = context(px)
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: px, height: px))
    write(ctx.makeImage()!, name)
    images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("Contents.json"))
print("wrote \(sizes.count) icons to \(outDir.path)")
