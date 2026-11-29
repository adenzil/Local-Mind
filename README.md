# Local Mind

Local Mind is a native macOS knowledge library. It can import copies, reference originals, or watch a folder for supported local documents. Keyword search works immediately. In Ask, enter a word or identifier to look it up, or ask a full question for an on-device answer with validated citations when Apple Intelligence is available. Semantic and hybrid search use an optional local E5 model.

Use collections to group documents and scope searches. Settings shows storage usage and provides separate controls to clear chat history or the library.

## Start in Codex
Open the repository in Codex and check [STATUS.md](STATUS.md) for the current milestone and its verification record. [PROMPTS.md](PROMPTS.md) contains the prompt for continuing with the next milestone.

## Context map
| File | Purpose |
|---|---|
| [AGENTS.md](AGENTS.md) | Binding engineering instructions |
| [GOALS.md](GOALS.md) | Product outcomes and non-goals |
| [PLANS.md](PLANS.md) | Ordered milestones and gates |
| [STATUS.md](STATUS.md) | Actual progress and decisions pending |
| [PROMPTS.md](PROMPTS.md) | Copy-ready Codex tasks |
| [docs/PRODUCT.md](docs/PRODUCT.md) | User flows, scope and acceptance criteria |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Components, interfaces, folder structure |
| [docs/DATA.md](docs/DATA.md) | Database and file lifecycle invariants |
| [docs/reference/schema.sql](docs/reference/schema.sql) | Reference SQL, not a production migration |
| [docs/INGESTION.md](docs/INGESTION.md) | Extraction, OCR, chunking, jobs |
| [docs/RAG.md](docs/RAG.md) | Search, ranking, generation, citations |
| [docs/MODELS.md](docs/MODELS.md) | Local models, offline setup, memory |
| [SECURITY.md](SECURITY.md) | Threat model, sandbox, deletion |
| [docs/TESTING.md](docs/TESTING.md) | Tests, fixtures and benchmark methodology |
| [docs/RELEASE.md](docs/RELEASE.md) | Beta verification and dependency inventory |
| [docs/design/UI.md](docs/design/UI.md) | UX, states, components, design tokens |
| [docs/design/WIREFRAMES.md](docs/design/WIREFRAMES.md) | Screen inventory and editable SVG links |
| [docs/adr/DECISIONS.md](docs/adr/DECISIONS.md) | Architecture decisions and alternatives |
| [docs/REFERENCES.md](docs/REFERENCES.md) | Official references and validation tasks |

## Target environment
macOS 26+, Apple Silicon, Xcode 26+ and Swift 6.2 or later. Install the Xcode Metal Toolchain component to build the desktop app. The deterministic core tests run without Metal or model files. The planned benchmark targets 100 documents and about 1,000 pages on a Mac with 16 GB of unified memory. Distribution, branding, and license decisions are open.

## Build and run

Open `LocalMind.xcodeproj` in Xcode, select the shared `LocalMind` scheme and **My Mac**, then press ⌘R. The app is ad hoc signed for local development with App Sandbox and read-only access to user-selected files.

From the repository root:

```sh
xcodebuild -list -project LocalMind.xcodeproj
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode-tests test
swift test --package-path LocalMindCore
```

The Xcode test launches the app in a logged-in macOS desktop session. The test uses a separate build directory because Xcode adds sandbox exceptions to macOS test builds. Launch the regular build for manual testing. SwiftPM runs the deterministic domain tests independently, using a bundled synthetic text fixture.

## Optional semantic search setup

Download about 488 MB of public model files from the pinned [multilingual-e5-small revision](https://huggingface.co/intfloat/multilingual-e5-small/tree/0a68dcd3dad5b4962a78daa930087728292b241d). Keep `config.json`, `tokenizer.json`, `tokenizer_config.json`, `special_tokens_map.json`, `model.safetensors`, and `1_Pooling/config.json` together in that folder.

Open **Local Mind → Settings → Choose Model Folder** and select the folder. Local Mind verifies every file’s SHA-256, copies the verified files into its sandbox, and builds the semantic index. Use the mode picker in Search or Ask to select Keyword, Semantic, or Hybrid. The app loads models from disk and has no network entitlement.

The [evaluation](Evaluation/README.md) compares all three retrieval modes and reports measured results on the held-out synthetic library.
