// Turns each folder of numbered PNG frames into <folder>.gif (half size, 10 frames a second).
// Usage: swift scripts/make-gif.swift <frames-dir>...
import AppKit
import ImageIO
import UniformTypeIdentifiers

for dir in CommandLine.arguments.dropFirst() {
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".png") }.sorted()
    guard !files.isEmpty,
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir + ".gif") as CFURL, UTType.gif.identifier as CFString, files.count, nil)
    else { continue }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for f in files {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: dir + "/" + f) as CFURL, nil),
              let w = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int,
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                     kCGImageSourceThumbnailMaxPixelSize: w / 2] as CFDictionary)
        else { continue }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
    }
    CGImageDestinationFinalize(dest)
    print("\(dir).gif: \(files.count) frames")
}
