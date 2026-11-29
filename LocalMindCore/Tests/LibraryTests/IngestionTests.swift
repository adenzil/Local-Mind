import CoreGraphics
import CoreText
import DocumentProcessing
import Domain
import Foundation
import ImageIO
import Persistence
import Testing
import UniformTypeIdentifiers

@Suite struct IngestionTests {
    @Test func pendingImportResumesAndPublishesOnlyAfterProcessing() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "recovery.md")
        try Data("# Monitoring\nRecord TIDE-203 has been recovered.\n```\n# preserved code\n```".utf8).write(to: url)
        let first = try ManagedLibrary(root: root)
        let document = try await first.enqueue(url)
        #expect(try await first.search("TIDE-203").isEmpty)
        await #expect(throws: LibraryError.duplicate) { try await first.enqueue(url) }

        let restarted = try ManagedLibrary(root: root)
        #expect(try await restarted.jobs().first?.state == .pending)
        #expect(try await restarted.runNextJob())
        let hit = try #require(try await restarted.search("TIDE-203").first)
        #expect(hit.document == document)
        #expect(hit.location.heading == "Monitoring")
        #expect(try await restarted.jobs().first?.state == .completed)
    }

    @Test func expiredLeasesCannotPublishAndCancellationIsDurable() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appending(path: "fixture.sqlite")
        let old = Date(timeIntervalSince1970: 2_000)
        let first = try LibraryStore(url: db)
        let document = LibraryDocument(id: DocumentID(), version: UUID(), title: "Fiction", format: .txt, digest: "test")
        try first.queue(document, now: old)
        let interrupted = try #require(try first.claim(now: old))
        try first.beginCommit(interrupted, now: old)
        #expect(try first.documents().isEmpty)
        let restarted = try LibraryStore(url: db)
        let resumed = try #require(try restarted.claim(now: old.addingTimeInterval(91)))
        #expect(resumed.job.attempts == 2)
        let excerpt = SourceExcerpt(text: "Fictional test passage", location: .init(kind: .paragraph, index: 0, offset: 0, length: 22))
        #expect(throws: CancellationError.self) {
            try first.publish(interrupted, parser: "test", excerpts: [excerpt], warnings: 0, now: old.addingTimeInterval(91))
        }
        try restarted.cancel(document.id)
        #expect(throws: CancellationError.self) { try restarted.beginCommit(resumed, now: old.addingTimeInterval(91)) }
        #expect(try restarted.documents().isEmpty)
        #expect(try first.jobs().first?.state == .cancelled)
    }

    @Test func transientErrorsBackOffAndCanBeRetried() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(url: root.appending(path: "retry.sqlite"))
        let start = Date(timeIntervalSince1970: 10_000)
        let document = LibraryDocument(id: DocumentID(), version: UUID(), title: "Fiction", format: .txt, digest: "retry")
        try store.queue(document, now: start)
        let first = try #require(try store.claim(now: start))
        try store.fail(first, error: .storage, now: start)
        #expect(try store.claim(now: start.addingTimeInterval(1)) == nil)
        let second = try #require(try store.claim(now: start.addingTimeInterval(2)))
        try store.fail(second, error: .storage, now: start.addingTimeInterval(2))
        let third = try #require(try store.claim(now: start.addingTimeInterval(6)))
        try store.fail(third, error: .storage, now: start.addingTimeInterval(6))
        #expect(try store.jobs().first?.canRetry == true)
        try store.retry(document.id, now: start.addingTimeInterval(9))
        #expect(try store.claim(now: start.addingTimeInterval(9))?.job.attempts == 1)
    }

    @Test func extractsDOCXParagraphAndRejectsDeclarations() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try #require(Bundle.module.url(forResource: "fictional-permits", withExtension: "docx", subdirectory: "Fixtures"))
        let bad = try #require(Bundle.module.url(forResource: "broken-permits", withExtension: "docx", subdirectory: "Fixtures"))
        let library = try ManagedLibrary(root: root)
        _ = try await library.importFile(good)
        let hit = try #require(try await library.search("BOREAL-103").first)
        #expect(hit.location.kind == .paragraph)
        #expect(hit.location.index == 1)
        #expect(hit.location.heading == "Harbour permits")
        await #expect(throws: LibraryError.invalidDOCX) { try await library.importFile(bad) }
        #expect(try await library.documents().count == 1)
    }

    @Test func mixedPDFAndImageOCRRetainSourceRegions() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try scannedTextImage()
        let pdf = root.appending(path: "mixed.pdf")
        try mixedFixture(at: pdf, image: image)
        let png = root.appending(path: "scan.png")
        let writer = try #require(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        #expect(CGImageDestinationFinalize(writer))

        let library = try ManagedLibrary(root: root)
        let mixed = try await library.importFile(pdf)
        let scan = try await library.importFile(png)
        let digital = try #require(try await library.search("lighthouse").first)
        #expect(digital.location.kind == .page && digital.location.index == 0 && digital.location.region == nil)
        let hits = try await library.search("albatross")
        let scannedPage = try #require(hits.first { $0.document == mixed })
        #expect(scannedPage.location.kind == .page && scannedPage.location.index == 1 && scannedPage.location.region != nil)
        let imageHit = try #require(hits.first { $0.document == scan })
        #expect(imageHit.location.kind == .image && imageHit.location.region != nil)
        #expect(try await library.jobs().filter { $0.state == .completed }.count == 2)
    }

    @Test func unreadableInputsFailWithoutPublishing() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = root.appending(path: "empty.txt")
        try Data(" \n\t".utf8).write(to: empty)
        let oversized = root.appending(path: "oversized.txt")
        try Data().write(to: oversized)
        let sparse = try FileHandle(forWritingTo: oversized)
        try sparse.truncate(atOffset: 100 * 1024 * 1024 + 1)
        try sparse.close()
        let locked = root.appending(path: "locked.pdf")
        var page = CGRect(x: 0, y: 0, width: 600, height: 350)
        let options = [kCGPDFContextUserPassword: "fixture", kCGPDFContextOwnerPassword: "owner-fixture"] as CFDictionary
        let pdf = try #require(CGContext(locked as CFURL, mediaBox: &page, options))
        pdf.beginPDFPage(nil)
        drawText("A synthetic protected document.", in: pdf, y: 230, size: 18)
        pdf.endPDFPage()
        pdf.closePDF()

        let library = try ManagedLibrary(root: root)
        await #expect(throws: LibraryError.noText) { try await library.importFile(empty) }
        await #expect(throws: LibraryError.oversized) { try await library.enqueue(oversized) }
        await #expect(throws: LibraryError.encryptedPDF) { try await library.importFile(locked) }
        #expect(try await library.documents().isEmpty)
    }

    @Test func respectsImageOrientationDuringOCR() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try scannedTextImage()
        let rotated = try #require(CGContext(data: nil, width: image.height, height: image.width,
                                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        rotated.translateBy(x: CGFloat(image.height), y: 0)
        rotated.rotate(by: .pi / 2)
        rotated.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let jpeg = root.appending(path: "rotated.jpg")
        let writer = try #require(CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try #require(rotated.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(writer))

        let library = try ManagedLibrary(root: root)
        _ = try await library.importFile(jpeg)
        let hit = try #require(try await library.search("albatross").first)
        #expect(hit.location.region?.orientation == 6)
    }
}

private func scannedTextImage() throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: 1200, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 700))
    drawText("ALBATROSS OBSERVATION LOG", in: context, y: 385, size: 58)
    return try #require(context.makeImage())
}

private func mixedFixture(at url: URL, image: CGImage) throws {
    var page = CGRect(x: 0, y: 0, width: 600, height: 350)
    let context = try #require(CGContext(url as CFURL, mediaBox: &page, nil))
    context.beginPDFPage(nil)
    drawText("A fictional lighthouse for the testing corpus.", in: context, y: 250, size: 20)
    context.endPDFPage()
    context.beginPDFPage(nil)
    context.draw(image, in: page)
    context.endPDFPage()
    context.closePDF()
}

private func drawText(_ text: String, in context: CGContext, y: CGFloat, size: CGFloat) {
    let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    let line = CTLineCreateWithAttributedString(string)
    context.textPosition = CGPoint(x: 40, y: y)
    CTLineDraw(line, context)
}
