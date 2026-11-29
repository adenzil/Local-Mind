# Data model and lifecycle

Reference DDL: [schema.sql](reference/schema.sql). It is a design fixture, not a drop-in production migration. Implement GRDB migrations in milestones, with tested constraints, FK cascades and SQLite feature checks. Use INTEGER epoch seconds, text UUID for logical IDs, integer row IDs for pages/chunks; BLOB Float32 little-endian normalized vectors with dimension checks. Store model revision and preprocessing fingerprint; never mix vector spaces.

## Entities
| Table | Responsibility |
|---|---|
| documents | logical identity, storage mode, authorization/status, hash, active version, revision fence |
| document_versions | content hash, parser/chunker fingerprints, publish state; same-document ownership |
| document_pages | extracted page/section text, extraction method, optional layout |
| chunks | ordered source passages, page range, token count, locator JSON |
| embeddings | chunk/model/revision/preprocessing keyed vector |
| chunks_fts | external-content FTS5 with insert/update/delete triggers |
| watched_folders | read-only bookmark, recursive flag, reconciliation state |
| folder_exclusions | user-removed referenced file identity/relative path, prevents reappearance |
| collections, collection_documents | many-to-many membership |
| indexing_jobs | durable job stage, attempts, lease, expected revision, cancellation |
| conversations, messages, message_citations | scoped history, model metadata, source excerpt, exact version/locator |
| message_evidence | all evidence supplied to model, not just citations, for conservative deletion |
| model_registry | asset manifest/checksum/revision/config/status |
| app_settings | local config and corpus revision |

## Index lifecycle
1. Resolve authorized file, acquire lease, stream hash. Identity and duplicate content are distinct: do not collapse files from different paths without user approval. Imported duplicate can reuse existing doc if user chooses.
2. Reserve staged version and record document revision fence; parse stable snapshot (or detect changes with hash before/after and discard), chunk and generate required embeddings. Model-unavailable mode may publish keyword index only; mark semantic coverage separately.
3. Short transaction checks document still exists, expected revision, current authorization and desired fingerprint; verify required chunks/index; publish version and update active pointer/status/corpus revision. FTS and vectors query only active versions and eligible documents; old versions never returned. Old versions can be garbage-collected after citation snapshot preservation. On change, mark stale and suppress outdated results until successful reindex (or clearly label old evidence in a later explicitly approved policy).
4. On error keep prior version for recovery but exclude stale/missing/unavailable data from new search. Cleanup orphan staged versions when safe. FTS triggers operate for staged and old rows too: always join active pointer, note ranking corpus stats include staged/old content until cleanup. Prefer cleanup promptly and benchmark; no partial results exposed.

## Query invariants
Apply scope to both lexical and vector retrieval before limit. Parameterize SQL, escape FTS syntax. BM25 lower is better; deterministic tie break by chunk ID. Filter `documents.index_status='ready'`, active pointer, published version, and actual access eligibility. Recheck referenced authorization before serving evidence; watcher notifications alone are insufficient. Treat unknown authorization as unavailable. Vector cache must invalidate on collection change, model revision, publication or deletion.

## Deletion and missing references
Explicit removal increments fence/cancels work, deletes or marks pending removal transactionally, removes FTS rows/chunks/vectors, and deletes whole affected conversations using message_evidence (includes all provided passages); removes managed file/temporary copies/thumbnails. Persist cleanup tombstone until filesystem deletion finishes; report failures. No original file removal. Exclusion record prevents watched-folder reimport; provide restore action. On inaccessible/unmounted folder immediately exclude all affected docs and invalidate cache; do not interpret transient volume failure as file deletion. If confirmed file removed, purge derived data after reconciliation and show status. Citation preview only when source version/hash matches; stale citations indicate unavailable, not silently open newer version.

## Reference schema caveats
DDL uses composite FK to constrain active version ownership, but cross-table rules (published state, job leases, authorized files, valid evidence source, deletion fencing) require repository transactions and tests. JSON locators must be schema-versioned and validated; use PDF page index zero-based internally and display one-based. OCR bounding boxes normalize in original page/image coordinate space with orientation metadata. DOCX locator is paragraph/section index, not invented page. Keep snapshot excerpts only with explicit history retention and purge on removal. FTS5 secure-delete support varies by SQLite version; verify before enabling. See SECURITY.md for residual data limits.
