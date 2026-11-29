# Project status

Local Mind has a native macOS app shell and a local Swift package. The M0 app includes workspace navigation, a source inspector, and Apple Intelligence readiness settings.

| Milestone | Status | Evidence |
|---|---|---|
| M0 Environment and shell | Implemented | Shared scheme, signed Debug and Release app, deterministic tests, desktop smoke test |
| M1 First PDF RAG slice | Verified | 8 core tests; app import, restart, exact search, and on-device citation opened page 2 |
| M2 Ingestion and OCR | Verified | 13 core tests, real PDF/image OCR, DOCX safety, lease recovery, and workspace UI smoke |
| M3 Embeddings and hybrid retrieval | Verified | Network-blocked local E5 setup and evaluation, scoped retrieval tests, and desktop keyword fallback |
| M4 File lifecycle | Verified | Sandboxed folder picker, bookmark relaunch, watched edit, and deterministic rename, recovery, exclusion and lease tests |
| M5 Product experience | Implemented | Collections, scoped filters, streamed drafts, saved chats, source preview, onboarding and storage controls |
| M6 Evaluation/security/beta | Evaluated | Held-out 1,000-page benchmark, secure deletion verification and release inventory. Distribution quality gates remain open |
| M7 Optional model | Deferred | — |

## M0 execution plan

- Create the checked-in Xcode project, shared scheme, and local Swift 6 package. Set up the sandbox and read-only user-selected file entitlement from the first build.
- Build native sidebar navigation, an empty workspace, a collapsible source inspector, and settings that show the OS model readiness. Keep documents, indexing, and inference out of this milestone.
- Add deterministic scope tests, a synthetic fixture, and a UI smoke test. Verify the shared scheme, build, signed entitlements, launch, navigation, and platform capabilities. Record any environment limits before handing off to M1.

## M0 verification · 2026-11-29

- Apple M4 with 16 GB unified memory, macOS 26.7.3, Xcode 26.2 (17C52), macOS SDK 26.2, and Swift 6.2.3. The app targets macOS 26.0 and arm64.
- Xcode listed the shared `LocalMind` scheme. Debug and Release builds succeeded. The UI smoke test passed across all four navigation shortcuts and the source inspector. SwiftPM passed four tests for scope matching and fixture packaging.
- In the normal Debug app, sidebar clicks switched the workspace and ⌘, opened settings with “On-device model ready.” A resize check found clipping with three panes. The inspector now moves to a sheet below 1,040 points, leaving the workspace usable at 780 points wide. On the final build, Control-⌘-I opened that sheet and Escape dismissed it. Visual inspection used the Mac's dark appearance. A full VoiceOver and light appearance pass is pending.
- The macOS SQLite CLI reported 3.51.0 and matched one inserted row in an in-memory FTS5 table. The Foundation Models capability check reported `available` without starting a session. No inference, document access, or benchmark ran at M0.
- `codesign --verify --strict` passed on both normal builds. The Release signature contains App Sandbox and read-only user-selected file access. The Debug signature also contains Xcode's debugger entitlement. Both omit network entitlements. Xcode adds filesystem and service exceptions for its UI test build, which uses a separate output directory.
- `git diff --check` and whitespace checks for the new bootstrap files passed. Plist and shared scheme syntax passed. `git check-ignore` matched local build, Xcode user data, model, and database paths while leaving the shared scheme and test fixture visible to Git.

```sh
xcodebuild -list -project LocalMind.xcodeproj
xcodebuild -quiet -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build
xcodebuild -quiet -project LocalMind.xcodeproj -scheme LocalMind -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode-tests test
swift test --package-path LocalMindCore
swift -module-cache-path .build/swift-modules -e 'import FoundationModels; print(SystemLanguageModel.default.availability)'
```

## M1–M3 execution plan

- M1 adds managed PDF/TXT copies, a GRDB-backed active-version index, FTS5 search, Apple Foundation Models answers with validated citations, and PDFKit preview. Verify with a synthetic source, reopening the database and exercising the app.
- M2 extends the same import path with persistent jobs, retries and cancellation, Vision OCR, Markdown and bounded DOCX extraction. Test recovery, malformed inputs, duplicate handling, and all-or-nothing publication.
- M3 verifies the local E5 candidate before pinning its runtime, then adds model-specific vector indexing, scoped exact search, RRF, and a synthetic development evaluation. Keyword search remains available whenever model assets are absent.
- In each milestone keep data in the sandbox, retain read-only file selection, and exercise the normal app entry points alongside deterministic tests.

