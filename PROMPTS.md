# Codex prompts

Run one prompt at a time from repository root. Review diff and test evidence before moving forward.

## First prompt (M0)
```text
Read AGENTS.md, README.md, GOALS.md, PLANS.md and STATUS.md. Inspect the repository and actual macOS/Xcode/Swift environment. Implement M0 only, following docs/ARCHITECTURE.md, SECURITY.md, docs/TESTING.md and docs/design/UI.md plus the wireframes. Create a buildable native SwiftUI shell and local Swift package with a shared LocalMind scheme, macOS 26 deployment target, sandbox and deterministic starter tests. Keep dependencies minimal. Do not implement RAG, download models, choose a license, or publish anything. Run available build/tests, record exact commands/results and blockers in STATUS.md and README.md, and stop at the M0 gate. If the SDK is missing, report the blocker; do not pretend to build.
```

## Subsequent milestone prompt
```text
Read AGENTS.md and STATUS.md; inspect the repository and confirm the preceding milestone gate. Implement only the next pending MVP milestone in PLANS.md, using its referenced specifications. First state a concise implementation plan and relevant acceptance criteria. Keep changes focused; run relevant tests and manual checks when available. Update STATUS.md with real results, decisions and risks. Stop at the gate; do not move to the next milestone or publish.
```

## Architecture review prompt
```text
Review the current implementation against AGENTS.md, docs/ARCHITECTURE.md, docs/DATA.md, docs/RAG.md and SECURITY.md. Focus on scope leaks, stale versions, deletion races, model downloads, citation validation, Swift concurrency and database consistency. Report findings ranked by severity with file/line references, a reproducible test where possible, and suggested changes. Do not edit code until requested.
```

## UI review prompt
```text
Compare current SwiftUI screens with docs/design/UI.md and WIREFRAMES.md. Check keyboard navigation, VoiceOver, light/dark mode, resizing, source navigation, indexing and model-unavailable states. Use fictional fixtures only. Implement fixes only for confirmed gaps in the current milestone. Run relevant tests and note any visual checks not performed.
```

## Evaluation prompt
```text
Use docs/TESTING.md to run reproducible offline benchmarks on the actual device. Record configuration, model revisions, dataset split, cold/warm timings, denominators, failures and memory. Compare BM25, vector and hybrid; do not tune on the held-out set or manufacture metrics. Save results under Evaluation/Results and update STATUS.md.
```
