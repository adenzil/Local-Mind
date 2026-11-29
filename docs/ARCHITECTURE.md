# Architecture

## System boundary
```mermaid
flowchart TD
  UI[SwiftUI / native viewer] --> C[Use cases + dependency composition]
  C --> F[File access + folder reconciliation]
  F --> I[Ingestion coordinator]
  I --> X[PDFKit / Vision / parsers]
  X --> K[Chunker]
  K --> E[Embedding provider]
  K --> D[(SQLite / FTS5)]
  E --> D
  C --> R[Retrieval engine]
  R --> D
  R --> E
  R --> G[Context builder + local generator]
  G --> V[Evidence validation]
  V --> UI
  V --> D
```
All modules run in one native application process; an optional download helper can be considered later. No network path in ingestion, retrieval or generation. Models are local assets. Model downloader is separate logically and never invoked by a query.

## Project layout (target, not existing code)
```text
LocalMind.xcodeproj
App/
  LocalMindApp.swift
  AppContainer.swift
  RootView.swift
  Features/{Onboarding,Library,Collections,Search,Chat,DocumentViewer,Indexing,Settings}/
LocalMindCore/
  Package.swift
  Sources/
    Domain/              # Entities, value types, contracts, errors
    Persistence/         # GRDB, migrations, repositories, job storage
    FileManagement/      # import, bookmarks, watcher, reconciliation, hashing
    DocumentProcessing/  # extraction adapters, normalization, chunking, pipeline
    Embeddings/          # MLX adapter, normalization, model manifest
    Retrieval/           # BM25, exact vector, RRF, scope filters
    AnswerGeneration/    # Foundation Models adapter, budget, prompt, validation
    RAG/                 # orchestrates retrieval + generation, use cases
    ModelManagement/     # consent, local assets, lifecycle
  Tests/                # per-target deterministic tests and integration tests
LocalMindMLX/            # Optional E5 runtime and hardware-backed evaluation executable
LocalMindUITests/
Evaluation/{Datasets,BenchmarkRunner,Results}/
Resources/
docs/
```
Use a local Swift package; targets can be grouped initially to avoid excessive scaffolding. Domain has no dependencies except Foundation. Persistence implements Domain repositories. FileManagement/DocumentProcessing use Domain plus relevant system frameworks; orchestration uses interfaces instead of concrete DB or model imports. Embeddings and Generation implement provider contracts. Retrieval consumes repositories and embedding protocol. RAG consumes retrieval, generation and evidence repositories. App composes everything. No cyclic targets. Keep MLX linked only where needed; document Xcode Metal build constraints.

## Contracts (illustrative Swift, compile against real SDK)
```swift
protocol DocumentExtractor: Sendable {
    func extract(_ input: AuthorizedFile) async throws -> ExtractedDocument
}
protocol EmbeddingProvider: Sendable {
    var descriptor: EmbeddingDescriptor { get }
    func embed(_ texts: [EmbeddingInput]) async throws -> [[Float]]
}
protocol Retriever: Sendable {
    func retrieve(_ request: SearchRequest) async throws -> [SearchHit]
}
protocol GenerationProvider: Sendable {
    func availability() async -> ModelAvailability
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
}
```
Entities include DocumentID, VersionID, ChunkID, SearchScope, SourceLocator, Evidence, ModelDescriptor, JobState, GenerationOutcome. Prefer stable identifiers and immutable Sendable structs. Define `.all`, `.collection(id)`, `.documents(Set<ID>)`; empty explicit scope means no results, never all. Use repository contracts for version snapshot/validation and transactional publish; do not expose SQLite records into UI.

## Concurrency and consistency
- MainActor view models own state and cancel work on scope/navigation change; monotonically increasing request ID prevents late response display.
- IndexCoordinator actor serializes jobs and deduplicates by document/version fingerprint; bounded per-page work and memory. ModelManager actor serializes inference/loading and cooperates with cancellation. Cache actor owns immutable vector snapshots keyed by model fingerprint and corpus revision.
- DB pool uses WAL + FK on every connection; short transactions only; never await inference in a write transaction. Atomic publish changes active pointer and corpus revision. Retrieval observes a consistent read snapshot; cache must match corpus revision and scope. Validate evidence against current authorization/version and revision before display/save; if invalid discard or retry once. Deletion cancels/fences old job commits.
- Streaming response is provisional: no unvalidated source navigation or persistence until final validation; cancellation preserves only explicitly labeled cancelled user message if desired. One active generation at a time for MVP.

## Storage layout
Use app sandbox Application Support via FileManager; `Database/localmind.sqlite`, `Documents/<uuid>/original.<ext>`, `Models/<model>/<revision>/`, `Temporary/`, `Thumbnails/`. Use atomic temp writes and startup cleanup. Original referenced files remain external; relative managed paths must be validated within storage root. Cache is reconstructable; no private payload in diagnostics.
