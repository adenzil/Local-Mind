# Beta readiness

## Build and verify locally

```sh
xcodebuild -project LocalMind.xcodeproj -scheme LocalMind -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode build
codesign --verify --strict ".build/xcode/Build/Products/Release/Local Mind.app"
codesign -d --entitlements - --xml ".build/xcode/Build/Products/Release/Local Mind.app"
```

The expected Release entitlements are App Sandbox, read-only access to user-selected files, and app-scoped bookmarks. Inspect the regular production build. Xcode injects additional permissions into its UI-test build. Confirm the release has hardened runtime enabled and review the entitlements again after any signing change.

## Dependency and model inventory

Pins below come from the [app package lockfile](../LocalMind.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved). License names were checked against the pinned source trees. Preserve the applicable copyright, license, and NOTICE material when packaging a distribution.

| Component | Pinned version | License |
|---|---|---|
| GRDB.swift | 7.12.0 | MIT |
| ZIPFoundation | 0.9.20 | MIT |
| mlx-swift | 0.31.4 | MIT |
| mlx-swift-lm | 3.31.3 | MIT |
| swift-transformers | 1.1.9 | Apache-2.0 |
| swift-asn1 | 1.7.5 | Apache-2.0 |
| swift-collections | 1.7.6 | Apache-2.0 with Swift Runtime Library Exception |
| swift-crypto | 4.5.2 | Apache-2.0 and bundled third-party notices |
| swift-jinja | 2.5.2 | Apache-2.0 |
| swift-numerics | 1.1.1 | Apache-2.0 with Swift Runtime Library Exception |
| swift-syntax | 600.0.1 | Apache-2.0 with Swift Runtime Library Exception |
| yyjson | 0.12.0 | MIT |
| MLX and MLX C | `ce45c52505c8` and `0726ca922fc9` | MIT |
| fmt, nlohmann/json, metal-cpp | fmt 12.1.0, json 3.11.3, and patched Apple macOS 15/iOS 18 beta headers | MIT with fmt exception, MIT, and Apache-2.0 respectively |
| Multilingual E5 small | `0a68dcd3dad5b4962a78daa930087728292b241d` | MIT per the pinned model card |

Apple Foundation Models, SwiftUI, PDFKit, Vision, Accelerate, and system SQLite are supplied by macOS. Apple model files come from the system. E5 is an optional user-prepared download with pinned file hashes, and the app bundle contains no model weights. Review the final binary and native dependency notices before distribution. [E5 model revision](https://huggingface.co/intfloat/multilingual-e5-small/tree/0a68dcd3dad5b4962a78daa930087728292b241d) · [MLX vendored source inventory](https://github.com/ml-explore/mlx-swift/blob/0.31.4/Source/Cmlx/vendor-README.md)

## Checklist before distribution

- Run SwiftPM tests, the Xcode UI suite, and the [network-blocked evaluation](../Evaluation/README.md). Review the M6 measurements and acceptance gaps in [STATUS.md](../STATUS.md).
- Run the signed production build on the minimum supported macOS version. Check copy and reference workflows, restore permissions, and retest on a removable drive. Review keyboard focus, VoiceOver announcements, high contrast, and both appearances with a synthetic library.
- Capture network activity of the production build and its local model services after setup. Verify app sandbox and entitlements on the actual candidate and recheck the deletion workflow on an upgraded library.
- Audit bundled notices against the built binary, decide licensing and distribution with the owner, and complete the chosen signing, notarization, and distribution checks with the appropriate credentials. The local build uses ad hoc signing.
