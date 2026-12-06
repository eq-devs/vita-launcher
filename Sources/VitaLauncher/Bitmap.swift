import CoreGraphics

extension CGColorSpace {
    static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!
}

extension CGContext {
    /// An 8-bit sRGB bitmap with premultiplied alpha, the one kind the launcher draws into.
    static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: .sRGBSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
