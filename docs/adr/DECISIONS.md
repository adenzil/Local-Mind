# Architecture decision records

Accepted for planning, subject to device validation. Record future changes with date, context, alternatives, decision, consequence and evidence.

| ADR | Decision | Rejected/deferred alternative and consequence |
|---|---|---|
| 001 | Native SwiftUI, Swift 6, macOS 26, Apple Silicon | Electron/cross-platform: native APIs and lean local integration outweigh portability. |
| 002 | Modular monolith with local package | Microservices/agent frameworks: avoid distribution and runtime complexity. |
| 003 | SQLite + GRDB + FTS5, exact vector scan | External vector DB/HNSW: ~100 docs does not justify overhead; revisit with benchmark. |
| 004 | Apple Foundation Models first, optional local MLX later | Cloud API, mandatory Ollama: violate offline goal or add setup friction; search-only fallback. |
| 005 | Multilingual E5 via MLX candidate | Apple-only embeddings: compare if MLX fails; explicit model identity/reindex. |
| 006 | Hybrid BM25 and normalized dot product, RRF | Semantic-only misses IDs; lexical-only misses paraphrases. |
| 007 | Versioned index, active pointer, transaction, revision fence | In-place reindex risks partial visibility and stale citations. |
| 008 | Managed copies + read-only references | Copy-only wastes space; reference-only loses archival independence. Watch only while app running. |
| 009 | Evidence panel and citation validation | Chat-only hides evidence; ID checks don't guarantee claim accuracy. |
| 010 | No external inference/telemetry, opt-in assets only | Cloud sync/PCC not permitted; network entitlement caveat documented. |
| 011 | No distribution or license selection yet | Keep App Store/direct/open-source options; audit exact dependencies and model licenses first. |
| 012 | Milestone-based vertical slice before MLX | Full architecture scaffolding first delays validation; start FTS5 + Apple generation. |
| 013 | Keep the E5 runtime in `LocalMindMLX` and use the Swift Transformers tokenizer | The newer MLX Swift needed a newer Swift toolchain, and the alternative Rust tokenizer bridge failed against Xcode 26.2. The pinned Swift tokenizer matched the reference IDs on the compatibility fixture. Core tests run independently of Metal. |
| 014 | Keep a versioned sandbox snapshot for each indexed read-only reference | A stable local snapshot supports crash recovery and accurate preview. Recheck the original's authorization and metadata before serving its index or preview. Remove superseded snapshots after publication and persist any pending cleanup. Verified with a sandboxed folder picker and an indexed edit. |
