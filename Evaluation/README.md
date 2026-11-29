# Local retrieval and answer evaluation

## Held-out results · 2026-11-29

The held-out fixture contains 10 fictional evidence documents and 90 synthetic distractors, generated as 100 ten-page PDFs. Gold evidence is a verbatim passage with a one-based page number. The 25 distinct queries comprise 10 exact identifiers, eight same-language paraphrases, two English/German cross-language queries, and five unanswerable queries. The authored evidence and queries are separate from the development fixture. Distractor pages use short, repeated templates and the PDFs contain selectable text. The fixture measures the target corpus size with limited topic coverage and omits scans, conflicts, and follow-up queries. [Held-out fixture](held-out.json)

Apple M4, 16 GB unified memory, macOS 26.7.3, Xcode 26.2 Debug, system SQLite 3.51.0. Network access was denied for the evaluator process. The runner discarded one warm-up pass and measured three repeats of every query in each mode. Latency includes query embedding and retrieval across all 75 trials per mode. Hit and MRR score the 60 answerable trials per mode and require the gold text on the correct page. With one gold passage per query, Recall@5 equals Hit@5.

| Mode | Hit@1 | Hit@5 | MRR@10 | Mean ms | P50 ms | P95 ms |
|---|---:|---:|---:|---:|---:|---:|
| Keyword | 33/60 | 33/60 | 0.55 | 5.84 | 4.86 | 8.83 |
| Semantic | 54/60 | 60/60 | 0.95 | 33.71 | 33.71 | 42.74 |
| Hybrid | 54/60 | 60/60 | 0.95 | 48.37 | 48.25 | 64.44 |

Each mode found all 30 exact-ID trials at rank one. Keyword found 3/24 same-language paraphrase trials in the top five and 0/6 cross-language trials. Semantic and hybrid found 24/24 and 6/6 respectively. Keyword returned no passages for the unknown identifier. Semantic and hybrid returned passages for all unanswerable inputs because retrieval supplies candidates for the answer stage. [Raw retrieval trials](Results/e5-held-out-2026-11-29.csv)

Creating, importing and extracting the short PDFs took 0.71 s. Verifying, copying and loading E5 and running its pooling check took 4.31 s. Backfilling embeddings took 10.46 s. The app-format library occupied 6.34 MB and the model occupied 487.73 MB. `/usr/bin/time -l` recorded 1.56 GB peak RSS, 1.94 GB peak process footprint and zero swaps. The full retrieval run took 24.57 s. These are evaluator process measurements with local E5 loaded. The separate Apple Intelligence service is outside the footprint measurement. [Profile data](Results/e5-held-out-profile-2026-11-29.json)

### Apple Intelligence answer evaluation

One pass of the 14 natural-language questions used the app's streaming answer and citation validation path after hybrid retrieval. Manual review against the fixture found six fully correct answers, one partial answer that omitted the median qualifier, and three withheld responses among ten answerable questions. Both cross-language answer attempts were withheld. Three of four unanswerable questions abstained. The fourth inferred a jurisdiction from an unrelated, verbatim citation. All eight displayed answers passed ID and quote validation, and seven cited the gold page. This establishes a remaining release-quality gap in factual support and abstention.

The first request showed a provisional draft at 4.13 s and finished in 5.75 s. In 13 subsequent requests the median first draft was 1.69 s and the median completion was 3.09 s. Their P95 values were 1.88 s and 6.58 s. The Apple model is managed by macOS and response quality can vary across runs. [Raw answer trials](Results/apple-held-out-2026-11-29.json)

## Development results · 2026-11-29

The fixture contains 10 fictional documents and 20 answerable questions, split evenly between exact identifiers and English or German paraphrases. Each question has one annotated target passage. The passages and questions were written for the development split. The corpus is small and omits unanswerable questions. [Fixture](development.json)

Apple M4, 16 GB unified memory, macOS 26.7.3, Xcode 26.2 Debug build, and the pinned 384-dimensional E5 model. The runner verified and copied the model into a temporary directory, then loaded it locally with network access blocked for the process. It checked masked pooling on a padded batch and confirmed that long passages produced multiple embedding windows. It discarded one warm-up pass and recorded three repeats of every query per mode. Time covers retrieval, including query embeddings when used. It excludes setup, indexing, and answer generation.

| Mode | Hit@1 | Hit@5 | MRR@10 | P50 ms | P95 ms |
|---|---:|---:|---:|---:|---:|
| Keyword | 30/60 | 30/60 | 0.50 | 0.65 | 0.91 |
| Semantic | 60/60 | 60/60 | 1.00 | 10.29 | 14.89 |
| Hybrid | 54/60 | 60/60 | 0.95 | 12.81 | 16.49 |

All 30 hybrid identifier trials landed at rank one. The German water-temperature paraphrase reached rank one in semantic and hybrid on every repeat. Hybrid ranked six paraphrase trials lower than semantic, while still returning every target in the top five. [Raw measurements](Results/e5-development-2026-11-29.csv)

## Reproduce

Install Xcode’s Metal Toolchain and prepare the pinned model folder using the project [setup guide](../README.md#optional-semantic-search-setup). From the repository root, substitute that model folder for `.build/e5-assets` if needed.

```sh
(cd LocalMindMLX && xcodebuild -scheme E5Evaluation -destination 'platform=macOS,arch=arm64' -derivedDataPath ../.build/evaluation build)
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  .build/evaluation/Build/Products/Debug/E5Evaluation \
  .build/e5-assets Evaluation/development.json > .build/e5-development-results.json
/usr/bin/time -l /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  .build/evaluation/Build/Products/Debug/E5Evaluation \
  .build/e5-assets Evaluation/held-out.json > .build/e5-held-out-results.json
```

Add `--answers` to the held-out invocation to run the Apple Intelligence evaluation. The evaluator writes query ID, mode, repeat, elapsed milliseconds, result count, and target rank when found. P95 uses the nearest-rank percentile. The development run also checks exact identifier preservation and the water-temperature paraphrase.
