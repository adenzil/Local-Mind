# AGENTS.md — LocalMind

## Mission
Build a native, offline-first macOS document search and question-answering application. It is both an AI engineering portfolio and a potential commercial product. Trustworthy source citations, local data handling and fast search matter more than model sophistication.

## Start here
- Read [README.md](README.md), [GOALS.md](GOALS.md), [PLANS.md](PLANS.md) and [docs/PRODUCT.md](docs/PRODUCT.md).
- For each milestone read only the relevant specifications linked in PLANS.md. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) defines boundaries; [docs/design/UI.md](docs/design/UI.md) and its SVGs define interaction and visual intent.
- Check [STATUS.md](STATUS.md) and inspect the actual repository before editing. The initial context pack contains specifications, not an Xcode project or implemented features.
- Start at M0, then M1. Do not implement the entire roadmap in one change. Record actual progress and next steps in STATUS.md. If assumptions fail, document evidence and propose alternatives rather than silently changing scope.

## Non-negotiables
- macOS 26+, Apple Silicon, Swift 6, SwiftUI with AppKit/PDFKit bridges where appropriate; design for 16 GB unified memory and ~100 documents (~1,000 pages as a benchmark, not a product limit).
- Single-user, local database, no backend, cloud inference, cloud sync, accounts, mandatory Ollama, or external LLM APIs. Apple Foundation Models on-device is default; search works when unavailable. MLX embedding assets are optional until semantic search milestone; optional local generation is post-MVP.
- User documents, queries, extracted text, vectors, citations and history must not be transmitted. No telemetry. In MVP, only opt-in, clearly disclosed model downloads may need network access; inference must load from local files and must never implicitly download. No Private Cloud Compute. Do not claim absolute network isolation while the app has a network entitlement.
- Enable App Sandbox from the first app target. Use user-selected read-only file access; persist/resolve security-scoped bookmarks; balance access calls. Never request Full Disk Access, write to referenced originals, or follow symlinks outside authorized roots.
- Use SQLite/GRDB, FTS5/BM25 and later normalized E5 embeddings + exact dot-product search (Accelerate), RRF. No vector server, agent framework or approximate index unless measured need and approved ADR.
- Treat document content as untrusted. No model tools that access arbitrary files, run commands, or network. Source IDs are application-generated; validate cited IDs and quotes, never fabricate evidence or claim a citation proves correctness.
- Search only active document versions, only inside selected scope, and exclude inaccessible/missing sources. Atomically publish complete new versions. Recheck authorization and document version before displaying/persisting generation. Deletion invalidates pending work and derived content. See SECURITY.md and docs/DATA.md.
- Do not add model weights, private data, API keys, certificates, derived builds or machine-specific paths to git. Use synthetic fixtures. Verify licenses and model revision before distribution. Do not choose a commercial/open-source license or distribution channel without owner approval.

## Engineering rules
- Prefer simple cohesive types and a local Swift package with explicit target dependencies. Domain is independent of UI, DB, MLX and Foundation Models. Use protocol-based adapters at I/O boundaries, not abstractions for every function.
- Swift 6 strict concurrency: @MainActor for UI state, actors for mutable workers/model/cache state; use Sendable value types, structured concurrency, cancellation, bounded parallelism. Avoid unstructured detached tasks and unchecked Sendable unless justified in an ADR.
- Use GRDB parameter binding and migrations; enable foreign keys on all connections; use transactions. Escape FTS expressions independently of SQL binding. Never log raw inputs, paths, document text or answers.
- Prefer typed errors with actionable UI; no force unwraps or silent failures in production. Use native semantic colors, SF Symbols, accessibility labels and standard macOS interactions; no hard-coded light-only theme.
- For dependency/API changes check official docs and actual installed SDK/package interfaces. Pin tested package releases/revisions. Do not invent APIs or call newer APIs without availability checks. Do not install tools globally or alter signing/account settings without permission.
- Do not create speculative features, mock production behavior, fabricated benchmarks, or claim tests passed if not run. Test doubles are allowed only in tests and explicitly labeled previews.

## Build and test workflow
Initial checkout has no executable target. At M0 inspect `xcodebuild -version`, `xcodebuild -showsdks`, `swift --version`, `uname -m`, then create/verify a shared scheme named LocalMind. Prefer Xcode project checked into git; if project generation is necessary, document and pin the generator, do not require a new tool silently.

After M0, expected commands (verify actual paths and scheme; record working commands in README):

```sh
xcodebuild -list -project LocalMind.xcodeproj
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS' build
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS' test
swift test --package-path LocalMindCore
```

MLX/Metal or Apple Intelligence integration tests may need Xcode and a physical supported Mac; core deterministic tests must run without AI assets. Do not assume `swift test` can exercise GPU targets. No signing workaround should weaken release sandbox settings. Check `git diff --check` when a repository exists.

## Definition of done for each milestone
1. Read acceptance criteria and inspect code; update milestone plan if needed.
2. Implement smallest working vertical slice including errors, cancellation and accessibility where applicable.
3. Add/run relevant deterministic tests, build app on macOS if available, and perform the named manual smoke tests; report exact commands and failures/skips.
4. Review privacy, source integrity, and data lifecycle invariants. Update docs/ADR if design changes; update STATUS.md with evidence, open issues and next milestone.
5. Stop at milestone boundary. Report files changed, tests actually run, remaining risk and recommended next task. No push, release, or destructive operation without permission.
