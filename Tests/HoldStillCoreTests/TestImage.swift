import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Small real image files, so that tests exercise real decoding.
enum TestImage {
    static let jpeg = make(.jpeg)
    static let jpegWithOneDifferentArea = make(.jpeg, markAt: 40)
    static let jpegWithGainMap = make(.jpeg, gainMap: gainMap)
    static let heic = make(.heic)
    static let heicWithGainMap = make(.heic, gainMap: gainMap)
    static let heicWithOtherGainMap = make(.heic, gainMap: Data(gainMap.reversed()))
    /// Holds an auxiliary image of a type that ImageIO doesn't know.
    static let heicWithUnknownAuxiliaryImage = renamingAuxiliaryType(in: heicWithGainMap)
    static let png = make(.png)

    private static let gainMap = Data((0..<1024).map { UInt8($0 % 251) })

    /// The same picture in a file with different embedded metadata, as Photos writes it.
    static func withRewrittenMetadata(_ data: Data) -> Data {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, CGImageSourceGetType(source)!, 1, nil)!
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataSetValueWithPath(metadata, nil, "xmp:CreatorTool" as CFString, "Photos" as CFString)
        let options = [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: true] as CFDictionary
        precondition(CGImageDestinationCopyImageSource(destination, source, options, nil))
        return output as Data
    }

    static func rotated(_ data: Data) -> Data {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, CGImageSourceGetType(source)!, 1, nil)!
        let options = [kCGImageDestinationOrientation: 6] as CFDictionary
        precondition(CGImageDestinationCopyImageSource(destination, source, options, nil))
        return output as Data
    }

    private static func renamingAuxiliaryType(in heic: Data) -> Data {
        var data = heic
        let name = data.range(of: Data("hdrgainmap".utf8))!
        data.replaceSubrange(name, with: Data("holdstill1".utf8))
        return data
    }

    private static func make(_ type: UTType, markAt mark: Int? = nil, gainMap: Data? = nil) -> Data {
        let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        for column in 0..<8 {
            context.setFillColor(red: CGFloat(column) / 8, green: 0.5, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: column * 8, y: 0, width: 8, height: 32 + column))
        }
        if let mark {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: mark, y: mark, width: 4, height: 4))
        }
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        if let gainMap {
            let description: [CFString: Any] = [
                kCGImagePropertyWidth: 32, kCGImagePropertyHeight: 32,
                kCGImagePropertyBytesPerRow: 32, kCGImagePropertyPixelFormat: kCVPixelFormatType_OneComponent8,
            ]
            let info: [CFString: Any] = [
                kCGImageAuxiliaryDataInfoData: gainMap, kCGImageAuxiliaryDataInfoDataDescription: description,
            ]
            CGImageDestinationAddAuxiliaryDataInfo(destination, kCGImageAuxiliaryDataTypeHDRGainMap, info as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
