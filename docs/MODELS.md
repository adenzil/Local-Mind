# Models and local inference

| Role | Candidate | Milestone |
|---|---|---|
| Answer generation | Apple Foundation Models, on-device SystemLanguageModel.default | M1 |
| Embeddings | intfloat/multilingual-e5-small via MLX Swift LM | M3 |
| Alternative generation | Qwen3 4B Instruct, 4-bit MLX candidate | M7, deferred |

Apple model availability depends on device, OS, settings, language/region and assets. Check real availability and handle every unavailability case; not all Apple Silicon configurations guarantee availability. The documented 4,096-token baseline is a planning constraint; inspect installed SDK/model context where possible. Do not choose cloud/PCC. No Apple Intelligence setup by stealth; user manages OS settings.

M3 uses `intfloat/multilingual-e5-small` revision `0a68dcd3dad5b4962a78daa930087728292b241d` (MIT per upstream model card), MLX Swift 0.31.4, MLX Swift LM 3.31.3, and the Swift Transformers 1.1.9 tokenizer. It loads only checksum-verified local files. It uses `query: ` and `passage: ` prefixes, attention-mask-aware mean pooling, and 384-dimensional L2-normalized vectors. Windows target 350 tokens, cap at 450, and overlap by approximately 50 when a stored passage needs splitting. The search index keys vectors by model revision and preprocessing fingerprint. Coverage reports how many active passages have usable vectors. The development fixture covers tokenizer parity and local MLX behavior. The distribution license review remains part of M6.

Optional Qwen candidate `mlx-community/Qwen3-4B-Instruct-2507-4bit`; validate existence, upstream/converted licenses, supported architecture and actual context. 8,192 token cap initially as experiment, not guaranteed device performance. No mandatory download or auto-fallback. Compare with default on held-out tests.

## Asset management
- Onboarding shows availability and Search only / Enable Apple Intelligence / Install semantic model. Explicit opt-in download with size (from manifest), revision and network purpose; no private payload, telemetry or inference network. Manual local model folder import can avoid network entitlement. Verify manifest and expected hashes; atomic move from staging; handle disk-full/cancel/failure. No implicit Hugging Face download during inference; pass local path, verify actual library behavior offline.
- Store assets in sandbox support directory, not git. ModelRegistry tracks ID, upstream and conversion revision, tokenizer, checksums, format, license, local path, installed status. Remove assets only after consent; preserve keyword search and mark embeddings unavailable if model removed.
- ModelLifecycle actor: one generation active; pause heavy indexing during generation or pressure, batch small (start 8 passages), unload idle MLX assets, cap cache and context, react to memory pressure, avoid repeated model reloads. Apple-managed memory not fully controllable. On 16 GB test peak resident/physical footprint, swap and pressure, cold/warm latency; targets are hypotheses. No fake model output in production.
