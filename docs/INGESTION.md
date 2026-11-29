# Ingestion and file management

## State machine
`pending → extracting → chunking → embedding (if enabled) → committing → completed`; failure/cancellation from any stage; `retry_wait` with bounded retries for transient errors only. Durable lease and expected document revision. Startup reconciles abandoned leases and staging data; never publishes incomplete index. Hash in streaming blocks; bound file size, decompression, pixel count and pages (PRODUCT.md). One worker initially; progress per page/chunk, indeterminate for unknown totals. UI can cancel and retry. Retry max 3 with exponential backoff; corrupt/password/unsupported require user action.

## Extraction adapters
| Type | Method and source location |
|---|---|
| PDF digital | PDFKit per page, preserve page index and source text range; retain reading order where available. |
| PDF scanned/mixed | Decide per page using text quality (nonempty readable text, control glyph ratio). Render bounded image and Vision OCR; prefer one authoritative text layer per page, avoid duplicate digital+OCR; preserve normalized OCR boxes. |
| Images | ImageIO bounded decode with orientation + Vision OCR; preserve confidence/boxes; no-text state, no hallucinated caption. |
| TXT/MD | Safe encoding detection; paragraph and heading locators, preserve code blocks; explicit error if decoding fails. |
| DOCX | Safe ZIP/OpenXML XML parser; reject archive traversal, DTD/external entities, decompression bombs; extract paragraph, headings and table cells; no macros; no invented pagination. |

Use `RecognizeDocumentsRequest` only after checking SDK availability and utility; basic Vision OCR fallback mandatory. OCR confidence is not answer confidence. Keep original and normalized text mapping for citations; distinguish whitespace normalization from changes to content. Preserve headings/table header association, line breaks where semantic, remove repeated headers only with evidence. Mark partial extraction and report affected pages. For encrypted PDF do not store password; initial MVP may report unsupported.

## Chunking
M1: paragraph/sentence bounded chunks by conservative length, preserve page ranges and locators. M3: E5 tokenizer-aware target 350 tokens, max 450 including heading/prefix/special tokens, overlap ~50, never truncate silently. Split section → paragraph → sentence → token boundary; do not cross document versions; prefer same-page chunks initially, retain multi-page ranges if enabled. Table rows should retain header context. Store exact source spans separately from generated heading prefix. Do not include filename in passage text unless explicitly defined as metadata. Record chunker fingerprint and version. Empty chunks skipped; dedup overlapping retrieval evidence, not original content.

## Watched files
Use security-scoped bookmarks for individual files and selected folders; refresh stale bookmarks and handle denied access without asking Full Disk Access. Balance start/stop access; validate authorized root containment, no symlink escape; read only. FSEvents is a hint, not source of truth. Debounce ~750 ms and coalesce events; reconcile full scan on launch, event overflow, root change. Handle atomic-save rename patterns and external volume unmount. Stable resource identifier when available plus relative path/content hash; don't assume inode stable forever. Reconcile imports separately from references. Ignore hidden files, packages, symlinks, unsupported formats and user exclusions. Folder changes only while running; no login item or background daemon in MVP.

## Tests
Synthetic digital/scanned/mixed PDF, multi-column page, rotated image, German umlauts, no-text image, malformed archive, oversized file, duplicate, file modified mid-read, retry, cancellation, crash recovery. Assert source ranges resolve to correct visible page and staged versions never searchable.
