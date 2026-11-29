# Goals and boundaries

## Outcome
A privacy-conscious professional imports or references documents, searches exact phrases or natural language, and asks grounded questions with citations that open the actual source. The application remains useful offline, including when generation is unavailable. The owner learns applied RAG engineering and publishes reproducible experiments.

## Success
- One end-to-end PDF import → extracted page → keyword retrieval → local answer → source preview by M1.
- MVP supports PDFs (including scans), TXT/Markdown, basic DOCX text and images (PNG/JPEG/HEIC OCR); image visual reasoning is not promised.
- Both managed copies and read-only references, including watched folders while the app is running and reconciliation on launch.
- Exact search + semantic retrieval, scope enforcement, clickable citations, local history, recoverable errors and removal of derived data.
- Zero external inference requests. Explicit model setup only. Clearly communicate search-only state, unavailable sources and insufficient evidence.
- Publish a synthetic benchmark comparing BM25, vector and hybrid with honest measured results; do not optimize on the held-out set.

## Non-goals
Cloud sync or inference, agents, public API, collaboration, billing, knowledge graphs, full visual understanding, handwritten recognition guarantees, OCR accuracy guarantees, automatic action execution, always-running background service, cross-platform support. Optional larger generation model and structured calculations are post-MVP.

## Decisions pending owner approval
Final app name, license, distribution and pricing; exact hardware chip and OS minor version; whether missing referenced files should retain stale data beyond a short reconciliation window; whether future application-level encryption is needed. Until decided use working name, no release license, sandbox storage, conservative privacy defaults defined in SECURITY.md.
