import Domain
import Foundation
import ZIPFoundation

enum DOCXReader {
    struct Paragraph {
        let text: String
        let heading: String?
    }

    static func paragraphs(_ url: URL, heartbeat: () throws -> Void) throws -> [Paragraph] {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) }
        catch { throw LibraryError.invalidDOCX }

        let limit = 100 * 1024 * 1024
        var seen: Set<String> = []
        var expanded: UInt64 = 0
        var body: Entry?
        for (index, entry) in archive.enumerated() {
            if index.isMultiple(of: 128) { try heartbeat(); try Task.checkCancellation() }
            guard index < 10_000, entry.uncompressedSize <= UInt64(limit) - expanded else {
                throw LibraryError.extractionLimit
            }
            guard !entry.path.hasPrefix("/"), !entry.path.contains("\\"), !entry.path.contains("\0"),
                  !entry.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
                  entry.type != .symlink, seen.insert(entry.path).inserted else { throw LibraryError.invalidDOCX }
            expanded += entry.uncompressedSize
            if entry.type == .file, entry.path == "word/document.xml" { body = entry }
        }
        guard let body, seen.contains("[Content_Types].xml") else { throw LibraryError.invalidDOCX }
        var xml = Data()
        do {
            let checksum = try archive.extract(body, bufferSize: 128 * 1024) { chunk in
                try Task.checkCancellation()
                try heartbeat()
                guard chunk.count <= limit - xml.count else { throw LibraryError.extractionLimit }
                xml.append(chunk)
            }
            guard checksum == body.checksum, xml.count == body.uncompressedSize else { throw LibraryError.invalidDOCX }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LibraryError {
            throw error
        } catch {
            throw LibraryError.invalidDOCX
        }

        guard let guardText = decodeText(xml), !guardText.contains("\0"), !guardText.contains("<!DOCTYPE"),
              !guardText.contains("<!ENTITY") else { throw LibraryError.invalidDOCX }
        let parser = XMLParser(data: xml)
        let delegate = DocumentXML()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        let parsed = parser.parse()
        try Task.checkCancellation()
        guard !delegate.exceededParagraphLimit else { throw LibraryError.extractionLimit }
        guard parsed, delegate.hasDocument else { throw LibraryError.invalidDOCX }
        return delegate.paragraphs
    }
}

private final class DocumentXML: NSObject, XMLParserDelegate {
    private static let namespaces = ["http://schemas.openxmlformats.org/wordprocessingml/2006/main",
                                     "http://purl.oclc.org/ooxml/wordprocessingml/main"]

    var paragraphs: [DOCXReader.Paragraph] = []
    var hasDocument = false
    var exceededParagraphLimit = false
    private var inBody = false
    private var inParagraph = false
    private var inText = false
    private var headingStyle = false
    private var heading: String?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        if Task.isCancelled { parser.abortParsing(); return }
        guard let namespaceURI, Self.namespaces.contains(namespaceURI) else { return }
        switch name {
        case "document": hasDocument = true
        case "body": inBody = hasDocument
        case "p" where inBody:
            inParagraph = true
            headingStyle = false
            text = ""
        case "pStyle" where inParagraph:
            headingStyle = attributes.first(where: { $0.key == "val" || $0.key.hasSuffix(":val") })?.value
                .lowercased().hasPrefix("heading") == true
        case "t" where inParagraph: inText = true
        case "tab" where inParagraph: text += "\t"
        case "br" where inParagraph: text += "\n"
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { text.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let namespaceURI, Self.namespaces.contains(namespaceURI) else { return }
        switch name {
        case "t": inText = false
        case "p" where inParagraph:
            guard paragraphs.count < 30_000 else {
                exceededParagraphLimit = true
                parser.abortParsing()
                return
            }
            if headingStyle { heading = String(text.prefix(120)) }
            paragraphs.append(.init(text: text, heading: heading))
            inParagraph = false
        case "body": inBody = false
        default: break
        }
    }
}
