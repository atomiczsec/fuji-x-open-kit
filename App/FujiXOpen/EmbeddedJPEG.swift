import Foundation
import ImageIO
import UIKit

enum EmbeddedJPEG {
    static func image(in prefix: Data) -> UIImage? {
        let bytes = [UInt8](prefix)
        guard bytes.starts(with: [0xff, 0xd8]) else { return nil }
        var cursor = 2
        while cursor + 4 <= bytes.count, bytes[cursor] == 0xff {
            if bytes[cursor + 1] == 0xff { cursor += 1; continue }
            let marker = bytes[cursor + 1]
            if marker == 0xda || marker == 0xd9 { return nil }
            let length = Int(bytes[cursor + 2]) * 256 + Int(bytes[cursor + 3])
            let end = cursor + 2 + length
            guard length >= 2, end <= bytes.count else { return nil }
            let payload = bytes[(cursor + 4)..<end]
            if marker == 0xe1, payload.starts(with: [69, 120, 105, 102, 0, 0]) {
                if let image = thumbnail(in: Array(payload.dropFirst(6))) { return image }
            }
            cursor = end
        }
        return nil
    }

    private static func thumbnail(in tiff: [UInt8]) -> UIImage? {
        let little = tiff.starts(with: [0x49, 0x49])
        guard little || tiff.starts(with: [0x4d, 0x4d]) else { return nil }

        func integer(_ offset: Int, _ width: Int) -> Int? {
            guard offset + width <= tiff.count else { return nil }
            var value = 0
            for i in 0..<width {
                let index = little ? offset + width - 1 - i : offset + i
                value = value * 256 + Int(tiff[index])
            }
            return value
        }

        func entries(_ offset: Int) -> Range<Int>? {
            guard offset >= 8, let count = integer(offset, 2) else { return nil }
            let start = offset + 2
            let end = start + 12 * count
            guard end + 4 <= tiff.count else { return nil }
            return start..<end
        }

        func field(_ tag: Int, in entries: Range<Int>, type: Int) -> Int? {
            for entry in stride(from: entries.lowerBound, to: entries.upperBound, by: 12) {
                if integer(entry, 2) == tag, integer(entry + 2, 2) == type, integer(entry + 4, 4) == 1 {
                    return integer(entry + 8, type == 3 ? 2 : 4)
                }
            }
            return nil
        }

        guard integer(2, 2) == 42, let first = integer(4, 4), let main = entries(first),
              let next = integer(main.upperBound, 4), let thumb = entries(next),
              let offset = field(0x0201, in: thumb, type: 4), let size = field(0x0202, in: thumb, type: 4),
              size >= 4, offset + size <= tiff.count else { return nil }
        let jpeg = Data(tiff[offset..<(offset + size)])
        guard jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2) == Data([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1536,
              ] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        let orientation = field(0x0112, in: thumb, type: 3) ?? field(0x0112, in: main, type: 3) ?? 1
        let orientations: [UIImage.Orientation] = [.up, .upMirrored, .down, .downMirrored,
                                                    .leftMirrored, .right, .rightMirrored, .left]
        return UIImage(cgImage: image, scale: 1, orientation: (1...8).contains(orientation) ? orientations[orientation - 1] : .up)
    }
}
