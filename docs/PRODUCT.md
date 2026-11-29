# Product requirements

## Users and jobs
Privacy-conscious professionals, students and researchers with personal document collections. Jobs: find an exact identifier, discover relevant passages using a paraphrase, answer a question with verifiable evidence, keep an existing folder searchable without moving files. Do not position outputs as legal, financial or medical advice.

## MVP stories and acceptance
| ID | Story | Acceptance |
|---|---|---|
| P01 | Import copies | User chooses files or drags them in, selects Import; originals remain untouched, managed copy survives restart; duplicate offered existing record rather than silent overwrite. |
| P02 | Reference files | Explicit choice of read-only reference, persistent authorization, clear missing state; never edit/delete originals. |
| P03 | Watch a folder | Select folder, see scan preview/count, choose recursive, approve; changes while running detected; reconcile on launch; exclude unsupported/hidden/symlink paths; removal stops monitoring. |
| P04 | Extract documents | PDF/TXT/MD, basic DOCX and PNG/JPEG/HEIC OCR; per-page OCR for scans; empty/unreadable pages reported, never pretend content exists. |
| P05 | Track progress | Per-file pending/processing/ready/failed/missing/stale state, cancel, retry and reindex. Failure of one file doesn't block others. |
| P06 | Find evidence | Exact keyword and paraphrase results include title, preview, location and collection; empty query and no-result states distinct; selected scope respected. |
| P07 | Ask documents | Retrieve evidence, show streaming draft, finalize with verified source identifiers; unsupported claims/absent evidence handled conservatively, source preview opens right page. |
| P08 | Manage collections | Create, rename, delete collection without deleting its documents; one doc may be in several collections. |
| P09 | Continue a chat | Persist question, validated answer and evidence snapshot; allow delete chat, clear history, cancel answer; history scoped to chat. |
| P10 | Work offline | After setup no network needed; if Apple Intelligence disabled or assets unavailable show Search only and offer actionable settings guidance. |
| P11 | Remove data | Confirmation explains what is removed; remove index and associated chats containing its evidence, pending work and managed copy; do not delete originals of referenced files; no reimport from watched folder until explicitly restored. |
| P12 | Verify privacy | Local status, model setup consent, no telemetry, storage usage, clear library action and documented limits of deletion. |

## Scope
M0–M6 are MVP. Advanced structured tables, full image interpretation, OCR of handwriting, cross-document comparison UI, optional local Qwen model, global shortcuts, Core Spotlight, MCP, graphs and export are deferred. Cross-document evidence retrieval itself is supported. Basic DOCX means paragraph/headings/table text where safe, not Word layout fidelity. For images, support text search and optionally classification labels later; no image-to-image semantic promises.

## Defaults and limits
100 documents / 1,000 pages is a performance test baseline, not a forced cap. Provisional safeguards: 100 MiB per imported file, 500 pages per PDF, 40 megapixels decoded image, 100 MiB total expanded DOCX XML, 10,000 archive entries, 1 active indexing job, 1 generation request. Validate and document adjustments; offer explicit error and smaller batch suggestion. No account, pricing, or cloud backend. Language UI English; aim for German/English documents and cross-language retrieval, measure instead of claiming universal translation.
