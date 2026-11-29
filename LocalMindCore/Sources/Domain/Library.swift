import Foundation

public enum DocumentFormat: String, CaseIterable, Codable, Sendable {
    case pdf, txt, md, markdown, docx, png, jpg, jpeg, heic, heif

    public var isImage: Bool {
        switch self {
        case .png, .jpg, .jpeg, .heic, .heif: true
        default: false
        }
    }
}

public enum DocumentStorage: String, Codable, Sendable { case imported, reference }

public struct LibraryDocument: Sendable, Identifiable, Hashable, Codable {
    public let id: DocumentID
    public let version: UUID
    public let title: String
    public let format: DocumentFormat
    public let digest: String
    public let storage: DocumentStorage

    public init(id: DocumentID, version: UUID, title: String, format: DocumentFormat, digest: String, storage: DocumentStorage = .imported) {
        self.id = id
        self.version = version
        self.title = title
        self.format = format
        self.digest = digest
        self.storage = storage
    }
}

public struct SourceLocation: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case page, paragraph, image
    }

    public let kind: Kind
    public let index: Int
    public let offset: Int
    public let length: Int
    public let region: SourceRegion?
    public let heading: String?

    public init(kind: Kind, index: Int, offset: Int, length: Int, region: SourceRegion? = nil, heading: String? = nil) {
        self.kind = kind
        self.index = index
        self.offset = offset
        self.length = length
        self.region = region
        self.heading = heading
    }
}

public struct SourceRegion: Codable, Sendable, Hashable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let orientation: Int

    public init(x: Double, y: Double, width: Double, height: Double, orientation: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.orientation = orientation
    }
}

public struct SourceExcerpt: Sendable {
    public let text: String
    public let location: SourceLocation

    public init(text: String, location: SourceLocation) {
        self.text = text
        self.location = location
    }
}

public struct SearchHit: Sendable, Identifiable, Hashable, Codable {
    public let id: Int64
    public let document: LibraryDocument
    public let text: String
    public let location: SourceLocation

    public init(id: Int64, document: LibraryDocument, text: String, location: SourceLocation) {
        self.id = id
        self.document = document
        self.text = text
        self.location = location
    }
}

public enum LibraryError: String, LocalizedError, Sendable {
    case unsupportedFormat, unreadable, oversized, encryptedPDF, invalidPDF, noText
    case storage, sourceUnavailable, duplicate, invalidDOCX, invalidImage, extractionLimit, authorization, invalidCollection

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Choose a supported document format."
        case .unreadable: "This file could not be read. Check its permissions or encoding and try again."
        case .oversized: "Choose a file under 100 MiB and, for PDFs, up to 500 pages."
        case .encryptedPDF: "Choose an unlocked copy of this PDF."
        case .invalidPDF: "This PDF could not be opened. Try exporting a fresh copy."
        case .noText: "This document contains no searchable text."
        case .storage: "The local library could not be updated. Check available disk space and try again."
        case .sourceUnavailable: "This source is missing, unavailable, or has changed. Open indexing or restore access and try again."
        case .duplicate: "A copy of this document is already in your library."
        case .invalidDOCX: "This Word document could not be read safely. Export a fresh DOCX or a PDF and try again."
        case .invalidImage: "This image could not be opened. Try exporting a fresh image."
        case .extractionLimit: "This document exceeds the extraction limits. Split it into smaller files and try again."
        case .authorization: "Local Mind could not read this location. Choose it again to restore access."
        case .invalidCollection: "Enter a unique collection name of up to 100 characters."
        }
    }
}
