# Verification and AI evaluation

## Test pyramid
- Swift Testing deterministic tests for Domain, chunking, FTS parser, ranking, normalization, context budget, citation validation, repository version/deletion/lease invariants; use test doubles only here.
- SQLite integration tests in fresh temporary DB: migrations, FTS trigger consistency, active-only queries, scoped filter-before-limit, composite ownership, publish atomicity, rollback, interrupted jobs, version updates, model changes, delete cascade and purge of all evidence-dependent chats. Verify `PRAGMA foreign_key_check` and integrity checks.
- Real extraction integration fixtures: PDF digital/scan/mixed, rotated image, DOCX malformed ZIP, German, missing file, duplicate, empty, size limit. No personal documents.
- UI tests: import, search, source navigation, cancel, retry, model not ready, scope, folder permission, delete, keyboard, resize, dark/light and VoiceOver manual checks. No real model downloads in default tests.
- Hardware integration opt-in: actual Apple Foundation Models and E5/MLX, network disconnected after setup, Apple Intelligence disabled, cold/warm inference, memory pressure, model unload, actual citation preview. Report skipped hardware tests and reasons. CI only deterministic tests if unsupported.

## Evaluation corpus
100 synthetic or publicly licensed documents / ~1,000 pages and 200 questions, with page/span gold evidence, answer variants, answerability, language and category. 20 contracts, 20 invoices, 20 technical docs, 15 research, 15 scans, 10 German-language docs (categories disjoint for accounting; language tags can overlap). Split by document group to avoid leakage (60% dev, 40% held-out), ensure each category and unanswerable questions in both; reserve 20% questions as unanswerable across splits. Cross-doc questions must reference files in same split. Include exact IDs, paraphrases, OCR, conflicts, German queries over English docs and vice versa, follow-ups. Record provenance and licenses. Start small with 10 docs / 20 questions at M1; expand gradually.

JSONL format (fictional example):
```json
{"id":"q001","split":"dev","query":"How long is the notice period?","scope":["contract-01"],"answerable":true,"expectedAnswer":"Three months","goldEvidence":[{"document":"contract-01","page":8,"quote":"The notice period is three months."}],"tags":["contract","paraphrase","en"]}
```
Stable fixture IDs independent of DB row IDs; page one-based in dataset. For unanswerable use empty evidence, null answer. Keep benchmark script and raw result CSV/JSON in Evaluation; avoid storing raw private queries.

## Metrics and initial targets (not measured)
| Metric | Definition / target |
|---|---|
| Recall@5 | fraction of gold evidence spans retrieved in top 5, averaged over answerable questions; ≥90% provisional |
| Hit@5 | fraction of answerable questions with at least one gold span in top 5 |
| MRR@10 | mean reciprocal rank of first relevant chunk, 0 if absent in top 10 |
| Answer correctness | human rubric correct/partial/incorrect with denominator; ≥85% fully correct provisional |
| Citation support | supported factual claims / claims requiring support, plus ID and quote validity separately; ≥95% provisional |
| Abstention | correctly abstained unanswerable / all unanswerable; ≥90% provisional; also report false abstention on answerable |
| Retrieval P95 | warmed keyword <100ms, hybrid <500ms on target fixture |
| TTFT | warm generation <3s provisional, report cold separately |
| Resource | peak physical footprint, swap/pressure, indexing pages/sec, disk size; app indexing <2GB aspiration (not including OS service) |
| Privacy | zero external inference requests, offline full pipeline after setup |

Compare BM25, semantic, RRF (and optional Core Spotlight only later); same corpus, scope and hardware; exact IDs and multilingual subsets separately. Report mean, P50/P95, sample counts, failures, model/package/OS revisions, chip, memory, build config, chunking parameters, date and repeat count. Run ≥3 repeated performance batches, warmup separately. Never tune on held-out data. Avoid external LLM judges; manual rubric or deterministic checks. Regression gate: no scope leaks, invented citation IDs, partial-index exposure or data transmission even if quality targets missed. Record real results, never substitute targets for results.
