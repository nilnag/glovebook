import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ReceiptImageError: Error, Sendable, Equatable {
    case emptyInput
    case inputTooLarge(bytes: Int, maximum: Int)
    case tooManyPixels(width: Int, height: Int)
    /// The bytes are not a complete image that this device can read.
    case unreadableImage
    case encodingFailed
    /// The new file still held private metadata, so it was thrown away.
    case sensitiveMetadataSurvived
}

extension ReceiptImageError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .inputTooLarge(_, let maximum):
            "This photo is too large. Choose one under \(maximum / (1024 * 1024)) MB."
        case .tooManyPixels: "This photo has too many pixels. Choose a smaller one."
        case .emptyInput, .unreadableImage: "This photo is damaged or in a format Glovebook cannot read. Try another one."
        case .encodingFailed: "This photo could not be made small enough to save. Try another one."
        case .sensitiveMetadataSurvived:
            "Private details, such as location, could not be removed from this photo, so it was not saved."
        }
    }
}

public struct ProcessedReceipt: Sendable, Equatable {
    public let jpegData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
}

/// Turns any photo into a small JPEG that holds pixels and a color profile, and nothing else.
public enum ReceiptImageProcessor: Sendable {
    public static let maximumInputBytes = 32 * 1024 * 1024
    public static let defaultMaxLongEdge = 1_600
    public static let defaultTargetMaxBytes = 300 * 1024

    /// Blocks small files that unpack into enormous bitmaps. The largest phone cameras take 200 megapixels.
    private static let maximumPixelCount = 250_000_000
    private static let minimumLongEdge = 64
    private static let qualitySteps: [Double] = [0.85, 0.75, 0.65, 0.55, 0.45, 0.35]

    /// Applies the photo's rotation, then lowers quality first and size second until the JPEG fits.
    public static func sanitizeAndCompress(
        _ rawData: Data, maxLongEdge: Int = defaultMaxLongEdge, targetMaxBytes: Int = defaultTargetMaxBytes
    ) throws -> ProcessedReceipt {
        guard !rawData.isEmpty else { throw ReceiptImageError.emptyInput }
        guard rawData.count <= maximumInputBytes else {
            throw ReceiptImageError.inputTooLarge(bytes: rawData.count, maximum: maximumInputBytes)
        }

        let decoded = try decode(rawData, maxLongEdge: max(1, maxLongEdge))
        var longEdge = max(decoded.width, decoded.height)
        while true {
            let bitmap = try opaqueBitmap(from: decoded, longEdge: longEdge)
            for quality in qualitySteps {
                let jpeg = try encode(bitmap, quality: quality)
                if jpeg.count <= targetMaxBytes { return try verified(jpeg) }
            }
            let smaller = longEdge * 4 / 5
            guard smaller >= minimumLongEdge else { throw ReceiptImageError.encodingFailed }
            longEdge = smaller
        }
    }