### M1 evidence · 2026-11-29

Pinned GRDB 7.12.0. `swift test --package-path LocalMindCore` passed eight tests. The Debug app built with `xcodebuild -quiet -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build`. In the sandboxed app, a copied synthetic two-page PDF survived app restart. Searching `INV-2026-00429` showed the exact result and PDFKit selected its passage on page 2. Apple Foundation Models answered 12.4 degrees Celsius with `[S1]`; the citation opened page 2. The app has no network entitlement. The host network was left connected for the desktop smoke test.

A separate temporary smoke executable ran the production PDF import, reopened library, and Apple answer code under a process sandbox that denied networking. It verified the same 12.4 °C answer and page-2 citation.

### M2 evidence · 2026-11-29

Added jobs with 90-second leases, a three-attempt limit, backoff, per-page or paragraph progress, cancellation fences, and transactional publication. Pinned ZIPFoundation 0.9.20 for bounded DOCX reading. The 13 core tests passed, including real Vision recognition on the scanned page of a mixed PDF and a standalone PNG, Markdown and DOCX locators, rejected DOCX declarations, duplicate detection, retry backoff, and a simulated crash with an expired lease. Debug built and the workspace UI smoke test passed using `-derivedDataPath .build/xcode-tests`. The mixed-PDF fixture was exercised through the real import coordinator in tests. A physical crash and all image orientation variants were outside this verification.

### M3 evidence · 2026-11-29

The local E5 spike matched the Hugging Face reference tokenizer on three English and German inputs, produced normalized 384-dimensional embeddings, and ranked the related English passage above the unrelated one for the German query. The confirmed implementation uses MLX Swift 0.31.4, MLX Swift LM 3.31.3, Swift Transformers 1.1.9, and pinned model files verified by SHA-256. The downloaded Xcode Metal component is 17C7003j. The normal app build remains sandboxed with read-only user-selected file access and has no network entitlement.

The evaluation verified model setup in a temporary library with network access denied for the process. On the synthetic development split, keyword reached 30/60 at Hit@5 and both semantic and hybrid reached 60/60. Hybrid preserved all 30 exact trials at rank one. The running desktop app showed the keyword fallback with absent assets and returned the exact page-2 result. The developer model files remain in the ignored build directory. The [evaluation](Evaluation/README.md) records the methodology, latency, and raw measurements.

Final verification ran 17 core tests and one Xcode UI test. The final core suite includes a rotated JPEG, an encrypted PDF, an empty text file, and an oversized sparse file. The normal Debug app and evaluation runner built successfully. The UI test still uses its separate output directory because Xcode injects test-only sandbox exceptions. Held-out evaluation, corpus-scale profiling, and full VoiceOver and light-appearance verification remain open.

```sh
swift test --package-path LocalMindCore
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode-tests test
(cd LocalMindMLX && xcodebuild -scheme E5Evaluation -destination 'platform=macOS,arch=arm64' -derivedDataPath ../.build/e5-spike-xcode-v2 -clonedSourcePackagesDirPath ../.build/e5-deps-swift build)
```

Next milestone is M4 for references, watched folders, and file lifecycle handling.

### Search latency diagnosis · 2026-11-29

In the Debug desktop app, a matching single word took 1.82 ms in Search and 11.33 s in Ask. Ask retrieved evidence in 2.44 ms. The two Foundation Models calls took 5.89 s and 5.43 s. The first response failed validation and triggered a second attempt with fewer passages. The second response also failed validation. A word with zero matches took 1.28 ms in Search and 1.91 ms in Ask. Ask skipped generation on that miss. A separate synthetic run reproduced the same divergence with network access blocked.

The temporary timing instrumentation and trace files were removed after diagnosis.

## M4–M6 execution plan

