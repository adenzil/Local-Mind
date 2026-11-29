import Accelerate
import AnswerGeneration
import CoreGraphics
import CoreText
import Darwin
import DocumentProcessing
import Domain
import Foundation
import LocalMindMLX
import Retrieval

@main
struct E5Evaluation {
    struct Dataset: Decodable {
        struct Document: Decodable { let id: String; let text: String; let page: Int? }
        struct Question: Decodable {
            let id: String
            let query: String
            let document: String?
            let kind: String
        }
        let split: String
        let documents: [Document]
        let questions: [Question]
        let distractors: Int?
        let pagesPerPDF: Int?
    }

    struct Measurement: Encodable {
        let queryID: String
        let kind: String
        let mode: String
        let repeatIndex: Int
        let rank: Int?
        let returned: Int
        let elapsedMilliseconds: Double
    }

    struct Report: Encodable {
        let split: String
        let modelFingerprint: String
        let documents: Int
        let pdfPages: Int
        let questions: Int
        let extractionMilliseconds: Double
        let modelSetupMilliseconds: Double
        let embeddingMilliseconds: Double
        let libraryBytes: Int64
        let modelBytes: Int64
        let measurements: [Measurement]
        let answers: [AnswerMeasurement]?
    }

    struct AnswerMeasurement: Encodable {
        let queryID: String
        let answerable: Bool
        let status: String
        let elapsedMilliseconds: Double
        let firstDraftMilliseconds: Double?
        let text: String?
        let citations: Int
        let citedGoldPage: Bool
    }

