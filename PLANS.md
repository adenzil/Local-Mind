# Implementation plan

Work milestone by milestone. Estimate 6–8 weeks part-time for MVP as a planning hypothesis only; scope and Swift learning may change timing. Each milestone must build and test before the next. For a multi-file task, add a short execution plan to STATUS.md: objective, constraints, files, steps, tests, acceptance, open questions. Keep it current.

| ID | Target outcome | Gate |
|---|---|---|
| M0 | Native shell and testable package | Builds and deterministic test runs; sandbox checked |
| M1 | PDF → FTS5 → Apple answer/source | Real PDF import survives restart; offline search, citation or explicit search-only fallback |
| M2 | Reliable ingestion | OCR + formats + durable job recovery; source positions |
| M3 | Hybrid retrieval | E5 local model + BM25 + exact vector + RRF; offline fixture evaluation |
| M4 | References and folder sync | Bookmark recovery, atomic reindex, deletion/permission handling |
| M5 | Product experience | Native UI, collections, chat history, source panel, settings |
| M6 | Beta readiness | Regression tests, evaluation, profiling, privacy verification, license inventory |
| M7 | Optional Qwen generation | Deferred; gated by memory and license verification |

## M0 — bootstrap
Read ARCHITECTURE, UI, SECURITY, TESTING. Inspect SDK and tools; choose a standard Xcode project with shared Local Mind scheme and local package. Set deployment target 26.0, Swift 6, sandbox and read-only user selection. Create three-pane shell, dependency composition, deterministic Domain tests and test fixture. No AI package or database until needed. Record actual build/test commands and SDK capability checks. Gate: launch app, switch navigation; clean build and core tests or precise environment blocker. Stop.

## M1 — working vertical slice
Read DATA, INGESTION, RAG, MODELS. Add GRDB migrations incrementally, imported PDF and TXT, page extraction, simple bounded chunking, FTS5 query escaping, active-version transaction, PDFKit source viewer, Apple provider with availability gate. No MLX yet. Add synthetic PDF with known page text, persistence test, query test, citation validation, cancellation and search-only states. Gate: import fixture, restart, locate exact passage, ask a question on a supported Mac (or explicitly record unavailable), show real source. Test with network disabled after setup. Stop.

## M2 — ingestion hardening
Add durable jobs, leases, retries, progress, cancellation; scanned/mixed PDF OCR, image OCR, Markdown, basic DOCX text extraction with ZIP limits. Preserve page/paragraph/region locators. Handle encrypted, corrupt, empty, oversized files with honest errors. Gate: mixed PDF extracts digital and scanned pages; interrupted job resumes/restarts safely; no partial index published; duplicate and malformed fixture tests. Stop.

## M3 — semantic and hybrid
Spike MLX Swift LM E5 compatibility (test tokenizer, output dimension, pooling, prefixes, offline load). Pin model revision and dependencies only after successful spike; opt-in download or manual local install; fallback keyword search. Implement normalized embeddings, active model cache, exact dot product via Accelerate and deterministic RRF. Test scope, model mismatch and cache invalidation. Add evaluation runner and development split. Gate: offline inference after setup, known paraphrase found, exact identifier retained, all retrieval modes measured (do not invent results). Stop.

## M4 — files and lifecycle
Referenced files and folders via security-scoped bookmarks; read-only permissions; FSEvents/reconcile with debouncing; handle rename/move, offline drives and missing permissions. Implement atomic replacement, version-aware citation state, purge and cancellation fencing. Gate: rename, edit, permission failure, delete, crash while indexing, folder exclusion, stale citation and no reappearance after deletion. Stop.

## M5 — polish
Complete library/collection navigation, search filters, streaming answer with provisional state, validated source panel, chat history, indexing monitor, model/storage settings and onboarding. Accessibility and dark mode. Gate: all product stories pass, empty/loading/error states reviewed, keyboard-only workflow works. Stop.

## M6 — evaluate and release prep
Held-out benchmark, resource/latency profiling on actual 16 GB device, sandbox and offline network checks, deletion including SQLite/WAL/temporary/cache limitations, accessibility, dependency and model licenses, release checklist. Do not publish or select distribution/license without owner approval. Gate: record measured metrics, failures, risks, reproducible fixture provenance and signed build readiness (if credentials available). Stop.

## M7 — optional local generation
Only after MVP and owner approval: validate candidate Qwen3 4B 4-bit MLX model, memory and context budget, licensing/revision, output validation parity, download/unload behavior and comparative evaluation. Do not increase memory usage by loading both generation models unnecessarily.
