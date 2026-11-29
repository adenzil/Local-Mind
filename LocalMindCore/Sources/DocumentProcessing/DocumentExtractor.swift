import Domain
import Foundation
import ImageIO
import PDFKit
import Vision

struct Extraction: Sendable {
    let excerpts: [SourceExcerpt]
    var warnings = 0
}

enum DocumentExtractor {
    @concurrent static func extract(_ url: URL, format: DocumentFormat,
                                    progress: @Sendable (Int, Int) throws -> Void) async throws -> Extraction {
        try progress(0, 0)
        switch format {
        case .pdf:
            return try extractPDF(url, progress: progress)
        case .txt, .md, .markdown:
            let data = try Data(contentsOf: url)
            guard let text = decodeText(data) else { throw LibraryError.unreadable }
            var excerpts: [SourceExcerpt] = []
            var heading: String?
            var insideCode = false
            var lineIndex = 0
            var consumed = 0
            var start = text.startIndex
            let total = text.utf8.count
            while start < text.endIndex {
                if lineIndex.isMultiple(of: 128) { try progress(consumed, total) }
                let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
                let line = text[start..<end]
                if format != .txt {
                    if line.hasPrefix("```") || line.hasPrefix("~~~") { insideCode.toggle() }
                    if !insideCode, let match = line.firstMatch(of: /^#{1,6}[ \t]+(.+)/) {
                        heading = String(match.1.prefix(120))
                    }
                }
                excerpts += try chunks(String(line), kind: .paragraph, index: lineIndex, heading: heading)
                guard excerpts.count <= 30_000 else { throw LibraryError.extractionLimit }
                let next = end == text.endIndex ? end : text.index(after: end)
                consumed += text[start..<next].utf8.count
                start = next
                lineIndex += 1
            }
            try progress(total, total)
            return Extraction(excerpts: excerpts)
        case .docx:
            let paragraphs = try DOCXReader.paragraphs(url) { try progress(0, 0) }
            var excerpts: [SourceExcerpt] = []
            for (index, paragraph) in paragraphs.enumerated() {
                if index.isMultiple(of: 128) { try progress(index, paragraphs.count) }
                excerpts += try chunks(paragraph.text, kind: .paragraph, index: index, heading: paragraph.heading)
                guard excerpts.count <= 30_000 else { throw LibraryError.extractionLimit }
            }
            try progress(paragraphs.count, paragraphs.count)
            return Extraction(excerpts: excerpts)
        case .png, .jpg, .jpeg, .heic, .heif:
            try progress(0, 1)
            let (image, orientation) = try RecognizedImage.thumbnail(url)
            let excerpts = try recognize(image, kind: .image, index: 0, orientation: orientation)
            try progress(1, 1)
            return Extraction(excerpts: excerpts)
        }
    }

    private static func extractPDF(_ url: URL, progress: (Int, Int) throws -> Void) throws -> Extraction {
        guard let pdf = PDFDocument(url: url) else { throw LibraryError.invalidPDF }
        guard !pdf.isEncrypted && !pdf.isLocked else { throw LibraryError.encryptedPDF }
        guard pdf.pageCount <= 500 else { throw LibraryError.oversized }
        var excerpts: [SourceExcerpt] = []
        var warnings = 0
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            try progress(index, pdf.pageCount)
            let result: [SourceExcerpt] = try autoreleasepool {
                guard let page = pdf.page(at: index) else { return [] }
                if let text = page.string, hasReadableText(text) {
                    return try chunks(text, kind: .page, index: index)
                }
                let bounds = page.bounds(for: .mediaBox)
                let longest = max(bounds.width, bounds.height)
                guard longest.isFinite, bounds.width > 0, bounds.height > 0 else { return [] }
                let factor = 2200 / longest
                let thumbnail = page.thumbnail(of: CGSize(width: ceil(bounds.width * factor), height: ceil(bounds.height * factor)),
                                               for: .mediaBox)
                guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
                do {
                    return try recognize(image, kind: .page, index: index, orientation: page.rotation)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    return []
                }
            }
            if result.isEmpty { warnings += 1 }
            excerpts += result
            guard excerpts.count <= 30_000 else { throw LibraryError.extractionLimit }
        }
        try progress(pdf.pageCount, pdf.pageCount)
        return Extraction(excerpts: excerpts, warnings: warnings)
    }

    private static func hasReadableText(_ text: String) -> Bool {
        var visible = 0
        var unsupported = 0
        for scalar in text.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            visible += 1
            if scalar == "\u{FFFD}" || scalar.properties.generalCategory == .privateUse ||
                scalar.properties.generalCategory == .control { unsupported += 1 }
        }
        return visible > 0 && unsupported * 5 < visible && text.contains { $0.isLetter || $0.isNumber }
    }

    private static func recognize(_ image: CGImage, kind: SourceLocation.Kind, index: Int,
                                  orientation: Int) throws -> [SourceExcerpt] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        try Task.checkCancellation()

        var offset = 0
        var excerpts: [SourceExcerpt] = []
        for line in request.results ?? [] {
            guard let candidate = line.topCandidates(1).first, !candidate.string.isEmpty else { continue }
            let bounds = line.boundingBox.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !bounds.isNull, !bounds.isEmpty else { continue }
            let length = candidate.string.utf16.count
            let region = SourceRegion(x: bounds.minX, y: bounds.minY, width: bounds.width,
                                      height: bounds.height, orientation: orientation)
            excerpts.append(SourceExcerpt(text: candidate.string, location: SourceLocation(
                kind: kind, index: index, offset: offset, length: length, region: region
            )))
            offset += length + 1
        }
        return excerpts
    }

    static func chunks(_ text: String, kind: SourceLocation.Kind, index: Int, heading: String? = nil) throws -> [SourceExcerpt] {
        var result: [SourceExcerpt] = []
        var start = text.startIndex
        var offset = 0
        while start < text.endIndex {
            try Task.checkCancellation()
            var end = text.index(start, offsetBy: 1000, limitedBy: text.endIndex) ?? text.endIndex
            if end < text.endIndex {
                let lowerBound = text.index(start, offsetBy: 500)
                if let boundary = text[lowerBound..<end].lastIndex(where: \.isWhitespace) {
                    end = text.index(after: boundary)
                }
            }
            let slice = text[start..<end]
            let length = slice.utf16.count
            guard length <= 16_000 else { throw LibraryError.extractionLimit }
            if slice.contains(where: { !$0.isWhitespace && $0 != "\0" }) {
                result.append(SourceExcerpt(text: String(slice), location: SourceLocation(
                    kind: kind, index: index, offset: offset, length: length, heading: heading
                )))
            }
            start = end
            offset += length
        }
        return result
    }
}

public enum RecognizedImage {
    public static func thumbnail(_ url: URL) throws -> (CGImage, Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else {
            throw LibraryError.invalidImage
        }
        guard width <= 40_000_000 / height else { throw LibraryError.extractionLimit }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2200,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw LibraryError.invalidImage
        }
        return (image, properties[kCGImagePropertyOrientation] as? Int ?? 1)
    }
}

func decodeText(_ data: Data) -> String? {
    if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
        return String(data: data, encoding: .utf16)
    }
    return String(data: data, encoding: .utf8)
}