- Fix the Ask latency for bare terms by routing those inputs through keyword lookup. Keep citation validation for generated answers and cover routing with deterministic tests.
- M4 extends the existing library store and index coordinator with read-only references, persistent folder watches, version fences and deletion. Verify restart, edits, missing or moved sources, and exclusion behavior.
- M5 adds collections, saved chats with evidence dependencies, provisional answer streaming, and native import, search and settings workflows. Verify scope, cancellation, stale citations and clear-library behavior.
- M6 runs the synthetic held-out comparison, records resource and latency evidence, and audits entitlements, dependencies, data removal, accessibility and release readiness. Keep publishing and signing-account changes outside the task.

### M4 checkpoint

The Debug build and `swift test --package-path LocalMindCore` passed. Bare terms in Ask use keyword-only retrieval and skip answer generation. Reference publication checks the authorized original before and after extraction, publishes through the existing lease transaction, and removes superseded snapshots. Sandbox snapshots support preview and crash recovery while the original remains read-only. The deterministic file lifecycle tests use a bookmark adapter with synthetic files.

The isolated desktop smoke test ran with the production sandbox entitlements and a separate app container. The native picker reported zero top-level documents and one recursive result. A matching `kino` query in Ask returned the indexed paragraph under “Keyword matches,” and the same reference was searchable after quitting and relaunching. A filesystem edit made while the app was running replaced the indexed passage. Core tests exercised the rename, simulated access loss and recovery, exclusion restoration, and deletion during an active lease. Physical removable-drive and revocation checks remain open.

### M5 checkpoint

Library selection, collection membership, document and format scopes, provisional streaming, saved validated conversations, source inspection and storage controls use the existing local library. The desktop smoke test answered a synthetic question, opened the cited paragraph, relaunched, and recovered that answer and citation from Chat History. First-run onboarding and storage settings were inspected through the native accessibility tree. Light and dark appearance checks used isolated builds, and keyboard navigation and source-inspector checks passed in the Xcode UI test. The core suite checked collection and format intersections, history fences, and deletion of chats that depended on removed evidence.

### M6 checkpoint

- Measured 225 retrieval trials on 100 synthetic PDFs with 1,000 pages with networking blocked for the evaluator process. Hybrid found 60/60 gold passages at Hit@5, with 64.44 ms P95. Keyword P95 was 8.83 ms. The process reached 1.94 GB peak physical footprint. The [evaluation](Evaluation/README.md) records raw data, provenance, the split limits, and reproduction commands.
- The on-device answer evaluation exposed an unsupported jurisdiction claim despite a verbatim citation. Six of ten answerable questions were fully correct, and three of four unanswerable natural-language questions abstained. Factual support and answer correctness remain below the provisional beta targets.
- Secure-delete verification covered SQLite, FTS5, foreign keys, vector and chat cascades, and WAL truncation on a synthetic fixture. The deletion policy and residual filesystem limits are documented in [SECURITY.md](SECURITY.md).
- `swift test --package-path LocalMindCore` passed 27 tests. The shared Xcode scheme passed its UI smoke test. The locally signed Release build passed strict signature verification, enables hardened runtime, and carries only App Sandbox, read-only user-selected file access, and app-scoped bookmarks. The [release checklist](docs/RELEASE.md) includes the commands, pinned licenses and remaining distribution work. No Developer ID signing identities were available. A full VoiceOver pass, minimum-OS and removable-drive checks, and OS-service network capture remain open.

### Portfolio media · 2026-11-29

- Created wide and mobile hero images, a silent 16.4-second walkthrough, and case-study graphics in [docs/portfolio](docs/portfolio/README.md). The media uses fictional North Harbour documents captured in an isolated copy of the sandboxed Debug app.
- In the capture session, exact search opened the calibration record on page 2. With Ask scoped to the report, the on-device model returned 12.4 degrees Celsius, and citation S1 opened the highlighted passage. The walkthrough was edited from those captures.
- Checked the WebP files with `webpinfo -summary`, inspected the MP4 with `ffprobe`, decoded the full video with `ffmpeg -v error -xerror`, and reviewed the images and video scenes. App code was outside this media task.

## Decision log (append actual findings)
| Date | Decision/finding | Evidence | Follow-up |
|---|---|---|---|
| Initial | macOS 26 baseline; 16 GB; ~100 docs; local inference; both storage modes | User requirements | Validate on actual Mac |

## Progress entry template
- Milestone / date:
- Changes:
- Commands and results (including skipped tests):
- Manual evidence:
- Risks / blockers:
- Next task:
