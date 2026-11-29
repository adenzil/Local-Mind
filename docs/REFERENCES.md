# References and verification checklist

Use official documentation and the installed SDK as source of truth. Checked selected references on 2026-11-29; do not assume all example APIs are available on macOS 26.0. No device validation performed in this specification pack.

- [Apple Foundation Models — generation and availability](https://developer.apple.com/documentation/FoundationModels/generating-content-and-performing-tasks-with-foundation-models): check local model readiness and error handling.
- [Apple context management](https://developer.apple.com/documentation/foundationmodels/managing-the-context-window): documented 4,096-token baseline, handle overflow.
- [Foundation Models updates](https://developer.apple.com/documentation/updates/foundationmodels): OS model changes and API availability; regression tests required.
- [Apple SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel): on-device default, inspect availability.
- [PDFKit](https://developer.apple.com/documentation/pdfkit), [Vision](https://developer.apple.com/documentation/vision), [Accelerate](https://developer.apple.com/documentation/accelerate): validate page extraction, OCR and math APIs.
- [macOS App Sandbox file access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox), [sandbox configuration](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox): security scope, entitlements and persistence.
- [FSEvents](https://developer.apple.com/documentation/coreservices/file_system_events): reconcile event loss and path changes.
- [SQLite FTS5](https://www.sqlite.org/fts5.html), [GRDB](https://github.com/groue/GRDB.swift): external content triggers, migrations and supported SQLite version.
- [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm), [embedding reference](https://github.com/ml-explore/mlx-swift-lm/blob/main/skills/mlx-swift-lm/references/embeddings.md): verify E5 support in selected release, offline load and tokenizer.
- [E5 model card](https://huggingface.co/intfloat/multilingual-e5-small): dimensions, prefixes, truncation, license and pooling. Verify exact revision.
- [Optional Qwen candidate](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit): unvalidated candidate; confirm repository and upstream license before adoption.
- [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines): native macOS design conventions.
- [Codex instructions/workflow](https://developers.openai.com/cookbook/examples/codex/iterating-development-workflows-with-codex): AGENTS.md, plans and goals.

## Device spikes
M0: Xcode SDK, Swift 6, sandbox and availability. M1: FTS5, real model generation, token overflow, PDF page locator. M2: OCR and safe DOCX extraction. M3: E5 actual outputs, offline local path and licensing. M4: bookmark restoration and watcher under sandbox. M6: offline network audit, memory benchmarks, distribution/entitlements. Document exact versions in STATUS.md; never substitute a web claim for a build test.