    /// Says whether an image holds anything beyond the technical values needed to display it.
    /// Unreadable data counts as sensitive, because it cannot be shown to be clean.
    public static func containsSensitiveMetadata(_ imageData: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, noCacheOptions) else { return true }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return true }

        var dictionaries = [CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]]
        for index in 0..<count {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] else {
                return true
            }
            dictionaries.append(properties)
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil), hasSensitiveTag(metadata) {
                return true
            }
        }
        if dictionaries.contains(where: hasSensitiveProperty) { return true }

        // ImageIO does not report JPEG comments, so look for them in the file itself.
        guard isJPEG(imageData) else { return false }
        guard let segments = jpegHeaderSegments(imageData) else { return true }
        return segments.contains { $0.marker == JPEGMarker.comment }
    }

    // MARK: Decode and draw

    private static var noCacheOptions: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    private static func decode(_ data: Data, maxLongEdge: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, noCacheOptions),
              CGImageSourceGetCount(source) > 0
        else { throw ReceiptImageError.unreadableImage }
        guard !isCutOffJPEG(data) else { throw ReceiptImageError.unreadableImage }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard CGImageSourceGetStatusAtIndex(source, index) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { throw ReceiptImageError.unreadableImage }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= maximumPixelCount else {
            throw ReceiptImageError.tooManyPixels(width: width, height: height)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxLongEdge, max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw ReceiptImageError.unreadableImage
        }
        return image
    }

    /// Draws on white in sRGB, so transparent scans do not turn black and no source data is carried over.
    private static func opaqueBitmap(from image: CGImage, longEdge: Int) throws -> CGImage {
        let scale = min(1, Double(longEdge) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw ReceiptImageError.encodingFailed }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        guard let bitmap = context.makeImage() else { throw ReceiptImageError.encodingFailed }
        return bitmap
    }

    // MARK: Encode and verify

    private static func encode(_ image: CGImage, quality: Double) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw ReceiptImageError.encodingFailed }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination),
              let stripped = strippingMetadataSegments(from: output as Data)
        else { throw ReceiptImageError.encodingFailed }
        return stripped
    }

    /// Reopens the finished file. Anything unexpected throws, so an unchecked file is never saved.
    private static func verified(_ jpeg: Data) throws -> ProcessedReceipt {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, noCacheOptions),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, noCacheOptions)
        else { throw ReceiptImageError.encodingFailed }
        guard !containsSensitiveMetadata(jpeg) else { throw ReceiptImageError.sensitiveMetadataSurvived }
        return ProcessedReceipt(jpegData: jpeg, pixelWidth: image.width, pixelHeight: image.height)
    }

    // MARK: Metadata rules

    /// Values that describe how to display the pixels. Every other Exif or TIFF value counts as sensitive.
    private static let harmlessExifKeys: Set<String> = [
        "PixelXDimension", "PixelYDimension", "ColorSpace", "ExifVersion", "FlashPixVersion", "FlashpixVersion",
        "ComponentsConfiguration", "CompressedBitsPerPixel",
    ]
    private static let harmlessTIFFKeys: Set<String> = [
        "Orientation", "XResolution", "YResolution", "ResolutionUnit", "Compression", "PhotometricInterpretation",
        "ImageWidth", "ImageLength", "BitsPerSample", "SamplesPerPixel", "PlanarConfiguration", "YCbCrPositioning",
        "TileWidth", "TileLength",
    ]
    private static let harmlessPNGKeys: Set<String> = [
        "Gamma", "InterlaceType", "sRGBIntent", "Chromaticities", "XPixelsPerMeter", "YPixelsPerMeter",
        "PixelsAspectRatio",
    ]
    /// Container dictionaries that only hold layout values.
    private static let harmlessDictionaries: Set<String> = ["{JFIF}", "{GIF}", "{HEICS}", "{FileContents}"]

    private static func hasSensitiveProperty(_ properties: [String: Any]) -> Bool {
        properties.contains { key, value in
            // Nested dictionaries have names such as "{GPS}". Plain keys are sizes, depth, and color profile.
            guard key.hasPrefix("{"), let nested = value as? [String: Any], !nested.isEmpty else { return false }
            let keys = Set(nested.keys)
            switch key {
            case "{Exif}": return !keys.isSubset(of: harmlessExifKeys)
            case "{TIFF}": return !keys.isSubset(of: harmlessTIFFKeys)
            case "{PNG}": return !keys.isSubset(of: harmlessPNGKeys)
            default: return !harmlessDictionaries.contains(key)
            }
        }
    }

    /// Checks XMP as well, which can hold location and author details that the property lists leave out.
    private static func hasSensitiveTag(_ metadata: CGImageMetadata) -> Bool {
        let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
        return tags.contains { tag in
            guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
                  let name = CGImageMetadataTagCopyName(tag) as String?
            else { return true }
            switch prefix {
            case "exif": return !harmlessExifKeys.contains(name)
            case "tiff": return !harmlessTIFFKeys.contains(name)
            default: return true
            }
        }
    }

    // MARK: JPEG segments

    private enum JPEGMarker {
        static let startOfImage: UInt8 = 0xD8
        static let endOfImage: UInt8 = 0xD9
        static let startOfScan: UInt8 = 0xDA
        static let comment: UInt8 = 0xFE
        static let applicationData: ClosedRange<UInt8> = 0xE0...0xEF
    }

    private struct JPEGSegment {
        let marker: UInt8
        /// The whole segment, including its marker and length bytes.
        let range: Range<Int>
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.starts(with: [0xFF, JPEGMarker.startOfImage])
    }

    /// Lists the segments before the pixel data, or returns nil for a damaged header.
    private static func jpegHeaderSegments(_ data: Data) -> [JPEGSegment]? {
        guard isJPEG(data) else { return nil }
        var segments: [JPEGSegment] = []
        var position = data.startIndex + 2
        while position + 3 < data.endIndex {
            guard data[position] == 0xFF else { return nil }
            let marker = data[position + 1]
            if marker == 0xFF { // Padding before a marker.
                position += 1
                continue
            }
            if marker == JPEGMarker.startOfScan { return segments }
            let end = position + 2 + (Int(data[position + 2]) << 8 | Int(data[position + 3]))
            guard end >= position + 4, end <= data.endIndex else { return nil }
            segments.append(JPEGSegment(marker: marker, range: position..<end))
            position = end
        }
        return nil
    }

    /// ImageIO fills the missing part of a cut-off JPEG with gray instead of failing, so look for the end marker.
    private static func isCutOffJPEG(_ data: Data) -> Bool {
        guard let segments = jpegHeaderSegments(data) else { return false }
        let pixelStart = segments.last?.range.upperBound ?? data.startIndex + 2
        return data.range(of: Data([0xFF, JPEGMarker.endOfImage]), in: pixelStart..<data.endIndex) == nil
    }

    /// Removes comments and every application segment except those that affect how pixels are shown.
    /// ImageIO adds an Exif segment of its own, so leaving metadata out of the options is not enough.
    private static func strippingMetadataSegments(from jpeg: Data) -> Data? {
        guard let segments = jpegHeaderSegments(jpeg) else { return nil }
        var result = Data(jpeg.prefix(2))
        for segment in segments where isNeededForDisplay(segment, in: jpeg) { result.append(jpeg[segment.range]) }
        result.append(jpeg[(segments.last?.range.upperBound ?? jpeg.startIndex + 2)...])
        return result
    }

    private static func isNeededForDisplay(_ segment: JPEGSegment, in data: Data) -> Bool {
        if segment.marker == JPEGMarker.comment { return false }
        guard JPEGMarker.applicationData.contains(segment.marker) else { return true }
        let body = data[(segment.range.lowerBound + 4)..<segment.range.upperBound]
        switch segment.marker {
        case 0xE0: return body.starts(with: Data("JFIF\0".utf8))
        case 0xE2: return body.starts(with: Data("ICC_PROFILE\0".utf8))
        case 0xEE: return body.starts(with: Data("Adobe".utf8))
        default: return false
        }
    }
}
