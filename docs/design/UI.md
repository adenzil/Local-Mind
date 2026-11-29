# UI/UX design system

The app should feel like a native macOS research tool, not a web chatbot. Wireframes are editable SVG references; they are not pixel-perfect mandates, production SwiftUI, or evidence of a working app. All sample documents are fictional. Implement native semantic styling and system typography instead of drawing UI from the SVGs.

## Design direction
- Calm, compact, evidence-first; native sidebar, unified toolbar, split panes, document viewer. Use `NavigationSplitView`/`HSplitView` as appropriate; maintain selection and pane width across launches. Use AppKit/PDFKit bridge for real source viewing.
- Suggested desktop default 1200×800 pt, minimum usable 780×560; sidebar 210–250, workspace flexible min 360, inspector 300–420. Hide/collapse inspector at narrow widths; sidebar toggle and sheet/popover work without fixed widths. Window sizing is a suggestion, not a constraint on native controls.
- Use system SF Pro text and SF Symbols; prefer `Font.body`, `.headline`, `.caption` and semantic colors. Visual guide light palette: canvas #F7F8FA, surface #FFFFFF, sidebar #EEF1F4, primary #19232D, secondary #62707E, divider #DCE2E8, accent #147D78, selection #E0F1EF, warning #A86615, error #B84242. Dark mode derive from system adaptive colors; do not use these hex values as fixed UI colors. Accent used sparingly; status accompanied by text/icon. Native vibrancy optional, legibility first.
- Spacing: 4/8/12/16/24/32 pt, compact row 36–44 pt, controls ≥28 pt native height; 8–12 pt radius for nonnative cards. Avoid excessive cards, gradients, fake traffic lights, custom title bar, or decorative animations. Let OS render toolbar and window controls.
- Native toolbar actions: add files, add watched folder, search/ask segmented control, scope selector, source inspector toggle. Keyboard: Cmd+O import, Cmd+F focus search, Cmd+N new chat (when appropriate), Cmd+1 library, Cmd+2 search, Cmd+3 chat, Cmd+, settings, Esc cancels active task/closes sheet. Validate conflicts with system shortcuts. Tab navigation, VoiceOver names for buttons/source cards/status, not color alone. Respect increased contrast, reduced motion and dynamic type/accessibility preferences.

## Navigation and screens
| Screen | Layout/behavior | Wireframe |
|---|---|---|
| Onboarding | Welcome + explicit privacy/readiness. Continue in search-only mode without downloading. No account. | [01-onboarding.svg](01-onboarding.svg) |
| Library | Sidebar collections/folders; table sortable by name/type/status/date. Select row → inspector details; multi-select operations. Empty state drag/drop and file chooser. | [02-library.svg](02-library.svg) |
| Import | Sheet with files/count, Import a copy / Reference originals radio, collection optional, summary and action; folder sheet separately confirms recursion and scope. | [03-import.svg](03-import.svg) |
| Search | Input, scope and optional file filters; keyword/semantic/hybrid status; results with snippet, source page, exact match emphasis, source preview. No-result advice. | [04-search.svg](04-search.svg) |
| Ask | Chat messages, composer, scope label, streaming/cancel, evidence list and right-hand source viewer. | [05-ask.svg](05-ask.svg) |
| Indexing | Job list, progress/state, retry/cancel and actionable error; overall counts. | [06-indexing.svg](06-indexing.svg) |
| Settings | Local model readiness, opt-in setup and disk storage, watch controls, privacy and history deletion. | [07-settings.svg](07-settings.svg) |

## Key flows
1. First run → onboarding privacy notice → readiness → continue search-only or enable Apple Intelligence (user controls OS) → empty library → import sheet → progress → ready. No network needed for keyword search.
2. Import files via toolbar/drop, select copy or reference, optional collection, preview count and unsupported files, confirm. Never silently convert reference to imported. Add folder separately with recursion and review; report permission scope.
3. Search from sidebar or toolbar, scope All / collection / selected documents, results display title, location and exact snippet. Clicking opens source and highlights matching range if available. If highlight can't be resolved, show page + excerpt with explanation. Empty query shows helpful suggestion; zero results no AI claim.
4. Ask with selected scope → retrieve → streaming provisional draft labeled `Checking sources…` → validated answer with `[S1]` chips → source click updates inspector and scrolls PDFKit to actual page. Unsupported answer shows evidence list and insufficiency message, not invented source. Stop button cancels; switching scope cancels stale result. Do not render remote images/links automatically.
5. Referenced file changed or missing → status stale/missing/inaccessible, source disabled with reason, retry/re-authorize. Active search excludes it. Removed file confirmation explains dependent chats and copies; original never removed for reference. Folder exclusions manageable.

## State matrix
| Area | State | Treatment |
|---|---|---|
| Library | Empty | Add files/drop area, Add watched folder secondary, no model gating |
| Library | Pending / processing | Icon + stage, progress if known, cancel action |
| Library | Failed | Specific error and retry where recoverable |
| Library | Missing / inaccessible / stale | Gray state + explanation, reauthorize/reindex, excluded from retrieval |
| Search | Model missing | Keyword results + `Semantic search not set up` affordance; never fake semantic mode |
| Search | No results | Try keywords, broaden scope, check indexing; clear query |
| Chat | Model unavailable | Search-only explanation + settings action and evidence; composer may offer search |
| Chat | Retrieving / streaming | Progress, Stop, draft marked provisional; validate before final |
| Chat | Insufficient / conflict | Clear state, passages and limitations; no confidence percentage |
| Chat | Cancelled / failed | Discard draft, retry once where appropriate; no fake completion |
| Source | Version changed | Snapshot excerpt labeled outdated if allowed, no current-page claim; unavailable source hidden if authorization lost |
| Indexing | Paused memory | Explain pause, resume when safe; don't block search |
| Settings | Model download | Explicit size/source, progress, cancel, checksum failure, remove assets |
| Settings | Deleting data | Confirmation summary, progress and cleanup failures |

## Component contract
`DocumentRow` (title/type/status/storage/date), `ScopePicker` (all/collection/selected, explicit empty means none), `SearchHitRow` (title/location/snippet), `CitationChip` (stable source ID, accessible label, disabled when unavailable), `SourceInspector` (PDF/image/text, locator, original version, selection), `IndexJobRow` (stage/progress/retry/cancel), `ModelStatusRow` (available/missing/setup/error), `OfflineStatus` (accurate local inference, not a claim of network isolation), `EmptyState` (title/description/primary action), `ErrorBanner` (code translated to human message, safe logs). Prefer reusable small SwiftUI views and preview data only. Inspector should remain accessible through keyboard and VoiceOver; source citation links navigate inside app only.

## Acceptance
M0 native three-pane shell and adaptive resizing; M1 real source jump; M5 all states, keyboard/VoiceOver and light/dark mode reviewed. Use SVGs for hierarchy and content, not visual exactness; native controls take precedence over pixel layout. Screenshots of real implementation should be added later using fictional data.
