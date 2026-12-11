import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compares what two image files show, ignoring embedded metadata, which Photos rewrites on import.
/// Anything that can't be compared counts as different.
enum Picture {
    /// False when some of the image, such as an unfamiliar auxiliary image, can't be read.
    static func canCompare(_ data: Data) -> Bool {
        isSame(data, data)
    }

    static func isSame(_ first: Data, _ second: Data) -> Bool {
        guard let a = source(first), let b = source(second) else { return false }
        let count = CGImageSourceGetCount(a)
        let type = CGImageSourceGetType(a)
        guard isSupported(type), type == CGImageSourceGetType(b),
              count > 0, count == CGImageSourceGetCount(b),
              CGImageSourceGetPrimaryImageIndex(a) == CGImageSourceGetPrimaryImageIndex(b)
        else { return false }
        return (0..<count).allSatisfy { index in
            autoreleasepool { hasSameImage(a, b, index) && hasSameAuxiliaryData(a, b, index) }
        }
    }

    /// Photos shares the original's video with a new photo made from an identical HEIC file, so a still needs a
    /// different one. An empty "free" box at the end makes it different, and readers of the format ignore it.
    static func fileForStill(from data: Data) -> Data {
        guard let type = source(data).flatMap(CGImageSourceGetType),
              [UTType.heic, .heif].map(\.identifier).contains(type as String)
        else { return data }
        let content = withUnsafeBytes(of: UUID().uuid) { Data($0) }
        let size = withUnsafeBytes(of: UInt32(8 + content.count).bigEndian) { Data($0) }
        return data + size + Data("free".utf8) + content
    }

    static func filenameExtension(of data: Data) -> String {
        let type = source(data).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
        return type?.preferredFilenameExtension ?? "jpg"
    }

    private static func source(_ data: Data) -> CGImageSource? {
        CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    private static func isSupported(_ type: CFString?) -> Bool {
        [UTType.jpeg, .heic, .heif].map(\.identifier).contains(type as String?)
    }

    private static func hasSameImage(_ a: CGImageSource, _ b: CGImageSource, _ index: Int) -> Bool {
        guard CGImageSourceGetStatusAtIndex(a, index) == .statusComplete,
              CGImageSourceGetStatusAtIndex(b, index) == .statusComplete,
              let first = CGImageSourceCreateImageAtIndex(a, index, nil),
              let second = CGImageSourceCreateImageAtIndex(b, index, nil),
              let firstColors = first.colorSpace, let secondColors = second.colorSpace,
              let firstPixels = first.dataProvider?.data, let secondPixels = second.dataProvider?.data
        else { return false }
        return first.width == second.width
            && first.height == second.height
            && first.bitsPerComponent == second.bitsPerComponent
            && first.bitsPerPixel == second.bitsPerPixel
            && first.bytesPerRow == second.bytesPerRow
            && first.bitmapInfo == second.bitmapInfo
            && CFEqual(firstColors, secondColors)
            && orientation(a, index) == orientation(b, index)
            && hasSameAppleHDRSettings(a, b, index)
            && CFEqual(firstPixels, secondPixels)
    }

    private static func properties(_ source: CGImageSource, _ index: Int) -> NSDictionary {
        CGImageSourceCopyPropertiesAtIndex(source, index, nil) ?? [:] as NSDictionary
    }

    private static func orientation(_ source: CGImageSource, _ index: Int) -> Int {
        properties(source, index)[kCGImagePropertyOrientation] as? Int ?? 1
    }

    /// Apple's older HDR gain maps depend on two values in the maker note.
    private static func hasSameAppleHDRSettings(_ a: CGImageSource, _ b: CGImageSource, _ index: Int) -> Bool {
        let first = properties(a, index)[kCGImagePropertyMakerAppleDictionary] as? NSDictionary
        let second = properties(b, index)[kCGImagePropertyMakerAppleDictionary] as? NSDictionary
        return ["33", "48"].allSatisfy { first?[$0] as? NSNumber == second?[$0] as? NSNumber }
    }

    private static let auxiliaryTypes: Set<String> = Set([
        kCGImageAuxiliaryDataTypeDepth,
        kCGImageAuxiliaryDataTypeDisparity,
        kCGImageAuxiliaryDataTypePortraitEffectsMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte,
        kCGImageAuxiliaryDataTypeHDRGainMap,
        kCGImageAuxiliaryDataTypeISOGainMap,
    ].map { $0 as String })

    private static func hasSameAuxiliaryData(_ a: CGImageSource, _ b: CGImageSource, _ index: Int) -> Bool {
        let listed = auxiliaryList(a, index)
        guard listed == auxiliaryList(b, index) else { return false }
        let listedTypes = listed.compactMap { ($0 as? NSDictionary)?[kCGImagePropertyAuxiliaryDataType] as? String }
        for type in Set(listedTypes).union(auxiliaryTypes) {
            let first = CGImageSourceCopyAuxiliaryDataInfoAtIndex(a, index, type as CFString)
            let second = CGImageSourceCopyAuxiliaryDataInfoAtIndex(b, index, type as CFString)
            if first == nil, second == nil, !listedTypes.contains(type) {
                continue
            }
            guard let first, let second, hasSameAuxiliaryInfo(first, second) else { return false }
        }
        return true
    }

    private static func auxiliaryList(_ source: CGImageSource, _ index: Int) -> NSArray {
        let properties = CGImageSourceCopyProperties(source, nil) as NSDictionary?
        let contents = properties?[kCGImagePropertyFileContentsDictionary] as? NSDictionary
        let images = contents?[kCGImagePropertyImages] as? [NSDictionary] ?? []
        let image = images.first { $0[kCGImagePropertyImageIndex] as? Int == index }
        return image?[kCGImagePropertyAuxiliaryData] as? NSArray ?? []
    }

    private static func hasSameAuxiliaryInfo(_ first: CFDictionary, _ second: CFDictionary) -> Bool {
        let a = first as NSDictionary
        let b = second as NSDictionary
        guard let firstData = a[kCGImageAuxiliaryDataInfoData] as? Data,
              let secondData = b[kCGImageAuxiliaryDataInfoData] as? Data
        else { return false }
        return firstData == secondData
            && isEqual(a[kCGImageAuxiliaryDataInfoDataDescription], b[kCGImageAuxiliaryDataInfoDataDescription])
            && isEqual(a[kCGImageAuxiliaryDataInfoColorSpace], b[kCGImageAuxiliaryDataInfoColorSpace])
            && metadata(a) == metadata(b)
    }

    private static func isEqual(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): CFEqual(a as CFTypeRef, b as CFTypeRef)
        default: false
        }
    }

    /// The values by path. Structures only contribute their path, because their fields are listed separately.
    private static func metadata(_ info: NSDictionary) -> [String: String] {
        guard let value = info[kCGImageAuxiliaryDataInfoMetadata] else { return [:] }
        var values: [String: String] = [:]
        let options = [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
        CGImageMetadataEnumerateTagsUsingBlock(value as! CGImageMetadata, nil, options) { path, tag in
            let value = CGImageMetadataTagCopyValue(tag)
            values[path as String] = (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
            return true
        }
        return values
    }
}