    actor FirstDraft {
        private(set) var instant: ContinuousClock.Instant?

        func record(_ draft: String?) {
            if instant == nil, let draft, !draft.isEmpty { instant = .now }
        }
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        let evaluateAnswers = arguments.count == 4 && arguments[3] == "--answers"
        guard arguments.count == 3 || evaluateAnswers else {
            print("Usage: E5Evaluation <model-folder> <fixture.json> [--answers]")
            exit(64)
        }

        let modelFolder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        let data = try JSONDecoder().decode(Dataset.self, from: Data(contentsOf: fixture))
        let ids = Set(data.documents.map(\.id))
        let pages = data.pagesPerPDF ?? 0
        let distractors = data.distractors ?? 0
        guard ["development", "held-out"].contains(data.split), ids.count == data.documents.count,
              !data.questions.isEmpty, Set(data.questions.map(\.id)).count == data.questions.count,
              (0...20).contains(pages), (0...100).contains(distractors),
              distractors == 0 || pages > 0,
              data.documents.allSatisfy({ !$0.id.hasPrefix("background-") && ($0.page.map { $0 > 0 && $0 <= pages } ?? (pages == 0)) }),
              ids.allSatisfy({ $0.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,63}/) != nil }),
              data.questions.allSatisfy({ question in
                  question.document.map { ids.contains($0) } ?? (question.kind == "unanswerable")
              }) else {
            throw CocoaError(.coderInvalidValue)
        }

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let originals = root.appending(path: "Fixture", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: false)
        let library = try ManagedLibrary(root: root.appending(path: "Library", directoryHint: .isDirectory))
        let corpus = data.documents + (0..<distractors).map { Dataset.Document(id: "background-\($0)", text: "", page: nil) }
        var documentIDs: [String: (id: DocumentID, page: Int?, quote: String)] = [:]
        let clock = ContinuousClock()
        var start = clock.now
        for (index, document) in corpus.enumerated() {
            let file = originals.appending(path: document.id + (pages > 0 ? ".pdf" : ".txt"))
            if pages > 0 {
                try makePDF(file, document: document, number: index + 1, pages: pages)
            } else {
                try Data(document.text.utf8).write(to: file)
            }
            let queued = try await library.enqueue(file)
            if ids.contains(document.id) { documentIDs[document.id] = (queued.id, document.page, document.text) }
        }
        while try await library.runNextJob() {}
        guard try await library.documents().count == corpus.count else { throw CocoaError(.coderInvalidValue) }
        let extraction = milliseconds(start.duration(to: clock.now))

        let installedModel = root.appending(path: "Model", directoryHint: .isDirectory)
        start = clock.now
        try await E5Assets.install(from: modelFolder, at: installedModel)
        let embedder = try await E5Embedder.load(from: installedModel)
        try await checkPaddedMeanPooling(embedder)
        let modelSetup = milliseconds(start.duration(to: clock.now))
        let search = SemanticSearch(corpus: library)
        start = clock.now
        try await search.backfill(using: embedder)
        let embedding = milliseconds(start.duration(to: clock.now))

        var measurements: [Measurement] = []
        for repeatIndex in 0...3 {
            for mode in RetrievalMode.allCases {
                for question in data.questions {
                    let start = clock.now
                    let result = try await search.search(question.query, mode: mode, using: embedder)
                    let elapsed = milliseconds(start.duration(to: clock.now))
                    guard result.mode == mode, mode == .keyword || result.covered == result.total else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    let rank = question.document.flatMap { documentIDs[$0] }.flatMap { expected in
                        result.hits.firstIndex { hit in
                            hit.document.id == expected.id && (expected.page.map { $0 == hit.location.index + 1 &&
                                clean(hit.text).contains(clean(expected.quote)) } ?? true)
                        }.map { $0 + 1 }
                    }
                    if repeatIndex > 0 {
                        measurements.append(.init(queryID: question.id, kind: question.kind, mode: mode.rawValue,
                                                  repeatIndex: repeatIndex, rank: rank, returned: result.hits.count,
                                                  elapsedMilliseconds: elapsed))
                    }
                }
            }
        }

        let answers = evaluateAnswers ? try await scoreAnswers(data.questions, ids: documentIDs, library: library,
                                                               search: search, embedder: embedder) : nil
        let report = Report(split: data.split, modelFingerprint: embedder.descriptor.fingerprint,
                            documents: corpus.count, pdfPages: corpus.count * pages, questions: data.questions.count,
                            extractionMilliseconds: extraction, modelSetupMilliseconds: modelSetup, embeddingMilliseconds: embedding,
                            libraryBytes: try await library.storageUsage(), modelBytes: try directorySize(installedModel),
                            measurements: measurements, answers: answers)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        guard data.split == "development" else { return }
        let exact = measurements.filter { $0.mode == "hybrid" && $0.kind == "exact" }
        let reference = measurements.filter { $0.mode == "semantic" && $0.queryID == "temperature-paraphrase" }
        guard !exact.isEmpty, exact.allSatisfy({ $0.rank == 1 }),
              !reference.isEmpty, reference.allSatisfy({ ($0.rank ?? .max) <= 5 }) else {
            throw CocoaError(.coderInvalidValue)
        }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    private static func scoreAnswers(_ questions: [Dataset.Question], ids: [String: (id: DocumentID, page: Int?, quote: String)],
                                     library: ManagedLibrary, search: SemanticSearch, embedder: E5Embedder) async throws -> [AnswerMeasurement] {
        let provider = DocumentAnswerer()
        var measurements: [AnswerMeasurement] = []
        for question in questions where AskIntent(question.query) == .question {
            let start = ContinuousClock.now
            let hits = try await search.search(question.query, mode: .hybrid, using: embedder).hits
            try await library.validate(Array(hits.prefix(4)))
            let draft = FirstDraft()
            let outcome = try await provider.answer(question: question.query, hits: hits) { await draft.record($0) }
            try await library.validate(Array(hits.prefix(4)))
            let elapsed = milliseconds(start.duration(to: .now))
            let first = await draft.instant.map { milliseconds(start.duration(to: $0)) }
            let status: String
            var answer: String?
            var citations = 0
            var citedGold = false
            switch outcome {
            case .answered(let text, let sources):
                status = "answered"
                answer = text
                citations = sources.count
                if let key = question.document, let expected = ids[key] {
                    citedGold = sources.contains { source in
                        source.hit.document.id == expected.id && (expected.page.map { $0 == source.hit.location.index + 1 } ?? true)
                    }
                }
            case .insufficientEvidence: status = "insufficientEvidence"
            case .unverified: status = "unverified"
            case .unavailable: status = "unavailable"
            }
            measurements.append(.init(queryID: question.id, answerable: question.document != nil, status: status,
                                      elapsedMilliseconds: elapsed, firstDraftMilliseconds: first, text: answer,
                                      citations: citations, citedGoldPage: citedGold))
        }
        return measurements
    }

    private static func clean(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func directorySize(_ directory: URL) throws -> Int64 {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        return try files.reduce(0) { total, file in total + Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    }

    private static func makePDF(_ url: URL, document: Dataset.Document, number: Int, pages: Int) throws {
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdf = CGContext(url as CFURL, mediaBox: &bounds, nil) else { throw CocoaError(.fileWriteUnknown) }
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let topics = [
            "The annex lists revision windows, reviewers, and replacement dates. A signed schedule is filed whenever the policy changes.",
            "The payment register separates service charges and local taxes. Adjustment notices go to the accounting desk each month.",
            "The test bench records vibration and continuity. Inspectors repeat the procedure after fitting new mounting hardware.",
            "Participants supplied measurements at baseline and after four weeks. The study notes equipment variation and missing observations.",
            "The records shelf groups handwritten forms by issue date. A second clerk checks the archive counts every Friday.",
            "Die Anlage nennt Zuständigkeiten und Fristen. Das Team prüft den Bestand regelmäßig und erstellt einen kurzen Bericht."
        ]
        for page in 1...pages {
            pdf.beginPDFPage(nil)
            let body = document.page == page ? document.text : topics[(number + page) % topics.count]
            let text = "Fictional record \(number), page \(page).\n\n\(body)"
            let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed), CFRange(),
                                                  CGPath(rect: bounds.insetBy(dx: 54, dy: 54), transform: nil), nil)
            CTFrameDraw(frame, pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }

    private static func checkPaddedMeanPooling(_ embedder: E5Embedder) async throws {
        let passage = "A thermometer measures water temperature."
        let short = try await embedder.passageVectors([passage])
        let mixed = try await embedder.passageVectors([passage, String(repeating: "Reports mention different measurements. ", count: 160)])
        guard let single = short.first?.first, let batched = mixed.first?.first,
              let long = mixed.last, long.count > 1, long.allSatisfy({ $0.count == 384 }),
              abs(vDSP.dot(single, single) - 1) < 0.001, vDSP.dot(single, batched) > 0.999 else {
            throw SemanticError.invalidVector
        }
    }
}
