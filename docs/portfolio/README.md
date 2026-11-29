# Local Mind portfolio assets

The demo shows the native macOS app using fictional North Harbour documents. The on-device answer and the highlighted PDF passage are from the running app. The video edits the captured screens into a walkthrough.

| File | Format | Suggested alt text or description |
| --- | --- | --- |
| [hero.webp](hero.webp) | 1920 × 1080 WebP | Local Mind for macOS shows an on-device answer with a citation to a highlighted PDF passage. |
| [hero-mobile.webp](hero-mobile.webp) | 1080 × 1350 WebP | Local Mind for macOS shows an on-device answer with a citation to a highlighted PDF passage. |
| [local-mind-demo.mp4](local-mind-demo.mp4) | 1920 × 1080 H.264 MP4, 16.4 seconds, silent | A walkthrough from keyword search to an on-device answer and the cited page of its source PDF. |
| [keyword-search.webp](keyword-search.webp) | 1440 × 900 WebP | Keyword search for INV-2026-00429 finds a calibration passage on page 2 of the North Harbour Field Report. |
| [source-citation.webp](source-citation.webp) | 1440 × 900 WebP | The answer cites page 2, where the source PDF records a temperature of 12.4 degrees Celsius. |
| [hybrid-retrieval.webp](hybrid-retrieval.webp) | 1440 × 900 WebP | FTS5 keyword search and optional local E5 semantic search feed reciprocal rank fusion, which ranks source passages. |
| [app-icon.webp](app-icon.webp) | 512 × 512 WebP with alpha | Local Mind app icon, a magnifying glass on a document. |

## Website embed

Place the files in your site's asset directory and adjust the paths below. Use the landscape hero as the video poster.

```html
<picture>
  <source media="(max-width: 600px)" srcset="hero-mobile.webp" width="1080" height="1350">
  <img src="hero.webp" width="1920" height="1080"
       style="width: 100%; height: auto;"
       alt="Local Mind for macOS shows an on-device answer with a citation to a highlighted PDF passage.">
</picture>

<video controls muted playsinline preload="none" poster="hero.webp"
       width="1920" height="1080" style="width: 100%; height: auto;"
       aria-label="Local Mind product walkthrough">
  <source src="local-mind-demo.mp4" type="video/mp4">
</video>
```

## Video description

Keyword search finds calibration record `INV-2026-00429` in a fictional field report. In Ask, the on-device model answers that the north pier reference sensor recorded 12.4 degrees Celsius. Citation S1 opens page 2, where Local Mind highlights the original passage.

## Artwork provenance

The teal paper backdrop was made with the built-in ImageGen tool. The icon comes from the project. The app UI and document excerpts come from production screens captured in an isolated sandbox with synthetic fixtures.

<details>
<summary>Backdrop generation prompt</summary>

> Use case: product-mockup
>
> Asset type: wide background plate for a portfolio hero featuring Local Mind, a native offline macOS document search app. A real app screenshot will be composited on top later.
>
> Art direction: calm editorial product photography, dark midnight ink and muted mineral teal, matte paper and subtle physical texture, quiet directional studio light. Behind the right edge and lower-right corner only, a few oversized thin sheets of pale cool paper with faint embossed rules, arranged like an orderly document stack, edge-lit in mint; no printing. Deep near-uniform ink on the left third and very low contrast across the middle so a real screenshot and a small headline can be placed on top. Sparse, tactile and meticulous. Edge-to-edge landscape composition, 16:9 target. No text, no lettering, no branding, no display hardware, no mock app interface, no icons and no watermark.

</details>
