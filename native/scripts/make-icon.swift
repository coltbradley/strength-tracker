// Draws the placeholder app icon (aubergine field, an ochre barbell).
// swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) { ctx.setFillColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
func rounded(_ rect: CGRect, _ radius: CGFloat) {
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.fillPath()
}
fill(0x57, 0x41, 0x7F)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
fill(0xE6, 0xB0, 0x4A)
rounded(CGRect(x: 172, y: 472, width: 680, height: 80), 40)
for x in [232, 712] { rounded(CGRect(x: x, y: 312, width: 80, height: 400), 30) }
fill(0xFC, 0xFB, 0xFD)
for x in [332, 612] { rounded(CGRect(x: x, y: 372, width: 80, height: 280), 26) }
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
