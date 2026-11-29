# Security and privacy

## Threat model
Protect confidential user documents against accidental network transmission, cross-collection leakage, stale evidence, untrusted documents, unauthorized filesystem access and unintended persistence. A compromised OS, privileged local attacker or unlocked user account is outside the MVP threat model. Sandbox and FileVault are not app-level encryption; do not claim guaranteed forensic erasure or protection from other privileged processes.

| Risk | Required control |
|---|---|
| Data leaves device | No cloud APIs, analytics, remote crash reporting, PCC, or external inference. Explicit model-only download consent; prefer manual local model install/no network entitlement for earliest builds. Audit dependencies, disable implicit downloads, test offline. |
| Unauthorized access | Sandbox, read-only selected files, scoped bookmarks, no broad permissions, path containment, symlink avoidance, recheck on use. |
| Prompt injection | Separate evidence from instructions; no tools/actions, reject fabricated citations, sanitize rendered Markdown (no remote images, HTML or automatic URL opening). User confirms external links. |
| Corrupt files / archive bomb | Size/page/pixel/expanded size caps, safe parsers, no external entity resolution, cancellation/time bounds, reject unsupported/encrypted formats safely. |
| Stale/inaccessible source | Reconcile and suppress old index, validate version at response finalization, invalidate jobs/cache when scope changes. |
| Deleted sensitive data | Fence jobs, remove index, FTS, vectors, snapshots, dependent chats, caches, temporary files and managed originals; never remove referenced original. Exclusions prevent reimport. |
| Logs and fixtures | Redact paths, content, queries, answer and bookmark data; structured error codes only. Synthetic fixtures; no personal files in git or reports. |
| Dependency supply chain | Pin reviewed releases/revisions, verify model hashes, licenses and distribution terms; no arbitrary remote code or model scripts. |

## Deletion details
Logical removal occurs transactionally; persist pending cleanup and retry filesystem removal after commit. Use SQLite secure_delete where appropriate, FTS5 secure-delete only where verified supported, checkpoint/truncate WAL when safe and compact as appropriate; test whether old terms remain searchable and no live rows/caches survive. SQLite/WAL pages, APFS snapshots, backups and SSD wear leveling can retain remnants; no forensic erasure promise. Clear library removes chats, index, exclusions/watch config, thumbnails and managed files; confirm before action, models separately optional. Missing authorization immediately excludes affected content from search/preview; hide affected chat content pending reconciliation. Confirmed deletion follows same purge policy. Do not auto-delete external folders or revoke system settings.

The app enables SQLite and FTS5 secure deletion, rebuilds the FTS index once for existing libraries, and keeps SQLite temporary tables in memory. Startup and cleanup attempt to truncate the WAL. Active readers can defer truncation until the next checkpoint. Reference previews and managed copies are regular files in the app container. Deletion unlinks those files and can leave copies in APFS snapshots and backups. [SQLite PRAGMAs](https://www.sqlite.org/pragma.html) · [FTS5 secure-delete](https://www.sqlite.org/fts5.html#the_secure_delete_configuration_option)

## Release gates
Review entitlement list and privacy labels, test with network disconnected after setup, inspect network activity with real device tools, verify asset download isolated from data path, test malicious PDF/text and scope/deletion races, document known risks and backup behavior. App Store or notarization not guaranteed; distribution and legal terms require owner approval.
