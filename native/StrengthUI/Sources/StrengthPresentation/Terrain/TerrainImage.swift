// The elevation tiles are lossless WebP whose colours are numbers. Read by the
// system's own decoder, and never matched to another colour space on the way.

#if canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO

public enum TerrainImage {
    public static func pixels(_ data: Data) throws -> TilePixels {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == image.height,
              // Drawn into the image's own colour space, every number stays what it is.
              let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB), space.model == .rgb
        else { throw TerrainGrid.Failure.damaged }
        let side = image.width
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { throw TerrainGrid.Failure.damaged }
        return TilePixels(side: side, rgba: rgba)
    }
}
#endif
