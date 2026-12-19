# Archive Processor — Reference

Reference detail moved out of `CLAUDE.md` by W40.docs-startup-size (2026-10-29); `CLAUDE.md` holds the rules. It adds mechanism and history; it never relaxes a rule in `CLAUDE.md`, and a rule stated more strictly here still binds.

Read the section you need; don't load the whole file. The sections below are the original guide's text, with
retirement updates such as W49.corpus-legacy-retire applied where the implementation changed. The first two parts (the functional description, then the
project structure and implementation map) moved here whole. The last part keeps the full original wording of the
three sections `CLAUDE.md` now states compactly (concurrent development, verification, releasing), for the rationale
and detail behind its rules.

---

## Primary Function 1: OCR

### LLM Provider & Model Selection
Dropdown menus for provider and model. The **built-in** models are those listed below — don't silently add others to the built-in lists. Alongside the cloud providers, Settings offers an on-device **Apple Vision** transcription backend; users can also add extra model IDs, point at an OpenAI-compatible endpoint, or drive a signed-in **Local Agent CLI** (Claude Code / Gemini / Codex).

**Anthropic**
- claude-sonnet-5-5 (default; W41.app-openrouter-claude): the route table's reading row, 96.48 NES on the owner's 96, measured through the owner's Claude plan (`claude -p`) and carried with no parity check; a relative of the truth's drafter Claude Opus 5.5. $2/$10 per million tokens, half in a batch (Anthropic's list, 2026-11-18). Adaptive thinking at the user's level (`ThinkingLevel.anthropicThinkingFields`; Claude 4.7 and later refuse a `budget_tokens`)
- claude-sonnet-4-6, claude-opus-4-6: not measured

**Google Gemini**
- gemini-4-hydrogen (default for cloud OCR and text-only unified metadata, W52.proc-promote-gemini4-hydrogen). Low by default, High selectable for OCR, 1,048,576-token context, $1.50/$7.50 per million input/output tokens and $0.075 cached input. Direct batch is half price. [Configuration and measurement card](../ArchiveOCRBench/README.md#gemini-4-hydrogen).
- gemini-3.8-flash (faster, lower-cost option; a page it refuses goes to a second reader — `OCR/OCRRefusalFallback.swift`, in the order `availableRoutes` builds them from what is set up: Claude (plan, else key), Qwen3.6 27B on OpenRouter, OpenAI `gpt-5.4-mini`, then Mistral OCR)
- gemini-3.5-flash-lite
- gemini-3.1-flash-lite
- gemini-3.5-flash
- gemini-3.1-pro
- gemini-3-flash-preview
- gemini-2.5-flash
- gemini-2.5-flash-lite
- gemini-2.5-pro

**Mistral**
- mistral-ocr-latest (Mistral OCR 4.1 when the bench read it: 93.01 NES, priced at its flat $4 per 1,000 pages)
  - Note: Mistral returns markdown-formatted text

**OpenAI (ChatGPT)** — first-class provider (`LLMProvider.openai`, W13.oai-1/2/3), routed through the reused `OCR/OpenAICompatibleClient.swift`; BYO OpenAI API key (Keychain account `OpenAI`).
- gpt-5.4-mini (default since W43.app-guide-refresh: the only OpenAI model the bench read, 94.81 NES, $5.55 per 1,000 pages)
- gpt-5-nano
- gpt-5-mini
- gpt-5.4
- gpt-5.5
  - Note: model IDs + per-1M pricing are the current GPT-5 generation from the owner-provided SoCOCRbench source (2026-07-16), ordered cheapest→flagship after the default; a **live-key OCR smoke** is the final ID confirmation (Daemon Report). All five are marked `supportsThinking` and take `reasoning_effort` from the Thinking level (gpt-5.4-mini included: OpenAI lists reasoning-effort support for it, default `none` — `Models/ProviderModels.swift`). No batch or LLM-rotation path in v1 (like Mistral) — local Vision handles rotation; OpenAI Batch API is a later phase.

**OpenRouter** — first-class provider (`LLMProvider.openrouter`, W41.app-openrouter), through `OCR/OpenAICompatibleClient.swift` `openRouter(model:apiKey:)`; BYO key (Keychain account `OpenRouter`). Its measured models are `OpenRouterRoute.catalog` (`Models/ProviderModels.swift`), each pinned as the bench ran it (`provider.order`, `allow_fallbacks: false`, a `max_price` at the pinned price). The measured Gemini and GPT models come first, on their makers' own endpoints (`makerRoutes`, W41.app-openrouter-any; the bench read every one this way, `ocr_cloud.py`), so one OpenRouter key reaches the app's recommended route:
- google/gemini-4-hydrogen (default, standard Google AI Studio excluding Flex and Priority). Its listed rates match the direct API. The public OCR experiment used Antigravity, and the OpenRouter route has its own unmeasured label.
- google/gemini-3.8-flash, google/gemini-3.5-flash-lite, google/gemini-3.1-flash-lite, google/gemini-3.5-flash, google/gemini-3.1-pro-preview: Google AI Studio; openai/gpt-5.4-mini: OpenAI; anthropic/claude-sonnet-5.5: Anthropic (W41.app-openrouter-claude)
  - Each carries its maker's model's figures (the same route-table row), image and thinking tokens, and Gemini's refusals and their second reader (`LLMModel.measuredModel`). Reasoning: the bench's effort (low for 3.8 Flash and 3.1 Pro, minimal for the rest), or the user's Thinking level on a thinking model (High adds the direct clients' 8,000-token budget to the bench's 8,192). No `quantizations` (a maker serves its own weights); `require_parameters: true`; OpenAI's endpoint gets no temperature and reads the image at `detail: high`, as the bench sent them. Gemini's RECITATION through OpenRouter (`native_finish_reason`, or a provider error naming it) is the `Recitation` refusal, a `content_filter` finish its native reason. No batch: the standard price only. Price: OpenRouter's listing for the pinned endpoint, else the maker's own plus a tenth (Gemini 3.8 Flash listed $0.825/$4.125 against Google's $0.75/$3.75 on 2026-11-18). Claude Sonnet 5.5 (W41.app-openrouter-claude): the id is the listing's (`ocr_cloud.py`, the frozen catalog of 2026-10-14); its reading figure is the route table's plan row (96.48 NES through `claude -p`, the Settings note says it is a relative of the drafter Claude Opus 5.5) and its windows' the `window-claude` row (88.9%); reasoning low, as the bench sent it there (the endpoint refuses off); no temperature, as for OpenAI. Its windows go through `Segmentation/WindowTransports.swift` `OpenRouterClaudeWindowTransport` (the Anthropic request: "Page n:" before each image, no temperature, no thinking, 4,096 tokens) when there is no Anthropic key and no `claude`, except in the mix (its ChatGPT half is not a measured OpenRouter route). Opus 5.5 and Haiku 4.5 are not routes (one development box; NewsBench's layout table): they stay unmeasured listing models. A user with only an OpenRouter key gets these rows' routes through it (`SettingsRouteTable.Route.appRoute(keys:)`: the settings sheet, Re-OCR's ranking, page-kind routing).
- The open models, at their `quantizations`, temperature 0:
- qwen/qwen3-vl-235b-a22b-instruct, deepinfra fp8 (94.01 NES, every page answered, $1.22 per 1,000 pages: the rule table's pick with no second reader for failed pages; the default until W41.app-openrouter-any)
- qwen/qwen3.6-27b, chutes fp8, reasoning off (95.38 answered, $1.94)
- z-ai/glm-5.3-flash, z-ai fp8, reasoning minimal (measured for segmentation; its OCR is not)
- qwen/qwen3.8-flash, alibaba (lists no precision; pinned as `unknown`), reasoning off (95.11 answered, 3 refusals, $0.60: the pick with a second reader)
- qwen/qwen3.5-9b, deepinfra bf16, reasoning off (93.38 answered, $0.25: the pick under a $0.60 cap)
  - Figures: the rule table's reading rows (`segbench-results/settings-routes.json`, W43.app-guide-refresh), whose `app_route` links each row to the model here.
  - Note: a model outside the catalog gets no client, so no call goes unpinned. No batch, no LLM rotation (local Vision), Qwen3.6 27B is the refusal second reader after Claude, ahead of OpenAI `gpt-5.4-mini` and Mistral OCR (`OCRRefusalFallback`, W41.app-openrouter-fu1). A 200 whose `finish_reason` is error, or an in-body provider error, is a failed page (code 503, retried), never a transcription. GLM-5.3 Flash is also the segmentation approach `glm` (`Segmentation/WindowTransports.swift` OpenRouter arm; `segbench-results/options.json`, written by `method_openrouter.py option-glm`).

**Apple Vision (on-device)** — first-class local transcription backend (`LLMProvider.appleVision`, W13.vision-1/2) using `VNRecognizeTextRequest`; model `macOS Vision`. It has no API key, network request, or per-page cost. The Settings backend picker exposes language, fast-recognition, minimum-confidence, and custom-vocabulary controls; the run snapshot carries them through Process Files and Live Capture. Clear **Languages** to let Vision detect the language on each page. Enter comma-separated tags to set explicit languages in priority order. The default is `en-US`. The read-poorly flag for Vision is calibrated for the English settings, so it does not apply in auto-detect mode. With **Use an LLM for text-only judgement** off, Vision runs entirely offline with **No tagging**. With it on, Vision still performs image OCR locally, then a separately selected **direct** LLM receives only the extracted text for classification, segmentation, date extraction, and generated tags — no image bytes, image URL, gateway, or Local Agent route enters that second call. Batch and LLM rotation remain off; CPU-bound Vision work uses the Mac's performance-core count. Vision is best on clean typescript and weaker on handwriting or heavy skew, where a cloud VLM can be stronger. A fresh setup starts with it as the Reader (owner, 2026-11-23, W49.proc-local-ocr-onboarding): closing the first-run interview applies it only where no reader was ever stored.

**Cheap-first OCR cascade** (W41.app-ocr-cascade, `OCR/OCRCascade.swift`; off by default). Settings → **Escalate failed pages to** picks one built-in model of any keyed provider; on the direct-provider path a page the run's model fails on (`length`, `unparsable`, a no-text server error, a Gemini refusal) is read again by it. Never escalated: transport errors, timeouts, 429/503/529, key/quota/request errors, a remote gateway, the Local Agent, Apple Vision as first reader. A per-run breaker (`OCRCascade.Breaker`: 20, then at most a quarter of the pages) bounds the spend; the choice is frozen in the run snapshot and the paid-batch journal; the kept text is marked in `OCRResult.secondReader`. Every client fails a cut-off reply as `length` rather than saving the cut text. Full trigger list, the Vision word-count option and the failure path: `KNOWN_ISSUES.md` §W41.app-ocr-cascade. Contract: `scripts/test-ocr-cascade.sh`.

**Institutional computing import** (W41.app-institutional-compute, `OCR/InstitutionalComputeImport.swift`, `Views/OCRView+InstitutionalCompute.swift`). The Files tab's **Use institutional computing text…** takes the cluster-neutral kit's bulk `--out` folder (`scripts/segbench/institutional-compute/README.md` §Bulk), chosen per run. `InstitutionalComputeImport.load` reads `_meta/**/*.json` off the main actor, requiring the input image's SHA-256, model and nonblank `cluster` name. Nothing is inferred from filenames or from the institution: missing provenance matches nothing. At Start it freezes into `SessionProcessingConfig.institutionalComputeImport` on the page-reader path (direct provider, non-batch; no gateway, Local Agent, Apple Vision or pre-OCRed input). `performOCRCall` hashes each input before rotation; a match takes the cluster's text and uses only on-device Vision for the turn when rotation is enabled (W49.proc-import-rotation). The PDF places that text using the corrected image. Tagging that creates tags, document merging, or collection segmentation keeps one text-only classification call to the run's model (failure leaves the page unclassified). Other matched pages make no classification request (W49.proc-instcompute-classify). `OCRResult.imported` records cluster, model, preset, precision, job and kind; the PDF header names `<cluster> · <model> (<precision>, job <id>)`, with both labels made safe for the header's separator and single line. The metadata hash and reader must still match at use time. Every other page is read as usual; estimates still count every page. Retry/Rotate & re-run always requests a fresh read. `PendingRunRuntimeConfig.institutionalComputeFolder` reloads the folder on resume (gone folder → no import). Read-only: nothing writes to the bulk folder or inputs. No migration: no app output has been kept. Limits: `KNOWN_ISSUES.md`. Contract: `scripts/test-institutional-compute-import.sh`.

**Each page's reader by its kind** (W41.app-page-kind, `OCR/PageKindClassifier.swift` + `PageKindRouting.swift`, `Views/OCRView+PageKind.swift`; off by default). Settings → **Send handwritten pages to a handwriting reader**. The file list classifies each dropped image on this Mac (W41.bench-kind-classifier's recommendation: Vision text lines, ink periodicity, tables and the image feature print into two logistic regressions, weights bundled from `segbench-results/kind-classifier-model.json`, about 0.6 s a page, macOS 26) and splits them two ways (owner, 2026-11-24, `W49.proc-pipeline-prune-ok` 2): a handwritten (or mixed) page takes the first handwritten pick in `OCRPageGuidance` among the built-in models of keyed providers, and every other kind keeps the run's model; a page under 0.8 confidence, with no kind, or with no runnable handwritten pick keeps the run's model too. The split applies to every reader (W50.beta2-proc-r5-page-kind-subscription-gateway, [`ROUTE_GUARDS.md`](ROUTE_GUARDS.md)): a direct cloud run takes the best keyed handwriting model; Apple Vision, a downloaded model and a gateway take a stronger download on this Mac (`W49.proc-kind-split-mac`); the AI subscription's Local Agent takes its maker's handwriting model through the same signed-in CLI (none today: Claude Code and Codex have no measured pick, and the Antigravity CLI names its own models, not the API ids; W50.beta2-proc-gemini-agy-route), never a keyed API. Each row shows the kind and reader with a menu to choose another; the cost pane has a batch menu and a caption, and the estimate adds each routed page's price less the run model's. At Start the choices are frozen into `SessionProcessingConfig.pageReaders` (and the resume record); `performOCRCall` reads a planned page with its model on the direct, non-batch path only (a missing key at read time keeps the run's model), passes it on to the cascade, and records `OCRResult.pageReader` (kind, confidence, reason, reader, prices), which names the reader in the PDF header and adds the price difference to the run history. Limits: `KNOWN_ISSUES.md`. Contract: `scripts/test-ocr-page-kind.sh` (with a parity check against the bench's own predictions when its private cache is present, and the per-kind pin below). **The one list of kinds** (W42.int-s3, `OCR/PageKinds.swift`): `PageKindName` holds the classifier's four, whole newspaper pages, and the asked kinds (clippings, registers, mixed); `PageKind.detect` ignores Finder tags for page-kind evidence, while its reader and PDF kind follow the classifier's hand; Handwritten and Statistics (→ forms) affect only calls below 0.8 without lifting confidence (owner walkthrough 2026-11-13, option (c)). Otherwise it takes the newspaper call (VisionOCRKit's `EnginePageKind.readNewspaper`, the engine's banded reading, only on a page the classifier calls printed), then the classifier, and carries photographed (`EnginePageKind.isPhotograph`) as a second axis. `PageKind.routingKind` reads clippings as the classifier's hand, newspapers as print, registers as forms and mixed as the hand, so only a handwritten or mixed routing kind leaves the run's model; `headerKind` writes the header's four values. The clipping's separate `readingKind` survives the frozen plan and run record, while its semantic `kind` remains clippings for layout and catalogue fields. The collection interview's measured and asked kinds come from the list. Measured per kind by `scripts/segbench/page_kinds.py` (`segbench-results/page-kinds.md`), pinned by the contract when its lists are on the Mac. **Read handwriting on typed pages** (W46.mixed-route-setting) and its **mixed-page pre-flag** download (W47.wh-mixed-preflag) were removed from the app on 2026-11-24 (`W49.proc-pipeline-prune-ok` 2: unmeasured on mixed pages, n = 2, and about 140 times slower on the Mac); the reason `handwriting` still decodes so an older run's record reads. VisionOCRKit keeps `MixedPagePreflag` (ATRIUM v4.3 as Core ML) and its parity check, `scripts/segbench/mixed_preflag_parity.sh`, for 2.0 (`W46.kinds-mixed-truth`).

**Box and folder labels into the container record** (W47.ct-processor-capture, `Capture/ContainerLabelCapture.swift`, `Views/ContainerLabelCard.swift`, `OCR/OCRProcessor+Containers.swift`; `SPEC/containers.md` §Reading a label). Settings → Live Capture → **Read box and folder labels** (on). In Live Capture a Box or Folder photo is read inside its own finalize: Apple Vision (accurate) on the photo, parsed by `ContainerLabelReader` (the run's OCR text where Vision reads nothing, reader `ocr-text+parser`), and with a non-local gateway one GPT 5.6 Luna call on the image for repository, collection title and number, date, accession and a box number Vision missed; with no gateway or a local one, Gemma 3 12B for repository, collection title and number and date from an existing local server or the reader downloaded in Settings → Capture (W49.proc-gemma-offer-download, `Capture/ContainerLabelGemma.swift`: `ct_read.py`'s prompt, temperature 0, 640 tokens; timed in `segbench-results/ct-gemma-route.md`; on mlx-vlm's server the prompt goes first and an upright JPEG photo is sent as the file itself, W49.proc-gemma-request-adopt, owner 2026-11-24; Ollama, LM Studio and other addresses keep the photo-first re-encoded request until tested). The card explains when Apple's Vision text or the run's OCR text supplied the proposals without a model. The read brings up the marker's card in the auto-advancing tag-card flow (`CaptureSession.containerFields`, persisted in the capture manifest; Save is durable before it acts, as the tag card). At Finish each filed marker's fields go into its collection folder's `.archivesuite/containers.json` (`ContainerInference.recordMarkers`), inside the move's own off-main task, its run starting at the marker's own PDF (`FinalizeOutcome.firstPDFs`); a companion marker is `startedByUser`. A newer or unreadable file is left alone and the summary says so, with `applyMarkers`' warnings counted. Process Files reads its box and folder labels the same way once outputs are in place (`organizeOutput` returns where it moved each PDF) and writes them as proposals for the Reader. The collection-name prompt is unchanged: the numbers it leaves out of the folder name are now kept in the record. Limits: `KNOWN_ISSUES.md` §W47.ct-processor-capture.

When the app-managed Qwen3-VL 8B is the run's Reader, Process Files and Live Capture at Finish can use it for
box or carton numbers the parser leaves blank. The app checks for a separate Gemma server before this pass
and runs Qwen after the app-managed Gemma stage returns. Each result is a proposal carrying its own reader.
The app takes only an explicit Box or Carton number, and there is no extra request for folder markers.

**An existing folder's labels** (W49.corpus-legacy-retire, `ArchiveCore/Containers/ContainerBackfill.swift`; `SPEC/containers.md` §Legacy label conversion). The former Tools ▸ **Read Box and Folder Labels** screen was corpus-specific and is retired. Existing material is converted by the adoption tool, which owns the reviewed legacy inventory and may use `ContainerBackfill`'s proposal primitives. Capture-time label reading and the general folder-tree/level-map paths remain available. Limits: `KNOWN_ISSUES.md` §W49.corpus-legacy-retire.

**A folder tree into the container record** (W47.ct-processor-intake, `OCR/OCRProcessor+Tree.swift`, `Views/ContainerLevelsSheet.swift`; ArchiveCore `ContainerTree`, `ContainerLevelsDraft`; `SPEC/containers.md` §The level map, "Route B in Process Files"). A folder dropped on Process Files or chosen in Add Files that holds folders brings up **Read the folders inside?**: **Read Folders Inside** walks it depth-first off the main thread (`ProcessFilesTree.collect`) and keeps each file's folders from the given folder down (`OCRView.droppedSubfolders`, "Folders kept" under the Files header); **Only Its Own Files** is the flat read as before. At Start the run refuses an output folder that is the given folder, inside it or its parent (`treeHoldingOutput`); with none of those, when the output folder has no `.archivesuite/container-levels.json`, `ContainerLevelsSheet` offers the map pre-filled from the tree (the given folder as level 1) with **Save and Start**, **Start Without Saving** and **Cancel**. The run takes the map as `OCRProcessor.outputSubfolders` (frozen into `PendingRunRuntimeConfig` and `PendingBatch`, restored by every resume); `uniqueOutputURL` files each output in its folders below the output folder (`outputFolder`, real folders only, else the output folder and a summary line), incremental skip checks each source's own folder, folder changes start a separate document for tagging and merging (W49.proc-tree-folder-docs), merging writes beside the document's pages, collection organisation gets only outputs and collections outside the tree, and a label's run is written in its tree folder. The pre-OCRed route takes no tree. Driver: test-collection-organize.sh ("tree:" lines); `PROCESSFILES_TREE=1` runs the real pipeline on a tree. Limits: `KNOWN_ISSUES.md` §W47.ct-processor-intake.

### Custom models, OpenAI-compatible gateway & Local Agent CLI (shipped)
- **Unmeasured OpenRouter models** (W41.app-openrouter-unmeasured): after the catalog, every model OpenRouter's listing (`OCR/OpenRouterListing.swift`, `GET /api/v1/models`, no key; read with the endpoint prices when Settings shows an OpenRouter model or the main window opens with an OpenRouter key, at most daily, an hour after a failure) says takes an image and returns text and has usable token rates or a per-image or per-request charge; then any id typed under Manage custom models (provider OpenRouter). Models with a per-image or per-request charge and typed IDs without usable rates show “price not estimated” (`LLMModel.unpriced`: no estimate or `max_price`; fixed in the run's model snapshot). This is how the app's Claude models and the unmeasured Gemini and GPT built-ins reach an OpenRouter key, by the listing's own ids. Marked "(not measured)"; no provider pinned (`OpenRouterRoute.unpinned`): `provider` is only `data_collection: "deny"` and, for priced models, `max_price` at the run's estimate price; reasoning only at the user's Thinking level on a model the listing says reasons (1,024 tokens of room at Low, counted in the estimate; the makers' High budget at High); temperature 0 except `openai/*`. Their training note is `SettingsTraining.unpinned`. Not in the model-test sheet (except typed ids), the cascade, page-kind picks, second readers or segmentation, which keep the pinned routes.
- **Custom models:** users can add extra Anthropic/Gemini model IDs, or any OpenRouter id (priced from its listing), via **Manage custom models…** in Settings (`Views/ManageModelsView.swift`, persisted by `Models/ModelSelectionStore.swift`) — so the dropdowns are not limited to the built-in lists above.
- **OpenAI-compatible gateway:** toggle **Use gateway** in Settings (`@AppStorage` `useGateway` + `gatewayBaseURL`/`gatewayModelID`, with a separate **Gateway** key in Keychain) to route OCR through any OpenAI-compatible chat-completions endpoint (self-hosted or proxied). Client: `OCR/OpenAICompatibleClient.swift` (reuses the shared `OCRPrompt.build`); config is carried as `GatewayConfig` (`Models/ProviderModels.swift`). The gateway path has **no** batch support (the Batch toggle is disabled). Its rotation calls ask `LLMRotationDetector.gatewayModel` (Gemini 3.7 Flash, the model W46.rotation-routes measured) whatever the OCR model; a model on this Mac behind the gateway field has no rotation call and falls back to local Vision (W46.rotation-default).
- **Rotation** (W46.rotation-default; Phase 4's rule, `execution-plans/processing-review/13-stage-rules/01-reading-copy.md`): the default `RotationMode.agreement` runs Apple Vision (`OCR/RotationDetector.swift`) and the bundled PP-LCNet (`OCR/RotationLCNet.swift`, `Resources/PPLCNetDocOri.mlpackage`, Apache-2.0, licence bundled; made by `scripts/segbench/rotation_lcnet_coreml.py`). Agreeing, they settle the page; otherwise a remote gateway or OpenRouter asks Gemini 3.7 Flash once, and a direct Gemini, Claude or OpenAI key asks the run's own OCR model (owner, 2026-11-24, `W49.proc-pipeline-prune-ok` 6: the separate unmeasured direct-key list, gemini-2.5-flash-lite, gpt-5.4-mini and claude-sonnet-4-6, is retired; the LLM comparative modes ask the OCR model too, a thinking model at its Low classification budget). If the call fails, Vision's answer stands and the page is marked `OCRResult.rotationUnsure`. With no cloud route the preview follows Vision's suggestion, otherwise PP-LCNet's, and remains unsure. When Vision says upright and PP-LCNet proposes a turn, the bundled Indra Tiny orientation model (Apache-2.0, converted to Core ML by `scripts/segbench/rotation_indra_coreml.py`) can clear the uncertainty with an upright probability above 0.95. The extra vote cannot apply a turn. A failed load or an inconclusive vote leaves the page in review. The run summary and history count those pages. OpenRouter uses the rotation model independently of the OCR model and honors the collection's no-training rule. The cost and time estimates use the gateway benchmark's per-call figures for both routes, and price a direct key's calls at its OCR model's rates. Charters and Arabic, Hebrew or Chinese pages: LLM comparative. Held-out figures (119 owner pages): free 5 wrong, 14 left; gateway 7 wrong. Checks: `scripts/test-rotation-rule.sh` (contract, no wire), `scripts/test-rotation-lcnet.sh` (the app's model against the bench's PaddleX answers: 476/476 held-out turns equal).
  - **One-click "Fill in OpenAI preset"** (W13.oai-3, W49.proc-fix-s025): fills the public endpoint (`https://api.openai.com/v1`), the default OpenAI model (GPT-5.4 mini), the display name, and the cost profile. The model ID and prices come from `LLMModel.openaiModels`. Requests through the public OpenAI gateway use `max_completion_tokens` and let the model use its default reasoning setting. Choose OpenAI under **Direct API** to set a reasoning level. Other compatible gateway addresses use `max_tokens` and need the model ID supplied by that gateway. See the [model reference](https://developers.openai.com/api/docs/models/gpt-5.4-mini) and the [Chat Completions request fields](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create).
- **A model on this Mac (W41.app-local-models, `Models/LocalModelRoute.swift`, Settings › Advanced in `Views/Settings/SettingsAdvancedTab.swift`):** in gateway mode, **A model on this Mac** (`gatewayLocalModel` → `GatewayConfig.localModel`) marks the endpoint as an open-weight model served locally (LM Studio, Ollama, `mlx_vlm.server`). Settings recommends a model by this Mac's memory (from 16 GB: Qwen3.5 9B 4-bit, then Qwen3-VL 8B 4-bit, the rule table's Mac rows; a larger Mac gets the same picks until a 27B-class reader is measured on one, owner call 7.6), fills the gateway fields at $0, and **Check server** lists its models. The route differs from a gateway where W41.mac-local-measure said it must: a 4,096-token cap, a streamed repetition check that closes the request, one re-read with a repetition penalty, a 600 s timeout failing as `length`, temperature 0, one page at a time, and always the stand-in bearer `local` (never a saved key). **Send pages it fails to the escalation model** (`gatewayLocalEscalates`) is off by default, since a local model may have been chosen to keep pages on the Mac. Full behaviour: `KNOWN_ISSUES.md` §W41.app-local-models. Contract: `scripts/test-local-models.sh`.
- **Local Agent CLI backend (shipped, W13.cli-1…4):** uses the installed **Claude Code / Antigravity CLI (`agy`, which replaced the Gemini CLI on 2026-12-16) / OpenAI Codex** and its own sign-in. Pick the CLI in the Settings › Processing **Reader** menu (`@AppStorage` `useLocalAgent`, mutually exclusive with `useGateway`; tool/path/model + **Detect & Verify** + a guided **Set up (guided)…** wizard). OCR/classify/tag/segment then shell out to the locally installed CLI (`OCR/LocalAgentClient.swift`: no shell, prompt on stdin not argv, absolute-path binary, per-call timeout, friendly errors — never raw stderr). Config is carried as `LocalAgentConfig` (`Models/LocalAgentConfig.swift`, `LocalAgentConfig.fromDefaults`) threaded **alongside** `GatewayConfig` through the run snapshot (additive optional — crash-resume of an in-flight run stays byte-compatible) and **preferred at the client-construction sites** (localAgent > gateway > direct). Durable PDF headers and Process-Files history name that actual CLI as `Local CLI Agent (<tool>)`, retain its explicit model override (or `CLI default`), and leave CLI costs out of the direct-provider estimate. It skips batch and uses local rotation (subprocess path, low fixed concurrency 1–2 + usage-window pacing; holds **no key** — auth is the CLI's own login). The cost pane distinguishes a Claude subscription from a stored key and shows reported API usage for the current app session. The guided wizard offers all three CLIs (`LocalAgentSpec.onboardable`). The Batch toggle is not disabled under the Local Agent (`Views/SettingsPanels/SettingsPagesOutputPanel.swift` disables it only for gateway, Vision and pre-OCRed input); the run ignores it. Fake-CLI harness (`scripts/localagent-fake-cli.sh` + the `localagent-*-test.swift` standalone tests + the `[3.5]` section of `scripts/test-smoke.sh`) covers the whole path at $0. `LocalAgentClient.runAsync` stops its child when the calling task is cancelled, and signals exit through `terminationHandler` (W36.seg-opt-subscription: `waitUntilExit()` on a GCD thread missed 12 exits in 300 calls). **Reading by the Claude plan (W41.app-claude-plan-reading):** the route table's Claude Sonnet 5.5 reading row is reached by the plan at no money (or by an Anthropic/OpenRouter key, at its price); the settings sheet's "Read with this" then turns on this backend with `claude` at `claude-sonnet-5-5` (`SettingsSheetModel.Apply.readingByPlan`). `claude -p --output-format stream-json --verbose` reports usage in `rate_limit_event` and returns the answer in its final `result` event. At 90% of the five-hour meter, `PlanRunGate.Reading` lets the current page finish and pauses new reads across page clients. The caption shows the percentage and when reading resumes. A hard limit reported by the CLI still sends the unsuccessful page back through the same plan call after the wait. Both waits use the reset plus a minute (15 minutes when no reset is given), checked every 30 seconds. The page is never sent to a key; Stop ends the wait, and the sequential loops do not record a page that Stop cut short, so Resume reads it. The Process Files status line shows the pause (`PlanPauseCaption`). Live check, 2026-11-19, the three synthetic `scripts/e2e-fixtures` pages (not a benchmark set): 5.7–8.5 s a page one at a time (20.8 s for three, about 520 pages an hour), 11.6 s for the three two at once (about 930 an hour); `scripts/test-localagent.sh --live` repeats it.

### Thinking Mode
For models that support low/high thinking, include a dropdown: Low / High.

### Cost Estimator
- Display estimated cost before processing based on file count and selected model
- Show standard vs. batch pricing side by side — the batch total appears only when batch mode is on, on a direct provider, with no pre-OCRed input (`Views/OCRView.swift` `ap.ocr.batchTotal`); Apple Vision, the Local Agent and an unpriced gateway show a note instead of a dollar figure
- Update dynamically as files are added
- With tagging on, it counts each document's dating calls and, on a remote gateway with fresh OCR, the item-field call
  (W49.proc-fix-s041): the trace call on every backend, the image pass on 32% of documents (all, with the Dates card's
  image switch on), and the item fields by the page, at the bench's measured gateway figures. Neither is batched.
  Process Files' Cost Estimate box shows them as "Dating" and "Item fields", Settings as "· Dating" and "· Item fields";
  the run history also includes these estimates.
- **Names** adds one interactive text call per expected eligible correspondence document when Automatic tagging
  uses fresh OCR and the collection ranks Names. It uses the text route's prices and estimates the
  correspondence share from the mixed item-field bench (157 of 299 documents). Overrides for either type of
  correspondence remove its share. Standard and batch totals and the run history include the estimate
  (W49.proc-fix-s044).
- The monthly ledger follows requests from Process Files and Live Capture (W49.proc-ledger-track-paid).
  It records the estimate at admission and updates the amount from the provider response. A provider's
  dollar figure takes precedence over usage at list rates. A batch uses its provider job and result IDs
  to reconcile partial completion when the user cancels or resumes. Where a timeout or incomplete
  provider reply leaves billing uncertain, the entry retains its estimate or marks the amount unknown.

### Batch Processing
- Toggle button to enable batch mode
- Batch processing: lower cost, significantly longer return time
- Cost estimator must reflect batch discount

### Concurrency
- Process files via multiple workers/threads for speed

---

## File Input
- Drag-and-drop onto the app
- File selection button (standard macOS open panel)
- Accepted formats: JPEG, PNG, TIFF, HEIC (standard image formats for archive photos), plus PDF (`Views/OCRView.swift` `isImageFile`): normal runs take images and PDFs — a multi-page PDF auto-routes to the re-OCR transform, a single-page one is OCR'd like an image — and pre-OCRed input takes PDFs only
- A chosen or dropped folder is read one level deep (`contentsOfDirectory` in `Views/OCRView.swift`), not recursively — open suspect `S-028`

---


### Facing pages in Process Files

Settings › Advanced › Split facing pages opts a standard image run into looking for open bindings.
Binding order sets which side is read first. The whole-photo preview shows the proposed seam and order,
with Split Pages, Keep Whole, and Turn 180°. After a turn Processor checks the seam again before reading
either side. A weak seam, an unsafe cut, or a cropped or curved binding that cannot be verified continues
as one image. Both sides of an accepted spread enter the ordinary OCR and deskew stages as reading
pages and are filed together. Their original can be viewed as a whole. Improve OCR rereads the chosen
side from that same verified original.

In Segment & Tag, choosing the first side as a document's last page includes both sides in the
highlighted segment and tag card. The filed catalogue uses that same document grouping.

PDF routes, capture handoffs, Migration Kit, paid batches, Copy Source Tags, and runs exporting
separate originals keep the photograph whole. The setting can add one OCR read per accepted spread.
If a split is included in a document merge, the preservation record covers every page of that PDF.

## OCR Output Format

### Per-file output
Each input image → one PDF with the same base filename.

**Page 1:** The original image (full page)

**Page 2:** OCR text
- Header: `Extracted text.`
- Subheader: `[Provider] · [Model] · [Day Month Year]` (e.g., `Anthropic · claude-sonnet-4-6 · 9 March 2026`)
- Body: Full OCR text, well-formatted and laid out
- **Critical:** All text must fit on a single page. Page 2 must be arbitrarily tall — no text overflow to a third page.
- If no text returned: `No text returned by model.` followed by the error code/reason if provided.
- Gemini-specific: Gemini may refuse copyrighted text with error `"Recitation"` — handle and display this error clearly.

### Processing and Live Capture logs

In Settings, **Write a processing log file** enables `ArchiveProcessor_Log_<timestamp>.txt` in the output folder.
The log lists files that failed to produce OCR text and gives their reasons. It also describes searchable-layer
and compression outcomes. Rebuilt multi-page PDFs have one row per source file, with notes numbered by source page.

Live Capture adds the same notes to the session's collection record under `.archivesuite/runs/`.
The optional `pdfLayerLogNotes` field names the original captured photos that were filed into that collection.
If the notes exceed the record's size limit, the record keeps the settings and counts omitted page notes when space permits.

---

## Primary Function 2: Tagging

### Document Segmentation
Archive photos do not mark document boundaries. The app must infer them using heuristics.

**Certain break points:**
- Photographs of boxes → new box
- Photographs of folders → new folder

**Heuristic break points (documents):**
- Newspaper/magazine article: headline
- Letter: To/From lines, signature
- Memo: title line
- Report/Draft: title
- Text ending mid-page (document ends)
- Text continuing to fill the page (document continues)

Common document types: newspaper articles, magazine articles, letters, memos, reports, drafts.

### Tags Applied to Each File

> **Single source of truth:** the exact tag vocabulary + 2-page PDF format Archive Processor *writes*
> (and Archive Reader *reads*) is authoritatively specified in [`../SPEC/tag-format.md`](../SPEC/tag-format.md)
> (Suite root). Any change to what's written here must update that SPEC and the Reader together.

Applied using macOS filesystem tags (via `xattr` / NSFileManager / `tag` CLI or similar).

**Date tags (most important)**
1. Year tag: e.g., `1968` — or a whole **decade** `1970s` (typed by hand into a manual card's Date field;
   the LLM tagger never emits it; written unchanged by `GeneratedTags.allTags`/`MacOSTagger`).
2. Month tag: e.g., `03 March` (format: `MM Month`)
- If date cannot be determined: estimate year from surrounding documents; never estimate month; always add tag `Date Uncertain`

**Subject tags**
- 2–6 tags per document
- General but not too general
- Examples: `Democratic Party`, `taxes`, `elections`, `education`, `transportation`, `business`, `literature`, `economics`

**Special tags**
- Box and folder photos retain their type tags. Processor leaves Finder colours unchanged.
- Every output (PDF **and** any exported original image) → a trailing **`Unread`** tag, applied **last**, for triage. Only in real-tagging modes (`.automatic`/`.autoDate`/`.human`) — never for "No tagging" or "Copy source tags". Implemented via the **required** `stampUnread:` argument on `MacOSTagger.applyTags`, passed as `TaggingMode.stampsUnread` from the run's mode/config. There is no ambient flag — W16.cfg4 made the choice per-call and W16.cfg6-fu deleted the `MacOSTagger.stampUnread` global it replaced.

### API Efficiency for Tagging
- Minimize API calls — batch OCR results where possible before making tagging calls
- Reuse OCR output; do not re-query the image for tagging if text is already extracted

---

---

## Primary Function 3: Live Capture (phone companion + streaming)

Photograph documents with a phone companion — **Android** (`ArchiveCapture/`, Kotlin + Compose + CameraX) or **iPhone** (`ArchiveCaptureiOS/`, SwiftUI + AVFoundation, XcodeGen, Swift 5 language mode) — and stream them to the Mac's Live Capture tab. Both companions speak the same protocol + relay contract and share the streaming UX; the phone holds **no API keys** (the Mac does OCR + tagging).

- **Streaming + never-lose-a-photo (the core invariant).** Each photo's bytes upload **as it is shot** (Workstream S) via a durable on-phone disk queue + auto-retry; a page is marked sent only after the Mac's durable ack. On the Mac every page funnels through `CaptureSession.ingest(...)`, which writes the manifest **before** acking and replaces idempotently on `(group, seq)` — so the phone deletes its sole copy of an un-retakeable photo only once the Mac is durable. **"End segment" is the only "done" action** on the phone: the pages have already streamed, so it is purely the logical grouping — it confirms the document boundary and sends the segment's tags; it does **not** gate byte transfer.
- **Two transports we maintain, behind one seam.** The phone transport is abstracted as `SegmentTransport`, the Mac receiver as `CaptureReceiver`; every receiver calls `ingest` and acks only on a durable return, so the invariant is transport-agnostic.
  - **LAN (default)** — direct phone→Mac HTTP to `CaptureServer` (`NWListener`, fixed port 48627). Zero-config whenever the venue network permits device-to-device.
  - **USB local relay, both phones** — the Mac stays on venue Wi-Fi and the phone needs no shared network.
    - **Android (Wired):** `Net/AOABridge.swift` negotiates Android Open Accessory mode and carries QR-authenticated, encrypted HTTP into the same dedicated cable listener as the iPhone. The phone's saved `aoa` mode reconnects without dialing the QR's host or port. Choose **Wired with USB debugging** to use the previous `adb reverse` route, which keeps the QR's port and bearer and dials `127.0.0.1`. Saved ADB pairings still use `lan` with the loopback host. [Frame and recovery contract](../SPEC/live-capture-android-usb.md)
    - **iPhone (Cable, W40.i-usb-*):** an iPhone cannot open a connection to the Mac over the cable, so the Mac opens them into the phone through macOS's private `usbmuxd` (`/var/run/usbmuxd`, the service Xcode and Finder use) and the app relays its own requests into them. `Net/USBMuxBridge.swift` holds a `Listen` socket, and for each attached device whose `ConnectionType` is `USB` keeps **four** idle tunnels open into the app's **127.0.0.1:48628**: each a fresh usbmuxd socket sending one `Connect` (`PortNumber` in **network byte order**, 48628 → `0xF4BD`), topped up every 2 s whatever the last `Connect` returned, an idle one closed after 20 s (a suspended phone's sockets never report EOF), all closed on `Detached`. On a tunnel's first request byte the bridge splices it into a loopback-only `CaptureServer` cable listener whose failed-auth throttle is keyed `cable:<device>`, apart from `127.0.0.1` (adb reverse, local processes). The app (`ArchiveCaptureiOS/.../Net/USBRelay.swift`) binds both its listeners to 127.0.0.1 (never all interfaces): **48628** for tunnels, **48629** (or a system port if busy) as the local relay its Cable `URLSession` (4 connections per host) dials; each local connection waits first-in first-out up to 10 s for a verified tunnel, then is spliced to it. Splices on both ends forward each side's end of stream as a half-close and cancel only after both directions finish, because `CaptureServer` writes its reply and closes at once. The Cable `MacEndpoint` stores the mode, not a port, and asks the relay for its port per request. On return from the background the app tears down and re-creates both listeners. No `UIBackgroundModes`: uploads pause while the app is suspended, as on Wi-Fi (S-023), and the outbox loses nothing.
    - **The tunnel handshake (the one new wire contract).** On each new tunnel the **phone** speaks first: `AC1` (3 ASCII bytes) and a 16-byte random nonce. The Mac answers with HMAC-SHA256(key = `lanToken` as UTF-8, message = the nonce), 32 bytes, and the phone compares it in constant time. Only a verified tunnel carries a request; one that answers wrongly or says nothing within 5 s is closed. Without it any app on the phone could listen on 48628 posing as the Mac and receive a photo and the bearer token, and a `200` from it would delete the phone's only copy. An unpaired phone holds its tunnels unverified and challenges them once it has the token. After the answer the tunnel carries plain HTTP/1.1 to the same Bearer-authed routes below.
    - **Ports:** 48627 Mac `CaptureServer` (unchanged); 48628 phone loopback tunnel port (busy → Cable unavailable, said on the Connect screen); 48629 phone loopback relay (busy → a system port, which the endpoint follows).
    - **Risk, bounded:** usbmuxd's socket protocol is private but stable for over ten years (libimobiledevice, Peertalk). Only the Mac uses it; a protocol change breaks only the cable route, and `scripts/usbmux-probe.sh` (read-only, about 50 ms, in the health gate) catches one without a phone. The Processor is not sandboxed; sandboxed, it would need a temporary exception for `/private/var/run/usbmuxd`. Tests without a phone: `scripts/test-usbmux-bridge.sh` (Mac end, `scripts/fake-usbmuxd.py`), `scripts/test-ios-usb-relay.sh` (phone end, host tests), and `scripts/e2e-phone-mac.sh --ios --cable` (the real app in the simulator, which shares the Mac's loopback, through the fake usbmuxd into the real bridge and server with OCR). Only a real phone shows the real `Connect`, the trust prompt, recovery after a lock and ATS on a device (the iPhone pack). Personal Hotspot over the cable works with no code but stays a workaround (carrier, managed phones, the Mac's traffic routed over cellular).
  - **Google Drive cloud relay** — the wireless fallback for client-isolated networks (and off-site capture): the phone uploads each object to the user's Drive, the Mac pulls and feeds the same `ingest`. Built behind the `RelayObjectStore`/`FileRelayReceiver` seam — the offline `FileRelay` shared-directory stand-in proves the whole contract with no auth; `DriveObjectStore` is the production backend (`drive.file` scope, per-file; the Mac deletes each object after durable receipt). Mac side is built + live-validated (with the Android phone on 2026-07-07, below; no record of it is in `verification/evidence/`); the **Android** phone `DriveRelayTransport` is **shipped + verified end-to-end** (2026-07-07 — phone→Drive→Mac over a real Drive account: sign-in, single photo, multi-page segment + tag card, Box/Folder markers, Finish), via on-device AppAuth Google sign-in (`net/DriveAuth.kt`); the iOS transport is built + mock-tested (`scripts/test-drive-transport.sh`), and iOS Drive sign-in needs the builder's own iOS OAuth client in the gitignored `ArchiveCaptureiOS/Config/DriveLocal.xcconfig` — without it sign-in is hidden with a "not configured" note (`Net/DriveOAuthConfig.swift`, `W40.i-fix-ios-drive-oauth-client`); the on-device flow is unverified; its tokens are kept in the Keychain, this device only (`Net/DriveTokenStore.swift`, `W40.i-fix-ios-drive-token-keychain`); the iPhone reaches the relay only through an explicit Cloud choice on its pairing screen (combined QR's `relay`, a cloud QR, or a typed relay token; the QR's `account` is the sign-in hint), and Wi-Fi never switches to Drive by itself (`W40.i-fix-ios-cloud-pairing`). Canonical object format (names, JSON, fingerprint) → [`../SPEC/relay-object-format.md`](../SPEC/relay-object-format.md); change all sides together.
  - **Cloud-relay OAuth setup (one-time, per Google account, in the builder's own GCP project):** full steps in **[`ArchiveCapture/README-oauth.md`](ArchiveCapture/README-oauth.md)**. In short — the Mac uses a **Desktop** OAuth client (loopback PKCE + client secret; entered in Settings → Live Capture, secret in Keychain `DriveClientSecret`); the Android phone uses an **Android** OAuth client (package `com.archiveprocessor.capture` + signing SHA-1, **"Custom URI scheme" enabled** in the client's *Advanced Settings* — off by default, else Google blocks the request; reversed-client-ID redirect, no secret). ⚠️ **The Android client ID is NOT in git** — it is bound to the package name + signing SHA-1, so it cannot be shared between installations; it is read at build time from the gitignored `ArchiveCapture/local.properties` (`driveOAuthClientId=…`) and reaches `DriveAuth.kt` through `BuildConfig`. An unconfigured build still compiles and LAN/USB capture is unaffected — only Drive sign-in is disabled. `drive.file` is **per-project**, so both clients see the same folder — **Mac and phone must sign in to the same Google account.** Client id/secret are trimmed on use (`DriveAuth.init`) — a pasted trailing space reads as `invalid_client`.
- **Rejected transports (don't re-open):** Mac/phone personal hotspot (forces the Mac off venue Wi-Fi + internet → no live OCR), iOS MultipeerConnectivity/AWDL P2P (iOS-only, a specialized stack to maintain), Bluetooth (far too slow for multi-MB photos), and **AirDrop / Quick Share** (no programmatic API, a manual per-file Accept, and files land in Downloads — bypassing `ingest`, the `(group,seq)` dedup, and the ack contract).
- **Pairing + connect flow (ground truth).** The Mac shows ONE combined QR encoding `{host, port, token, name}` PLUS an **optional** `relay` key (`LiveCaptureView.pairingPayload`; `host` = the primary `en0`/`en1` IPv4, else any other pairable non-loopback IPv4, else empty so a Cable, Wired or Cloud pairing still has a QR (S-037; an empty host is refused for Wi-Fi on both phones), `token` = the persisted 32-char high-entropy `session.lanToken`; pinned port survives Mac restarts, QR hides once paired). There is **no Mac-side transport picker** (A5, removed as a footgun): the Mac ALWAYS runs the LAN `CaptureServer` and ADDITIONALLY runs the Drive relay watcher whenever it's signed into Google Drive AND a session is active (sign-in = enablement; the Drive poll is gated to active sessions to save quota). The six-character `relay` value (`session.token`) is emitted only while signed in and is **additive** — an older companion ignores it and still pairs over LAN byte-for-byte; a current companion reads it so any phone-side choice (Android Wired/Wi-Fi/Cloud, iPhone Cable/Wi-Fi/Cloud) works from the single scan. Companion QR parsers (`MacEndpoint`) read `relay` optionally (`relayToken`), tolerating its absence. LAN/USB HTTP routes use `Authorization: Bearer <token>` (bad token → 401, unknown route → 404); Drive objects use the separate relay code. Both companions gate on a saved endpoint (`endpoint != nil` → capture screen), so a **Re-pair** control (`disconnect()` → `POST /session/disconnect` → the Mac re-shows the QR) is the only way back to the scanner — needed to move a USB-paired phone (saved host `127.0.0.1`) to Wi-Fi or to a different Mac. Captured items are retained across a disconnect and re-upload to the new endpoint. P0/P1 shipped honest connect diagnostics (short reachability preflight → unreachable / refused / unauthorized) so pairing never fails silently. When the Mac is already signed into Google Drive, the watcher starts with Live Capture. Signing in through Settings during a running session also starts the watcher and updates the pairing QR in place (W50.rc-drive-signin-live-refresh).
- **LAN transport security — accepted risk (do not re-promote the crypto redesign).** The LAN transport is **plaintext HTTP with a persistent bearer token**, so a device that can observe local Wi-Fi traffic can recover the token and replay photo/control requests. **Owner decision 2026-07-18 — accepted, not fixed:** no TLS/AEAD, no companion changes, no packet-capture harness (do **not** re-promote LANSEC-5/6/7). Rationale — the payload is photographs of **public archival records the owner intends to publish** (confidentiality ≈ worthless); integrity loss is bounded by the **Recovery Core Directive** (idempotent `(group, seq)`, originals retained in the visible backup folder, deletions via Trash) so a forged overwrite is caught at tag-card review and is recoverable; and the attack needs an adversary **physically co-located** in the reading room. **The residual risk is real (not hypothetical) via a correlation:** venues that enforce client isolation block the LAN transport *entirely* (which is why the USB bridge and Drive relay exist), so LAN capture succeeds precisely on the open/shared-PSK guest networks that ARE sniffable — it is simply low enough to accept. **Operator guidance: on untrusted venue Wi-Fi, use the USB cable (either phone) or the Drive relay (either phone); reserve LAN for a trusted network.** The reachability-only credential weakness is **fixed by W16.lan2**: LAN/USB now uses a persisted ~158-bit `lanToken` plus per-source failed-auth backoff, while the SPEC-pinned six-character Drive-relay code stays separate and never authenticates the LAN server. **Pairing is QR-only, no discovery:** the Mac advertises `_archivecap._tcp` (`CaptureServer.swift:68`) and the iOS companion *declares* the type in its `Info.plist` (`NSBonjourServices`), but **neither companion browses for it** (no `NWBrowser`/`NetServiceBrowser`), so the advertised service is inert and any "Bonjour discovery" verification step is moot. Full accepted-risk record + the already-shipped mitigations (header-first admission, connection/memory caps, `constantTimeEquals`, `isSafeGroupId`): [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) §"Live Capture LAN channel".
- **On the phone:** full-res shutter; **Box** (red) / **Folder** (purple) markers; minimal on-phone tagging (Quality: Unrated or `Q1`–`Q3`, with a per-page `Q3` override; year/month). The Q-only protocol is a clean cutover: companions and Mac exchange `Q1`–`Q3` or omit the field for Unrated, and the Mac writes the same canonical token to Finder in enabled tagging modes. **No tagging** leaves it and all metadata untouched, while Copy source otherwise preserves an existing source tag spelling verbatim. A **queue-depth heartbeat** (`POST /phone/status`, `X-Pending`) tells the Mac how many photos are still un-sent.
- **On the Mac:** an auto-advancing, keyboard-driven **tag card** per document segment (subjects via `SystemTagsProvider` autocomplete; editable date/Quality), gated on the segment-complete signal so it appears only for a *completed* segment. **Finish is drain-gated** — the Mac surfaces "phone still has N to send" and holds finalize until the heartbeat reports the phone has drained, so no segment finalizes partial.
- **Backup folder (data safety) — the recovery point.** Every photo lands in a durable, **user-visible** folder — `~/Pictures/Archive Processor Live Capture/<session>/` (`CaptureSession.backupRoot`) — kept until the run's output is fully finalized. As of the **Recovery Core Directive** (below) that folder holds **both** the raw source JPEGs **and**, in a `_processed/` subfolder, the streamed **PDFs/JPGs/JSON with their tags** (`LiveCaptureProcessor.stagingDir(for:)` — staging now lives inside the backup folder, not hidden Application Support). So if the app fails any time before finalize, the operator can recover *both* originals *and* processed output from one Finder folder. A **Backup Folder** button in `LiveCaptureView` reveals it. Finalize deletes a source **only** after its processed output is *confirmed on disk at the destination* (`finalize` keys deletion off `executePlans`'s `filedGroupIds`, never off "was staged"), and all such deletions go to the **Trash** via `CaptureSession.trashOrRemove` — never a hard delete. Legacy Application-Support staging folders are not migrated: they are read in place (`LiveCaptureProcessor.legacyStagingRoot`) and pruned on launch once orphaned; empty finalized folders are pruned on launch (never one that still holds a photo *or* a `_processed` output).
- **Two processing modes (Settings, `liveProcessingMode`):**
  - **Stage for later** — captures collect, then hand off to Process Files for a batch run.
  - **Process live** — each segment is OCR'd **on arrival**, tagged, turned into a **PDF + renamed original image** (dual output), merged if multi-page, and staged as you shoot. At **Finish session**, confirm each collection's name (auto-suggested from the box-label OCR, **fuzzy-matched against existing folders** to append; new files continue that folder's `NNNNN` numbering). Durable + resumable (staging manifest; failed-OCR retry).
- **Shared per-item Processing pane (A1).** The Live Capture Processing list and the Process Files "Files" list render from **one** shared component — `Views/Shared/{ProcessableItem, ProcessableItemRow, ProcessableItemListView, ModelChoiceView}.swift` — via thin adapters (`FileItem`, `SegmentItem`) mapping `OCRJob` / `SegmentStatus` into a normalized `ItemState` + `ItemAction` vocabulary: failure reason + provider·model, per-item retry / retry-with-model / rotate-&-re-run / view-text / reveal. Live's bulk **"Retry N failed"** is the all-failed case of the same `LiveCaptureProcessor.retryFailed(groupIds:override:)` path; Files-side `OCRProcessor.retryOne(...)` is the shared single-file retry seam. The finish-window rules, each load-bearing — full reasoning, the three-way sheet analysis and the adversarial catches are in [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) §"REFERENCE: the shared Processing pane during a finish":
  - **Every Live retry is refused while `isFinalizing`, in `retryFailed` itself** (`W3.cap-r3-fu7`) — not only in the view, because the "Retry with model" sheet's Apply is deferred. The view's `.disabled` / withheld actions only avoid offering what would be refused.
  - **`proceedToFinishIfReady` refuses to START a finish while a per-item sheet is up** (`W3.cap-r3-fu9`) — a HOLD, not a refusal; placing it in `finishSession` instead would DISCARD the finish. The per-item sheet targets therefore live on `LiveCaptureProcessor`, not in the view's `@State`. ⚠️ Re-adding a view `@State` target compiles cleanly and silently disables the guard; that leg is uncovered.
  - **The finishing scrim is meant to freeze the panel** (`W3.cap-r3-fu10`, `isFinishingScrimUp`) — for the pointer only; keyboard/VoiceOver rely on `.disabled` alone (making it modal to focus + AX is `W3.cap-r3-fu10-fu1`).
  - **An emptied Captured pane still offers Finish and Clear while `hasUnfiledWork`** (`W3.cap-r3-fu12`); Finish is additionally `.disabled` on the narrower `canFinish`, and the two gates must stay separate (v1 shipped an enabled-but-inert Finish). Open: `W3.cap-r3-fu12-fu1`, `-fu2`.
  - **Failure taxonomy is label-only (Tier-2):** `LiveCaptureProcessor.labelStagedRecord(_:type:outcome:results:)` is the ONE labeller (`.failed(.noOutput/.incompleteOutput)`, `succeededNoText`) for first write, rotation-review regeneration and manifest resume. It never changes a finalize/deletion decision — deletion still keys off `executePlans`' `filedGroupIds` + `pagesComplete`.
- **Per-file locations:** see the **Implementation map** (`Capture/`, `Net/`, `Views/`) + its companion note below.

---

## Primary Function 4: Scanned PDFs Mode (`W52.proc-pdf-*`)

Dedicated whole-PDF workspace for books, articles, and pre-compressed PDFs (such as Internet Archive scans) headed for Zotero or a general PDF reader, rather than Archive Reader.

- **Top-level mode switch (`ContentView.swift`):** `Archival Photos | Scanned PDFs` (`ap.workspace.picker`). Inside `Archival Photos`, the existing `Process Files | Live Capture` picker (`ap.mode.picker`) is unchanged; both modes keep their file lists and in-flight state alive when switching. `ScannedPDFView` shows zero archival-photo chrome (no tagging, segmentation, box/folder labels, preservation copy, or Archive Reader headers).
- **Independent settings + compact setup wizard (`Settings/ScannedPDFSettings.swift`, `Views/ScannedPDF/ScannedPDFSetupWizard.swift`):** persisted under `DefaultsKeys.scannedPDFSettings` (JSON `Codable`), completely isolated from Archival Photos `DefaultsKeys` / `SettingsLayers`, while sharing Keychain API keys, subscription CLIs, gateways, and managed local models. A 3-step setup wizard runs on first switch to Scanned PDFs (and on demand via `Setup…`), with material presets (`Book scan`, `Newspaper`, `Typescript`, `Photos`).
- **Whole-PDF engine (`packages/VisionOCRKit/Sources/VisionOCRKit/CompressedDocument.swift`, `OCR/ScannedPDF/ScannedPDFEngine.swift`, `ScannedPDFProcessor.swift`, `ScannedPDFReaderRoute.swift`):**
  - **Unified Option A readers:** non-Vision readers (and single-file built-in Vision runs with checkpointing) flow through `PageReaders.reader` and `LocalModelSupervisor.serving.withInstalledStage` (one managed model resident at a time), streaming one page at a time inside `autoreleasepool` at the flattener's target DPI. Optional per-page-kind reader overrides (`pageKindReaderTags`) consult `PageKindClassifier.classify`.
  - **Bundled `visionocr-recognise` helper (`ArchiveProcessor/scripts/bundle-recognise-helper.py`):** built and signed into `ArchiveProcessor.app/Contents/Resources/visionocr-recognise` in Debug and Release (verified by `release/audit-macos-app.py`). Multi-file built-in Vision batches (`concurrency > 1`, >1 file) invoke it via `CompressedDocument.write(..., useHelper: true)`.
  - **Whole-PDF preservation & standard output:** reuses pre-compressed JBIG2 streams (C37) and textless source drawings (C47), passes born-digital pages through unchanged (C29) before OCR, preserves crop boxes (C23), outlines/bookmarks (C35), and printed page labels (`/PageLabels`), and writes **standard searchable PDFs with no PDF/A-2b (`pdfaid`) XMP** and **zero Archive Reader coupling** (no Finder tags, no `Unread`, no `PDFHeaderCarrier` XMP, no `.archivesuite.json` companion).
  - **Extract text:** supports `.txt`, `.json`, and `.jsonl` alongside Searchable PDF.
  - **Extras (all off by default behind `Options`):**
    - *Keep highlights and notes* (`Annotations.transplant`, verified count and bounds; refuses rotated annotated pages safely).
    - *Link printed footnotes/endnotes* and *Link printed contents and indexes* (`PDFNoteLinkWriter.linkedCandidate`).
    - *Split facing-page spreads* (`OCR/ScannedPDF/ScannedPDFSpreads.swift`, `FacingSpreadReviewView`): re-renders and splits only approved 2-up spread pages in LTR/RTL order and splices unsplit pages via `qpdf`; refuses annotated split pages when *Keep highlights and notes* is on.
    - *Mid-book crash-resume* (`OCR/ScannedPDF/ScannedPDFCheckpoint.swift`): durable per-page journal under `~/Library/Application Support/ArchiveProcessor/ScannedPDFCheckpoints_NoBackup/` keyed by source SHA-256 + byte size + settings/model fingerprint, covering both Option A readers and non-helper built-in Vision runs; deleted only after verified atomic publish.
- **Verification:** `ArchiveProcessorTests` (`ScannedPDFSettingsTests`, `ScannedPDFEngineTests`, `ScannedPDFSpreadsResumeTests`, `ScannedPDFCloseoutE2ETests`), `VisionOCRKitTests` (`CompressedDocumentTests`), and Tart VM `ArchiveProcessorUITests` (`ScannedPDFSetupWizardUITests`, `ScannedPDFViewUITests`).

---

## Settings & Tools

- **Settings window (⌘,)** uses the native toolbar at one window size (`Views/SettingsView.swift`) and grouped forms in `Views/Settings/`. Search opens the matching control or group across tabs. Light Settings uses a tinted background behind the grouped controls.
  - **General** holds Scope, Open Setup Wizard, Keep pages on this Mac, workflow presets, and Appearance. `SettingsScopeModel` applies app defaults or the output folder’s collection and project to layered rows in every tab. A saved choice shows where it came from and can be removed to inherit its value again. `WorkflowPreset.localHDPlan` uses a downloaded reader or a configured local server, or offers a download.
  - **Processing** holds the Reader, handwriting routing, documents and tagging, Dating and numeric date order. `ReaderChoice` resolves the backend flags and per-provider model. `SettingsEstimateFooter` shows an estimate for 1,000 pages and opens the Accuracy & Cost Advisor. `AdvancedInUseBanner` shows which Advanced tuning groups are in use.
  - **Output**, **Capture**, and **Models** hold PDF and filing choices, phone intake and relay choices, and local model downloads, respectively.
  - **Subscriptions** holds command-line agent setup and the weekly budget used for Setup Wizard recommendations. **APIs** holds provider keys, training rules, spending limits and overnight pricing. The APIs pane checks Keychain item presence when opened and loads a key when its editor opens.
  - **Advanced** holds historical year ranges, Old Style dual years, and stamp and image dating. It also holds experimental routes and downloads, custom endpoints, CLI and document-break overrides, JPEG export, pipeline tuning and diagnostics. `SettingsAdvanced` describes each tuning group and its defaults. `RouteTier` controls the availability of experimental reader options.
  - `SettingsTabOwnership` records the home of each setting. `SettingsTabsTestDriver` and `scripts/test-settings-tabs.sh` check ownership, Advanced defaults, reader flags and presets. `SettingsTabsUITests` covers the window, search, collection scope, and the look of the tabs in light and dark.
- **Tools tab** — `Views/ToolsView.swift`: **Compare Models** + **Test Resolution** (one-off diagnostics via `OCRProcessor.performResolutionTestCall`; Test Resolution reads at six fixed points, 10/20/40/60/80/100%, and shows text, a similarity badge and a word diff, no cost; disabled with no API key) + **Processing History** (past Process Files runs and their estimated cost).

---

## Settings Handbook

Open **Settings** (⌘,) to change how Processor reads and files your pages. **Search Settings**
finds controls across all tabs. Choose **Open Setup Wizard…** in **General** for estimates
on your material. The `?` popovers
link to the measurements below. [Full benchmark and limits](../ArchiveOCRBench/README.md)

Processor files each PDF with a separate `.archivesuite.json` catalogue record for Reader.
Keep the pair together when copying your archive. [Try the Quick Start](../docs/QUICK_START.md)

### Reading figures

Each reading program's text match is measured on a 96-page panel whose text was checked by hand (typewritten,
printed and handwritten) and, where it was run, on published test pages of the same kind. Figures closer than the
measurements can tell apart count as ties. The checked text was first drafted with Claude and Gemini, so every
handwriting figure is conditional on that truth: it may read a little high, and Claude's and Gemini's own figures most
of all. "Escalate failed pages" (a page the reader fails on is read again by a stronger model) beat one model alone at
every budget up to $5 per 1,000 pages on those 96 pages.

The tested OpenRouter routes, prices and reading scores are in the [reading benchmark](../ArchiveOCRBench/README.md).
Their figures follow the measured provider and model build. The listed Sonnet 5.5 figure comes from the Claude
subscription run. Models outside the measured list can use different providers and builds. The picker shows listed
per-token prices and tells you when the app cannot estimate a price. Reasoning tokens are billed as output.

An experimental fallback also retries pages whose word count differs from a local Apple Vision reading by more than
half again. In the tests it retried about one page in ten, with inconsistent gains over retrying failures alone.

### Using the Advisor

Use the [four-step Setup Wizard](README.md#first-launch) to describe your materials, set a budget
and time, compare readers and choose features. Grouping follows the selected connection. An explicit
override for ChatGPT document breaks is available in Advanced settings. A separate JPEG export
is optional and starts off.

**Advanced** opens the detailed limits, percentages, priorities and individual choices. **Back to wizard**
returns to the same question with your edits. Neither action saves anything.

The quality score combines reading, document breaks, dates and names using the priorities you enter. Unread pages
score zero. Manual grouping scores zero before checking. The after-checking estimate assumes every flagged
break you review is corrected. The time limit applies to machine time, with your checking time shown separately.
On-device steps run in sequence. Online steps can overlap them. Subscription routes use the plan's usage allowance.

Measure checks a sample on this Mac and requires macOS 26 or later. On a 141-page test set the
document type check got 137 pages right.
You can edit the mix, including types it cannot detect. Registers use the figures for forms and tables.
Document mix, period, languages and scripts determine which internal or public test material the Advisor uses.
The usual comparison uses an English-language, 20th-century, Latin-alphabet panel.
For documents, the batch estimate assumes about three pages per document.

**Advanced ▸ Range** plots quality vertically and price per 1,000 horizontally. The price scale multiplies between equal distances.
Routes with no additional cost share the green band. Empty marks show unavailable routes and faded marks show routes
that exceed spending or time limits. The dashed line joins choices within the limits that offer the best trade-offs
between price and quality. The red line shows what's left for this step after paying for the other steps.
A star marks an after-training result where it
can be compared on the same chart. Hover over a mark for that route's conditions and select a mark or row to choose it.

### Local model benchmarks

The [local model integration proposal](LOCAL_MODEL_INTEGRATION.md) maps future offline OCR,
script specialists, layout, tables and review routes to the existing pipeline.

**Local AI on this Mac** lives in **Settings › Models**. Set the space for model weights, then
check the tasks you want to cover. On a supported Mac with an empty model folder, 10 GB covers
page reading, newspaper layout, document breaks and item details from images. Allow 12 GB to add
publication dates from text, or clear **Document breaks** to fit that pass at 10 GB.
Clear **Dates & item details** to favor the best measured general reader. Click **Download…** to review the selection. Changing a checkbox or reducing the limit
never starts a download, removes a file or changes how your pages are processed. Choose the Reader
and enable the tasks you want separately. The **Advanced** subtab has the individual downloads,
progress, cancellation and reader choices.

In **Setup Wizard**, choose **Local AI on this Mac** and review the models, folder and space
on the last step. **Finish & download** starts the listed downloads after setup saves.
**Download & skip features** keeps your existing feature choices. Select **Download later in
Settings › Models** to save without starting new transfers. A download you already started
continues when you close the wizard. Process Files and Settings › Models show the current
model, progress and estimated amount left for that transfer.

The estimate counts completed models in the plan's catalog in the current folder, including ones you
no longer want to download. Sizes are rounded decimal GB. Allow space for incomplete files and setup.
The shared MLX software takes about 1.3 GB once, and the newspaper helper has a separate shared runtime
(about 433 MB installed). Neither counts against the weights slider. The optional scanned-newspaper
detector remains a separate licensed download under **Settings › Advanced**. The handwriting placer
there is a separate software bundle with its own interpreter.

**Choose Folder…** can put the seven managed models and both newspaper detectors on an external drive.
The app creates an **Archive Processor Models** subfolder and remembers access with a security-scoped
bookmark. Existing downloads stay where they are. Choose their folder again or click **Use This Mac**
to see them. Python, uv and support software stay on the startup disk. When the drive is unavailable,
reconnect it and click **Check Again**. The app will neither look for replacement weights on the startup
disk nor silently ask a local server to fetch missing item models. A server you configure yourself manages
its own files. Workloads and personal training folders are independent of this setting.

#### How the storage plan chooses models

1. Give newspaper layout its own small allocation when requested. [PP-DocLayoutV3](segbench-results/layout-photo-newspapers.md)
   takes 134 MB of weights, loads in 1.69 seconds and detects regions in 0.19 seconds per page.
   On 19 photographed clippings the region plan scored 76.0 against 57.3 for whole pages with the
   tested reader. Automatic routing used it on only two of those clippings.
2. Reuse Qwen3-VL 8B for page reading and images for item type and byline, including optional
   [date search](segbench-results/date-8b-local.md) with no demonstrated overall gain in that search.
   For reading alone, keep any installed batch reader, then prefer Qwen3.5 9B, Qwen3-VL 8B or
   LightOnOCR-3 in that order as space permits. For a smaller budget, OvisOCR3 supports individual photos.
3. **Document breaks** adds [Qwen3.5 2B](https://huggingface.co/charlesapetersen/archive-suite-seg-qwen3.5-2b-8bit)
   before the remaining specialists. The plan allows 2.7 GB for its 8-bit MLX files.
   Select local grouping separately to use the download.
   Leave **Settings › Advanced › Local segmenter server** blank for the managed model. Enter a server
   address to use your own server, or a training-kit folder with its manifest to use your model through
   mlx-vlm. Server downloads are outside the storage plan.
   The [held-out comparison](segbench-results/seg-general-eval-ship.md) found 92.53% exact grouping
   before review against a two-model reference, a 1.4-second load and 5.9 seconds per page warm.
   Both tested prompts used the same weights and tied on this measure. Processor keeps the article
   grouping rule for magazines.
4. Qwen3.5 4B adds publication dates from text for 3.1 GB, including when only that pass fits.
   The [item-field comparison](segbench-results/item-fields-score.md) measured 5.03 seconds per document
   for text and 15.52 for 8B images. Of the filled dates the owner checked, 27/31 from 4B text and
   9/17 from 8B images were correct. Both samples are small. There is no comparable 9B evidence for
   either field route. The two validated routes share 8.9 GB with page reading. A separate 9B would
   bring that to 14.9 GB. [Gemma 3 12B](segbench-results/ct-read.md) adds box and folder label
   suggestions for 8 GB, including repository names and collection titles.
5. Only when **Additional readers** is checked, spend remaining space on individual photo reading,
   handwriting and alternative batch readers, skipping anything already covered by the same download.

The supervisor waits for one model to exit before starting another. Four [round trips between
Gemma and Qwen3.5 4B](segbench-results/ct-gemma-swap.md) cost about 9.5 seconds each before the reads.
Stops took 0.22–0.37 seconds and median starts took 5.56 and 3.37 seconds respectively. Gemma read a
label in about 12–14 seconds. Keeping labels together avoids repeated switches. Item extraction still
alternates the image and text readers per document. The test used a separate mlx-vlm server on an
18 GB M3 Pro with files cached in memory. The managed 8B/4B round trip, cold disk and external drive
times remain unmeasured.

Text similarity scores are out of 100, counting failed pages as zero. The [current rule table](segbench-results/settings-routes-app.json)
scores 95 photographs, including 16 handwritten pages. Ovis has a separate 96-photo test.
The [timing comparison](segbench-results/ocr-time-like-for-like.md) separates load from median page
time on 16 pages, using an earlier reading of the same pages for 9B. Ovis timings below use the full photo test.

| Reader | Weights | Peak memory | Load | Page | Overall | Handwriting |
|---|---:|---:|---:|---:|---:|---:|
| Qwen3.5 9B, 4-bit | 6.0 GB | 9.1 GB | 2.4 s | 33.73 s | 92.51 | 88.22 |
| Qwen3-VL 8B, 4-bit | 5.8 GB | 8.4 GB | 3.0 s | 35.09 s | 89.19 | 89.40 |
| LightOnOCR-3 4B, 8-bit | 5.2 GB | 7.9 GB | 3.5 s | 23.5 s | 89.78 | 90.10 |
| OvisOCR3, BF16 | 1.7 GB | 4.6 GB | 1.3 s | 10.98 s | 92.07 | 84.65 |

A 16 GB Mac may need other apps closed during a run.
The separate macOS on-device reader requires macOS 27 with Apple Intelligence enabled. Long answers
can reach the reader's reply limit, especially whole newspaper pages. Read newspapers in regions
or configure a fallback to have a second reader try those failures.

On Apple silicon Macs with at least 18 GB of memory, OvisOCR3 is an optional page reader for photographed
print and typescript. Download it in **Settings › Models › Advanced**, choose **Apple Vision** as Reader in
**Settings › Processing**, and turn on **Use a different reader for handwritten pages** to show the
page menus. In **Process Files**, use the menu beside a photograph to select **OvisOCR3**. It transcribes
the selected page on this Mac. If the read fails, Apple Vision tries the page. The run's existing
choices handle the other pages and the rest of the workflow. See the
[OvisOCR3 comparison](segbench-results/bench-corpus/ovisocr3-full-20261129.md).

See [the Mac reading benchmark](segbench-results/ocr-mac-local.md), [the handwriting comparison](segbench-results/ocr-mac-local-hw.md)
and [the same-page timing comparison](segbench-results/ocr-time-like-for-like.md) for the measurements.

### Document-break figures

Pages are grouped into documents by a model reading seven pages at a time. The figure is pages in exactly the right
document, measured on boxes of real papers checked by hand; it is not a forecast for any other collection. All routes
are scored on the same documents, those whose boundaries could be settled; unknown documents are left out of that
figure, while the checking count still counts every flagged place. "After checking" assumes every known boundary you
are shown is corrected. Places the model is unsure of are shown to you to check, and checking every one is always
possible; places it is sure of are not shown, and a few of them are wrong.

The local boundary model learned from one archive. On different material, especially handwriting, check the suggested
breaks. The test-box and public figures for the 2B model use the higher-precision build run on FarmShare.
The 8-bit build was checked on the development and locked boxes. Review the proposed breaks on your own material.
A paid second model can flag disagreements and leave the local suggestions intact. Skim the other breaks too,
since both models can make the same mistake. See [the segmentation results](../ArchiveOCRBench/README.md) for the
test runs, the after-training comparisons and the accuracy estimates. In the
[200-correction adaptation test](segbench-results/seg-adapt-lora.md), the adapted model missed a start in each box
and fell short of the requirement for use.

### Image correction

Image correction uses the page image and the first reading for one extra paid OpenRouter request per eligible page.
The [image correction comparison](segbench-results/ocr-postcorrect.md) found a tie on the checked archive panel
(−0.42 points, 95% interval −1.47 to +0.64) and a gain on 120 public readings (+1.47 points, +0.55 to +2.63).
It worsened 4 of 57 and 10 of 120 starting readings, respectively.

### Checking time

Your own checking time is counted at about 3 seconds a place (`SettingsSolver.checkSeconds`, 3.2), timed on one
person checking 92 places. It is shown
beside the machine time and is not part of it.

### Dates and names

The year each document was written comes from its text first, then from the page image where the text has none, then
from its folder or its neighbours. An estimated year is always marked Date Uncertain, and no year is written without
the words it came from. Senders, recipients and places are looked for only when names are among what matters most;
each name is shown with the words it was read from, or marked inferred.

### What each processing stage does

- **The copy you read: turning and straightening.** Pages are turned upright before reading. Once a page's text has
  been read, the copy you see is turned level if its lines slope by 1 degree or more, unless straightening is switched
  off. Nothing is cropped, cut or evened out, marks stay, and curved pages are not flattened.
- **Cleaning the image before it is read.** None: pages are read from the image as captured. Cleaning, conversion to
  black and white and removal of marks helped no program tested.
- **Columns and reading order.** Newspapers are read in regions in the layout helper's reading order, pictures
  included, by every reader but Qwen3.6 27B, which read newspapers as well whole as in regions and so reads them whole,
  faster and more cheaply. Photographs are corrected for perspective first. Each line is read once, by the region
  holding most of it; text outside every region is read in small pieces of its own; an unsuccessful layout or region
  reading falls back to the whole page. Until the helper is downloaded, newspapers read whole. Scanned newspapers can
  instead have their columns found by DocLayout-YOLO (newspaper-ocr's route, a separate download), which leaves
  pictures out; photographs always use the default helper. Everything else reads whole, and handwriting, registers,
  ledgers and uncertain kinds are never split.
- **Where the text sits on the page image.** On typed and printed pages the text is laid over the image line by line,
  free, so it can be selected and searched where it sits. Every handwritten page gets a separate text page; its lines
  are also found and the text fitted to them, and that layer stays on the image only where the fit is close (an
  alignment of 0.9 or more).
- **Stamps, signatures and notes in the margin.** Finding and listing marks is not offered yet. Page images are never
  altered to hide them, and the page's text includes them where the reader can read them.
- **Taking photos with the phone.** The capture app photographs each page at the camera's full quality with the flash
  off, keeps the original JPEG untouched, and warns when a frame is likely to read badly. The Mac sends readers a copy
  2,048 pixels on its long side; larger copies read no better in the tests.

---

## Keyboard map

| Menu | Command | Key |
|---|---|---|
| App | Settings… | `⌘,` |
| File | Add Files… · Choose Output Folder… | `⌘O` · `⇧⌘O` |
| View | Process Files · Live Capture | `⌘1` · `⌘2` |
| View | Previous Section · Next Section | `⇧⌘[` · `⇧⌘]` |
| Go | Previous Item · Next Item | `⌘[` · `⌘]` |
| Go | Quick Look | `Space` with the list or review canvas focused |
| Go | Find in Current View… | `⌘F` |
| Processing | Start Processing · Stop Processing · Cycle Provider | `⌘R` · `⌘.` · `⌥⌘P` |
| Processing | Remove from Queue | `⌘Delete` |

- The section commands cycle through the two main modes or the tabs in the frontmost Settings window.
  `⌃Tab` and `⌃⇧Tab` also cycle when focus is outside a text editor. Plain Tab and Shift-Tab move between controls.
- In Process Files, the item commands move through the displayed files or the focused waiting-batch list.
  In Manual Review and Segment Review they move through pages. In Live Capture they move through captured groups.
  A group or waiting batch previews its first photo or file.
- Find reveals the current view's filter. Return moves focus back to the list with the filter applied.
  Escape closes the filter and restores the complete list. In the file list, Shift-Up and Shift-Down extend the
  selection. Remove from Queue removes pending selections from the list while leaving their source files on disk.
- A field editor keeps its typing, Space, and Command-Delete. Review keys act on their own window and sheets keep
  their own Return and Escape actions. Navigation uses the existing control order for Full Keyboard Access and VoiceOver.
  See [Apple's keyboard guidance](https://developer.apple.com/design/human-interface-guidelines/keyboards/)
  and [the suite's shared shortcuts](../ArchiveReader/REFERENCE.md#keyboard-map-one-table-readercommand-in-corereadercommandtableswift).

## Test Files
- Located in `Test Files/` directory within the project (gitignored; **not in git** — no recovery via git).
- Deliberately slimmed to a representative + test-critical **minimum** (2026-07-18): all of
  `Ground Truth Segmentation/` (the tier-2 regression anchor — its CSVs + image sequences) and
  `Collection Segmentation*/` are kept whole; the OCR/QA collections (`Herrnstein`, `DeaverLLM`,
  `Dean Papers`, `Deaver and Hannaford`, `Surrey`) each keep a 20–40-file representative sample. The
  culled remainder (~13 GB) was moved to the macOS Trash, not hard-deleted.
- **Don't modify the surviving files, and don't delete the ground-truth folders** — they back the
  smoke/tier-2 tests. Only create new output files (never inside `Test Files/`).

---

## API Keys & LLM Calls
- **LLM/API calls are allowed and expected** — this app is built around them, and running them is a normal part of development and verification. The constraint is **cost, not permission**: keep spending low and get a key first.
- **Do not store API keys in code or config files** — Keychain, or user-provided at runtime, only.
- Before any **paid** run: (1) write a short test plan, (2) estimate the cost **and state it**, (3) use an already-provisioned key (`$OCR_KEY` / Keychain). **No permission step** — money was de-gated 2026-08-13 (`../AGENTS.md` §*Gating baseline*); ask the owner ONLY if no key exists for that provider at all.
- Keep costs low: prefer the cheapest capable model for tests (e.g., `gemini-2.5-flash-lite`, `claude-sonnet-4-6`) and the smallest input set that proves the behavior.

---

## Architecture Notes (macOS Native)
- Language: Swift (macOS app + iPhone companion, `ArchiveCaptureiOS/`) + Kotlin (Android companion, `ArchiveCapture/`)
- UI framework: SwiftUI (AppKit where needed); iPhone companion is SwiftUI + AVFoundation; Android is Jetpack Compose + CameraX
- Concurrency: Swift concurrency (async/await + TaskGroup) for parallel OCR workers; **Swift 6 strict concurrency** (`@MainActor`, `Sendable`, `nonisolated(unsafe)` for the few write-once statics)
- PDF generation: Core Graphics (dynamic page sizing for the text page)
- Filesystem tagging: `NSFileManager` extended attributes (`NSURLTagNamesKey`, `NSURLLabelNumberKey`)
- Networking: URLSession for LLM API calls; an `NWListener` HTTP receiver for Live Capture (`Net/CaptureServer.swift`)
- Settings: durable settings in `UserDefaults`/`@AppStorage` (shared across the main window and the ⌘, Settings scene) + Keychain for keys
- Build: XcodeGen — `project.yml` is authoritative; the generated `.xcodeproj` is **not committed** (gitignored). After cloning run **`./bootstrap.sh`** (installs XcodeGen if missing and regenerates every project); thereafter run `xcodegen generate` whenever files are added (never hand-edit `.pbxproj`). Prerequisite if not using bootstrap: `brew install xcodegen`.

---
## Project Structure
```
Archive Processor/
├── CLAUDE.md, README.md, AGENTS.md, prompts.md, POTENTIAL_FEATURES.md, KNOWN_ISSUES.md
├── macOS/                             # macOS app (XcodeGen: project.yml)
│   └── Sources/ArchiveProcessor/{Models, OCR, Tagging, Capture, Net, Views}/
├── ArchiveCapture/                    # Android companion app (Gradle)
├── ArchiveCaptureiOS/                 # iPhone companion app (XcodeGen: project.yml)
│   └── Sources/ArchiveCaptureiOS/{Net, Capture, Camera, UI}/
└── Test Files/                        # Do NOT modify; write outputs only
```

**Two former "god files" are split for concurrent work** (behavior unchanged):
- `OCR/OCRProcessor.swift` — the `@MainActor` class now holds only stored state + member types; its methods live in `OCRProcessor+{Pipeline,OCR,Tagging,ReviewFlows}.swift` (extensions) and its top-level model types in `OCRProcessor+Types.swift`. When adding a method, put it in the extension matching its concern; **all stored properties stay in `OCRProcessor.swift`** (Swift extensions can't add stored properties).
- `Views/OCRView.swift` — the main view; its sheets/rows/diff engine are separate `OCRView+*.swift` files (FileRowView, the review/model/resolution sheets, WordDiff).

**Refactor notes (behavior-preserving splits).** The `OCRProcessor` split is deliberately **coarse** (4 concern-extensions, not one-file-per-method): related state-mutating logic stays together, which lowers cross-file tracing cost for an agent — so there is intentionally no `+Persistence`/`+BatchOCR`/`+MainPipeline`. When verifying a future large move-only refactor: run the git move-proof (`git show --color-moved | grep …`) **tty-independently** — piping makes it pass for *any* commit, so it proves nothing on its own; audit access-level changes by **census-diffing** private members rather than grepping (Swift `internal` is keyword-less, so a grep can't see it); gate on a **warnings delta** to catch Swift-6 isolation drift (and beware an initial "0 warnings" that is really a cached build masking pre-existing ones). Testing-coverage gap to remember: the batch/instance-method GUI path (`startProcessing → review → performTaggingPhase → finalize`) is **not** exercised by `LiveCaptureTestDriver`, which only drives the live-staging `nonisolated` statics.

See the README's "Project Structure" for the full annotated file tree, and the **Concurrent / multi-agent development** section below (Background) for ownership lanes and shared hotspots.

---

## Implementation map

Per-file index (one line each); the folder tree + god-file-split rationale are under "Project Structure"
above, ownership lanes + shared hotspots under "Concurrent / multi-agent development."

`macOS/Sources/ArchiveProcessor/`
```
ArchiveProcessorApp.swift      @main App; main window + ⌘, Settings scene.
ContentView.swift              Top-level tab host (Process Files · Live Capture · Tools).
ProcessorAppDelegate.swift     Quit during a run: wait for the pages being read, then quit (W49.proc-resume-standard-runs).
Models/                        UI-free settings, pricing, keys, shared enums:
  ProviderModels.swift         Persisted, String-backed shared enums (LLMProvider/ThinkingLevel/
                               DocumentClassification/TaggingMode/RotationMode) + GatewayConfig. SHARED HOTSPOT.
  DefaultsKeys.swift           Single source of truth for UserDefaults/@AppStorage key strings.
  ModelSelectionStore.swift    Shared persistence of per-provider selected model + output dir.
  ProviderKeySpec.swift        Per-provider config driving the guided key-onboarding wizard.
  LocalAgentConfig.swift       Local Agent CLI backend selection (tool/path/model/concurrency cap); SHARED HOTSPOT (append-only; rides run snapshot).
  LocalAgentSpec.swift         Per-CLI config driving the guided Local Agent onboarding wizard (no key; claude/gemini).
  KeychainHelper.swift         Store/read API keys in the macOS Keychain.
  CostEstimator.swift          Per-model cost math (standard vs batch) for the estimator pane.
  TimeEstimator.swift          Rough wall-clock processing-time estimate for a batch.
OCR/                           OCR pipeline + provider clients:
  OCRProcessor.swift           @MainActor Process-Files pipeline controller — stored state here; methods
                               in +Pipeline/+OCR/+Tagging/+ReviewFlows, types in +Types (see god-file note).
                               +PostOCRFinalizer (W49.proc-unified-pipeline-1): `runPostOCRStages(PostOCRPlan)` and
                               `completeRun(RunCompletion)`, every route's tail after OCR; automatic tagging's answers
                               are kept per segment in `PendingRun.taggingProgress` (`taggingProgressKey`) for a resume.
                               Every route shows the same reviews; a resume skips the whole-run review only when its
                               record's `reviewWholeRun` says it was off at Start (W40.fix-processor-resume-reviews).
                               W49.proc-unified-pipeline-2: where the reading is journaled first (`defersOutputWrites`),
                               `handleOCRResult` only reserves the path (`deferredOutputs`); rotation regenerations and
                               Classification rewrites skip a held output, `tagOutput` holds its last tag write, and
                               `materializeDeferredOutputs` writes it once (`writeOutput`/`recordOutputWrite`) before
                               tagging, or in Segment & Tag after its window. The identity is still stamped at filing
                               (`prepareCatalogueFiles`): `OutputFileSafety` refuses to remove or rewrite an identified
                               PDF, and in-run removals, header rewrites and merges need working PDFs without one.
  AnthropicClient·GeminiClient·MistralClient.swift   Single-shot OCR client per provider.
  OpenAICompatibleClient.swift OCR via any OpenAI-compatible gateway endpoint; also native OpenAI and the pinned
                               OpenRouter provider (`openRouter`; routes in ProviderModels `OpenRouterRoute`).
  BatchOCR.swift               Batch (discounted, async) OCR clients + shared error-body parsing.
  OCRCascade.swift             Cheap-first cascade: a failed page goes to the user's escalation model (W41.app-ocr-cascade).
  InstitutionalComputeImport.swift  Cluster bulk text matched by image SHA-256; per-page cluster provenance (W41.app-institutional-compute).
  PageKinds.swift              The one list of page kinds (W42.int-s3): PageKindName, PageKind.detect (Finder tag, newspaper, classifier).
  PageKindClassifier.swift     Each page's kind on this Mac: the bench's Vision-signal + feature-print regressions (W41.app-page-kind).
  PageKindRouting.swift        Kind → the guide's first runnable pick; the run's PageReaderPlan and per-page PageReaderRecord.
  OCRRefusalFallback.swift     Second readers for a page Gemini refuses, directly (W41.app-ocr-default) or through `agy` (W52.proc-agy-refusal-fallback).
  OCRPrompt.swift              Shared OCR prompt builder (all providers except Mistral OCR).
  ImageEncoding.swift          Shared image→JPEG downscale/encode (byte-identical across providers).
  NetworkSession.swift         Global in-flight-request limiter (the rate-limit choke point).
  KeyValidator.swift           Validate a pasted key with one cheap live call → plain-English status.
  LocalAgentClient.swift       OCR/text via a subscription-authed CLI (claude/gemini/codex) subprocess; dedicated concurrency cap + usage-window pacing.
  LocalAgentValidator.swift    Detect + verify a CLI is installed & signed in → plain-English Status (CLI analog of KeyValidator).
  RotationDetector.swift       Local (Vision) upright-rotation detection.
  PageVisionCache.swift        One Vision pass per page file, turn and request profile, shared by the stages that
                               repeat it (W49.proc-vision-page-cache; `scripts/test-vision-page-cache.sh`).
  LLMRotationDetector.swift    Vision-LLM upright-rotation detection (compares the 4 candidates).
  PDFGenerator.swift           Build the 2-page output PDF (image + dynamic-height OCR-text page).
  PDFTextExtractor.swift       Read OCR text + classification back out of existing PDFs.
  PDFToImageConverter.swift    Render PDF pages to JPEGs for OCR input.
  ScannedPDF/ScannedPDFEngine.swift     Scanned PDFs mode, one file (W52.proc-pdf-engine): intake, `.ocr.pdf` names,
                               fake-reader-testable read loop over `CompressedDocument` (C29 pages skipped, one render
                               at a time, placed or text page), extract text, exclusive-rename publish; no Reader artifacts.
  ScannedPDF/ScannedPDFProcessor.swift  Its @MainActor run coordinator: list, Start/Cancel/Retry Failed, digital-text
                               prompt/remember, destination reservation, output-folder bookmark, helper concurrency.
  ScannedPDF/ScannedPDFReaderRoute.swift App wiring for `ScannedPDFProcessor`: resolves `ReaderChoice` via
                               `PageReaders.reader` (built-in = the engine's own recognition), `LocalModelSupervisor`
                               stage, `PDFNoteLinkWriter`, and Finder reveal.
  ScannedPDF/ScannedPDFSpreads.swift    Facing-page spreads (W52.proc-pdf-spreads-and-resume): `detect` (the Archival
                               Photos detector, cut kept per page), `writeSplitCopy` (approved spreads drawn again as JPEG
                               halves, other pages spliced from the source by qpdf, read-back checked). The engine refuses
                               a spread to split that carries marks while Keep highlights and notes is on.
  ScannedPDF/ScannedPDFCheckpoint.swift Crash-resume journal: one JSON a page read by a page reader, under
                               `Application Support/ArchiveProcessor/ScannedPDFCheckpoints_NoBackup/`, keyed by source
                               SHA-256 + size + reading-settings fingerprint; stale ones dropped, 30-day prune, deleted
                               only after a verified publish. The built-in reader's whole-file pass is not journalled.
  SampleOCRTester.swift        One-off sample-OCR test helper.
Tagging/                       Finder-tag writing + segmentation (Tier-2 — writes irreplaceable data):
  MacOSTagger.swift            Fresh-write ADAPTER over `ArchiveCore.CoordinatedTagWriter`; writes Finder tags
                               (subjects/date/Quality/color + trailing Unread) — no direct `setResourceValue` here.
  TagGenerator.swift           LLM tag generation from OCR text with ProcessorCore.TaggingPrompt.
  UnifiedMetadata+Run.swift    One post-OCR request off this Mac's models. ProcessorCore.UnifiedMetadata builds
                               the prompt and interprets the tags, date, names, item fields and enclosure (§11 in prompts.md).
  EntityExtractor+Run.swift     The names call and EntityRunPolicy. ProcessorCore.EntityExtractor builds the prompt,
                               parses names and checks quotes against the document text (exact or at edit distance 1–2).
  DateRoute+Run.swift           Collection settings, document inputs, trace and image calls, apply(to:) and date
                               inheritance. ProcessorCore.DateRoute holds candidates, prompts, reply and evidence
                               checks and the date decision (08-dating.md §3).
  ItemFieldExtractor+Run.swift  The dedicated item-field calls. ProcessorCore.ItemFieldExtractor and ItemFieldResult
                               hold the prompts, reply rules, fill policy and PDF header values.
  DocumentSegmenter.swift      Infer document boundaries (Start/Continuation) from OCR/classification;
                               `enclosureOf` (W37) from the OCR `[enclosure]` marker, never adjacency.
  CollectionSegmenter.swift    Group files into box/folder collections.
  ProcessorTagChanges.swift    Both vocabularies follow the Reader's and Notes' renames, read from each known
                               archive's .archivesuite/tag-changes.json without asking (W40.tag-rename-suite).
  ProcessorTagsWindow.swift    Window ▸ Tags (W40.tag-window-processor): the suite's shared Tags window over both
                               vocabularies; rename, merge and remove as one Undo, renames and merges recorded in
                               each known archive's change log. Never writes an output file.
  SystemTagsProvider.swift     Existing-subject autocomplete for tagging UIs, over the persisted
                               `ArchiveCore.TagVocabulary` (per-root CorpusWalker harvest + what the
                               operator types + every verified write). No Spotlight since W26.vocab.
Settings/                      W46.settings-solver: the settings layer's solver; W46.settings-layers: its three layers;
                               W46.settings-interviews: the two interviews that fill them; W46.settings-sheet: the sheet.
  SettingsRouteTable.swift     Decodes the bundled `segbench-results/settings-routes.json` (the rule table,
                               `scripts/segbench/settings_routes.py`) and `ocr-pair-matrix.json` (reading ties).
  SettingsSolver.swift         `SettingsResources` + `SettingsAnswers` → one pick per stage and part (reading per kind
                               and stratum, dating per step, names per kind), each with a one-sentence reason naming
                               its row and pair entry, the hollow rows' reasons, up to four better routes with the one
                               reason each is out, the limit to relax, the kit's after-training points.
                               Self-test: `SettingsSolverTestDriver`, `scripts/test-settings-solver.sh` (the cases of
                               `execution-plans/processing-review/13-stage-rules/13-profile-tests.md`).
  SettingsLayers.swift         The general, project and collection layers: each holds only the values it answered
                               (`SettingsKey`, with source and reset); `SettingsResolver` reads them live, nearest
                               first, into the solver's resources and answers; `ResolvedSettingsSnapshot` is the
                               frozen record (the layers' `values` and the run's typed `run` config). Replaced the
                               UserDefaults processing profiles (no migration).
  ResolvedRunConfig.swift      W49.proc-settings-config-unify: the one Codable value every run reads (reading, documents,
                               dates, output), resolved from UserDefaults and the general layer; `RunCredentials` (never
                               Codable) holds the keys. Process Files, resume (`PendingRunSnapshot.config`), paid
                               batch, mixed PDF and Live Capture all run on it; `forRecord` strips address credentials.
  SettingsLayerStore.swift     Tier-2 (writes beside the output). General, project and older spend rows in
                               Application Support `settings-general.json`; paid request attempts in
                               `paid-requests.sqlite` (PaidRequestJournal.swift). The collection's document in
                               `<output>/.archivesuite/collection-settings.json` and one file per run in its `runs/`
                               (`SPEC/collection-settings.md`): atomic, never through a link, never over a run record,
                               an unreadable document set aside, a newer or unopenable one left alone. `snapshot` at
                               every run start into the pending record; `record` once the run is committed (Process
                               Files, batch, re-OCR) or, for Live Capture, per collection folder at Finalize. Self-test: `SettingsLayersTestDriver`,
                               `scripts/test-settings-layers.sh`. UI: the Processing tab's scope bar (`Views/Settings/SettingsScope.swift`).
  ReviewCorrections.swift      Tier-2 (writes beside the output). The collection's review records for the training
                               kit (W46.kit-corrections-store): when a window-segmented run's skim closes,
                               `recordReviewedGaps` (`OCRProcessor+WindowSegmentation.swift`) writes every reviewed gap
                               (proposal, final call, checked / changed / accepted, each page's name and SHA-256) to
                               `<output>/.archivesuite/corrections/gaps-<run id>.json`, off the main actor; a resumed
                               run's record replaces its first. SPEC §"The review records"; the kit counts them with
                               `scripts/segbench/institutional-compute/kit_corrections.py`. Self-test:
                               `ReviewCorrectionsTestDriver`, `scripts/test-review-corrections.sh`.
  SettingsInterviews.swift     The two interviews' logic: `MacInventory` (memory, keys by `KeychainHelper.exists`,
                               never the secret; `claude` a plan only once its sign-in check passes; a ChatGPT
                               sign-in), the four starting points as fills, `GeneralInterviewAnswers` (skipping
                               writes only what was found: "Free, on this Mac"), `KindMeasurement` (the kind
                               classifier on up to 40 pages spread through a batch of photos and PDFs), and
                               `CollectionInterviewAnswers.mixAndStrata` (period, languages and scripts → the public
                               test sets; `SPEC/collection-settings.md`). Views: `Views/GeneralInterviewView.swift`
                               (first start, Settings; its "Reading pages" section offers the managed page
                               readers by name, unticked, started on Save only, and closing it makes Apple
                               Vision the Reader where none was ever stored, W49.proc-local-ocr-onboarding);
                               the collection's answers are the Advisor's inputs
                               (`SettingsAdvisor.swift`). Self-test: `SettingsInterviewsTestDriver`,
                               `scripts/test-settings-interviews.sh`.
  SettingsAdvisor.swift        Draft, comparison, preview and save for general defaults, a project or a
                               collection. The wizard and Advanced share one draft. Save answers omits
                               stage choices. Apply also saves those choices, clears requested overrides
                               across layers and switches the supported Process Files settings on this Mac.
                               Views/Settings/SettingsAdvisorSheet.swift and AdvisorWizardPages.swift use
                               ProcessorCore/AdvisorWizard.swift for navigation, input checks and completion.
                               Settings opens it independently. Processing can supply files for sampling.
                               First launch presents the same sheet. Tests include AdvisorWizardTests and sections 7 and 9
                               of SettingsSheetTestDriver.
  SettingsSheetModel.swift     The Advisor's content (`12-settings-design.md` §3.3, shape A), from the table,
                               the solver and the resolved layers: the limits and their sources, the batch totals,
                               one card per stage (the pick and its family, per-kind figures, cost, time, memory,
                               what a better figure would need, the nearest
                               alternatives, the override menu with the app's pick for the way back, what Process
                               Files runs and whether the pick can be applied to it). The rule stages' texts (notes
                               01, 02, 03, 05, 06, 11) are REFERENCE.md §"Settings Handbook"; their switches are in the
                               Settings tabs (W49.proc-settings-docs-tests-cleanup).
                               An override is `override.<stage>.all` in the nearest layer, read as the solver's
                               `onlyRoutes`. Drawn by the Advisor's stage rows and Range tab (`SettingsAdvisorPage`).
                               Self-test: `SettingsSheetTestDriver`, `scripts/test-settings-sheet.sh` (words, labels, a
                               no-bench-ids check, offscreen pages).
  SettingsRangeModel.swift     The sheet's Range tab (§3.4): one chart per card stage from the same solution — list
                               price per 1,000 units (free band: this Mac, a plan or cluster the user has) against the
                               card's comparable figure; marks hollow with every blocker, faded when the route alone
                               would break what the other stages leave of the ceiling or the hours; the undominated
                               line over usable routes; the red line for the ceiling left; the full table; the kit's
                               after-training points by the fine-tuning answer. A click sets the card's override, the
                               app's own pick clears it. View: `Views/SettingsRangeView.swift` (plain shapes, so the
                               offscreen render sees it); self-test section 8 of `SettingsSheetTestDriver`.
Adoption/                      W49 the pre-app archive's adoption tool (Tier-2: it files a derived archive; the
                               source is read only). Contract: `SPEC/adoption.md`; run: `scripts/adopt-archive.sh`.
  AdoptionManifest.swift       The reviewable plan: proposed facts with rule and evidence, review reasons, decisions.
  AdoptionInventory.swift      Read-only walk: tag/colour facts, original pairing, review routing, corpus refusal.
  AdoptionConversion.swift     Catalogue pairs and Preservation originals in a new root, frozen first in the ledger.
  AdoptionVerification.swift   Re-reads the derived archive against the manifest and the untouched source.
  AdoptionClassify.swift       Optional label classifier for unmarked photos: estimate first, then a capped run.
  AdoptionLabels.swift         The old label backfill: Box/Folder labels from originals into container runs.
  AdoptionCommand.swift        The headless steps (`ARCHIVE_ADOPT`, Debug) and their reports.
  AdoptionTestDriver.swift     $0 self-test on a fixture tree (`scripts/test-adoption.sh`).
ReOCR/                         W44 Improve OCR (Tier-2: it replaces archive PDFs' text pages). Contract:
                               `SPEC/improve-ocr.md`; why: its §6.
  ReOCRPairs.swift             Positive validation of suite image/text pairs; the replacement text page (header kept).
  ReOCRIncrementalWriter.swift The candidate: an incremental revision on the pinned static PDFium
                               (`scripts/bootstrap-pdfium.sh`, `macOS/PDFium/module.modulemap`), proven by
  ReOCRPreservationCheck.swift   the original-as-prefix + kept-page object-graph check.
  ReOCRFileWriter.swift        The only content writer: backup, journal, coordinated RENAME_SWAP publish, recover.
  ReOCRJob.swift               One file: start (prepare, read image pages, candidate), accept (receipt, reviewed-flag
                               clear), reject, restore, recover; `reader(for:)` the chosen route only.
  ReOCRImageInput.swift        The image a page is read from: its verified Preservation Copy, turned to match the
                               page, else the reading PDF's image and why (W49.proc-reocr-preservation; job §18).
  ReOCRRanking.swift           Ranked readers per Kind over the settings route table (+ ReOCRGrouping).
  ReOCRDialogModel.swift       The dialog's state without views (Kinds, groups, choice, estimate, run).
  ReOCRHistory·FlaggedFinder   Kept versions (restore/remove); PDFs flagged OCR Poor under a folder.
  ImproveOCRRequestStore·Handoff  A Reader link: checked, resolved inside its root, recorded once, opens the dialog.
  ReOCRSupportConnection.swift The saved shared-folder connection (bookmark + store ID).
                               Self-tests: `scripts/test-reocr-{preservation,writer,filewriter,pairs,job,ranking,
                               request-store}.sh`; VM UI: `ProcessorUITests.testImproveOCR*`.
Segmentation/                  W36 window segmenter (not Tier-2: proposes boundaries, writes nothing). Contract:
                               `execution-plans/segmentation/04-options-build.md` Part 3 §2. `TaggingMode` says who
                               tags, `SegmentationApproach` who segments; `SegmentationPlan` joins them.
  RunSegmentation.swift        `SegmentationPlan` (automatic+manual → the per-page review sheet as before;
                               autoDate/human+manual → `ManualSegmentTagView`; any other approach → windows), the
                               flagged-gap model (`FlaggedReview`: items, keep/split/join → classifications, count
                               line, skim note), and the transport a run's keys / `claude` give.
  (pipeline half)              `OCR/OCRProcessor+WindowSegmentation.swift` `runWindowSegmentationStage`: box/folder
                               confirm → windows → `Views/FlaggedBoundaryReviewSheet` → the skim
                               (`DocumentSegmentReviewSheet` with note + Checked marks). Called from startProcessing,
                               the pre-OCRed path, resumeRun and resumeBatch. Limit/error → "check the rest myself"
                               or stop (resumable: `PendingRun.segmentationWindows`, saved as each window lands,
                               and `segmentationAnswers`).
                               Self-test: `SegmentationReviewTestDriver`, `scripts/test-segmentation-review.sh`;
                               VM UITest `testFlaggedBoundaryPassNeedsEveryAnswerBeforeDone`.
  SegmentationApproach.swift   `SegmentationApproach` (manual/claude/gemini/openai/mix/glm/local/gemini-text, `DefaultsKeys.segmentationApproach`,
                               default manual; with nothing saved, the settings solver's segmentation pick is saved,
                               W46.settings-solver, replacing W41.app-seg-default's Gemini rule);
                               `SegmentationOptions` decodes the bundled `segbench-results/options.json`
                               (window shape, rule, level, voters, figures); `WindowVoter.catalog` + prompt-id check; a voter with
                               `sendsImages` false (gemini-text, W46.seg-text-tier-app) gets requests with no images.
  WindowSegmenter.swift        Port of the bench: 7/3 windows, reply parser, per-voter combine, min/mean rules and the
                               2B's disagreement rule (W46.seg-review-rule), the concurrent runner (each voter's own
                               page size; a local voter one window at a time; retry once; gaps no answer covered →
                               flagged at 0; usage limit → stop keeping answered windows, resumable).
  WindowPrompts.swift          Prompts w1/g2/c1, verbatim from the bench, and g2t, g2 with its image paragraph replaced
                               (the test compares each rendering byte for byte).
  WindowTransports.swift       API (Anthropic/Gemini/OpenAI, injectable HTTP seam), `claude -p` (temp dir of page
                               files), and per-provider routing.
  LocalSegmenter.swift         The `local` approach (W41.app-local-seg): the corpus-trained Qwen3.5 2B through mlx-vlm
                               on this Mac, no key. `LocalWindowTransport` uses the pinned `LocalModelSupervisor` worker
                               or probes an explicit server. The run records the revision or server. 1,024 px, thinking
                               off, one window at a time. The chooser's Mac and memory notes, the
                               zero-shot note and manuscript warning. Beside an online partner (`spec(for:partner:)`,
                               `DefaultsKeys.localSegmenterPartner`, Gemini or Claude) only the gaps the two disagree
                               on are flagged (note 07 §3 "Review rule").
                               Its options.json row: `method_openrouter.py option-local-seg`.
  SegmentationEngineTestDriver.swift   $0 headless self-test (`SEGMENTATION_ENGINE_TEST=1`,
                               `scripts/test-segmentation-engine.sh`): reproduces the bench's verdict on every gap
                               of a recorded box (`scripts/segbench/engine-fixture-deaver.json`, from
                               `export_engine_fixture.py`), plus rules, failure, usage limit and transports.
  SegmentationChooser.swift    The chooser's row text + cost (Part 3 §3-4); UI in `Views/SegmentationChooserView.swift`
                               (the choice and its run controls; the figures are on the Advisor).
                               Self-test: `SegmentationChooserTestDriver`, `scripts/test-segmentation-chooser.sh`.
  PlanUsage.swift              The Claude plan route (W36.seg-opt-subscription, `segbench-results/usage.md`): the
                               `stream-json` meter (`rate_limit_event`), `PlanCalibration` (points per notional
                               dollar; rule-7 discards), `PlanCalibrationStore` (median of the last 5 runs, in
                               `DefaultsKeys.segmentationPlanCalibration`), `PlanRunGate` (pause at a 90% five-hour
                               meter; the one first-run question), `ClaudeRoute` (key or plan, asked only when both
                               exist). Reports the CLI's billing category and plan meter. Self-test: `SegmentationPlanTestDriver`,
                               `scripts/test-segmentation-plan.sh`.
  ChatGPTPlanTransport.swift   The ChatGPT plan route (W36.seg-opt-siwc): the voter's windows through the Responses
                               API with the Sign in with ChatGPT token (`store: false`, `stream: true`, SSE; only a
                               completed response answers), OpenAI's subscription_sharing_* codes mapped to stop /
                               fail / retry, `ChatGPTRoute` (key or plan, asked only when both exist). The account is
                               `Net/ChatGPTAuth.swift`; the controls `Views/ChatGPTPlanControls.swift`. Self-test:
                               `SegmentationChatGPTTestDriver`, `scripts/test-segmentation-chatgpt.sh` (fake server).
Capture/                       Live Capture core (Tier-2):
  CaptureSession.swift         Owns a live session: incoming folder, token, received photos, receiver
                               lifecycle, ingest(...) (durable-manifest-before-ack, idempotent (group,seq)),
                               backup folder, segment-complete / drain-gate state.
  CaptureModels.swift          CaptureGroupType + captured-photo/group types (mirrors the phone).
  SessionProcessingConfig.swift  A run's `ResolvedRunConfig` + `RunCredentials` + page plan (dynamic member lookup onto
                               the config; holds no copy of a setting). Locked at session or run start.
  LiveCaptureProcessor.swift   Streams OCR/tag/PDF per segment as it arrives; end-of-session finalize.
                               Stages into the VISIBLE backup folder (`<session>/_processed/`); finalize
                               deletes a source only after its output is confirmed at the destination
                               (`filedGroupIds`), via the Trash. (Recovery Core Directive.)
  ContainerLabelCapture.swift  W47.ct-processor-capture: a Box/Folder label photo read into container fields
                               (`ContainerLabelReader` on its Vision lines; Luna on the gateway for titles, else
                               Gemma 3 12B on this Mac, `ContainerLabelGemma.swift`; test-local-models §8) and the
                               finalize write into `.archivesuite/containers.json`. Card: `Views/ContainerLabelCard.swift`;
                               Process Files: `OCR/OCRProcessor+Containers.swift`. Checks: test-manifest-persistence.sh,
                               test-collection-organize.sh (W47 lines).
  (OCR/OCRProcessor+Tree.swift)  W47.ct-processor-intake: a dropped tree filed in the same folders below the output
                               folder; `ProcessFilesTree` (collect, overlap refusal, the level map offered at Start).
  LiveCaptureTestDriver·ProcessFilesTestDriver·FileRelayTestDriver.swift   Headless env-gated end-to-end
                               test drivers (live-staging / Process-Files GUI / FileRelay invariants).
                               Every `*TestDriver`/`*ProofDriver`/`*Contract`/`*Tests`/`*Test`/`*Fixture`/
                               `*Probe`/`*LiveDriver` file, and any file opening `#if DEBUG`, is wrapped in `#if DEBUG`
                               and dispatched from ContentView only in Debug (W40.a5); scripts build Debug.
                               `scripts/lint-release-drivers.sh` (a gate step) fails a new file without it.
  LiveCaptureRecoveryTestDriver.swift   $0/no-OCR headless self-test (`LIVECAPTURE_RECOVERYTEST=1`) of the
                               data-safety invariants: confirm-before-delete + trash-not-rm.
  ProcessFilesTagWarningTestDriver.swift   $0/no-OCR headless self-test (`PROCESSFILES_TAGWARN_TEST=1`) of
                               the W23.m5/h5-fu output-warning contract: a refused Finder-tag write and a
                               placeholder image page are REPORTED, not swallowed by `try?`.
  DualDateTestDriver.swift     $0/no-OCR headless self-test (`DUAL_DATE_TEST=1`, `scripts/test-dual-date.sh`)
                               of W37.dual-date: enclosure marker/relation, cover date → `Sent With`, JSON/
                               resume round-trips, PDF source-date header lines (written by Live Capture only:
                               Process Files renders its PDF before tagging and does not rewrite it).
Net/                           Phone↔Mac transports + cloud relay (Tier-2; the protocol is a SHARED HOTSPOT):
  CaptureServer.swift          LAN HTTP/NWListener receiver; Bearer-authed routes (see hotspot list).
  ChatGPTAuth.swift            Sign in with ChatGPT, natively (OpenAI's devkit is JS): loopback `/callback` + PKCE,
                               `dynamic_agent_client` registration (the issued client id kept for refresh/re-sign-in),
                               RS256 ID-token check against the discovery JWKS, serialized rotating refresh, revoke on
                               sign-out. Tokens in the Keychain (`ChatGPTPlanCredentials`), host id in defaults.
  CaptureReceiver.swift        The receiver role: accept phone pages → ingest, ack only on durable.
  CaptureValidation.swift      Shared group-id safety (path-traversal guard) for both receivers.
  AOABridge.swift              Negotiates Android accessory mode and runs a QR-authenticated tunnel.
  USBBridge.swift              Keeps adb reverse asserted for the explicit Android USB debugging fallback.
  USBMuxBridge.swift           iPhone cable route: usbmux tunnels into the app's 48628, the AC1 HMAC answer,
                               spliced into CaptureServer's loopback-only cable listener (§Live Capture, USB local relay).
  FileRelayReceiver.swift      Watched-directory relay receiver (offline cloud stand-in) + ScanReport.
  RelayObjectFormat.swift      Canonical relay object names/JSON/fingerprint; see SPEC/relay-object-format.md.
  DriveObjectStore.swift       RelayObjectStore over Google Drive (the production cloud relay).
  DriveClient.swift            Drive REST v3 client behind a mockable HTTP seam.
  DriveAuth.swift              Google OAuth (loopback PKCE, drive.file scope).
Views/                         SwiftUI (+ AppKit where needed):
  OCRView.swift                Process Files window; its rows/review/model/resolution sheets + WordDiff live
                               in OCRView+*.swift (see god-file note).
  LiveCaptureView.swift        Live Capture tab: pairing QR, session status, tag cards, Backup Folder reveal.
  SettingsView.swift           The ⌘, Settings scene: the seven-tab toolbar; each tab in Settings/.
                               The page-kind guidance (`OCR/OCRPageGuidance.swift`, W41.app-ocr-hierarchy) now only
                               feeds page-kind routing; what reads which pages best is the Advisor's reading card.
  ToolsView.swift              Tools tab: Compare Models + Test Resolution + Processing History.
  CollectionFinalizeSheet.swift  End-of-session: name each collection or append to an existing folder.
  BoxFolderConfirmSheet.swift  Confirm/reclassify every box/folder identification.
  ManualTaggingSheet·ManualSegmentTagView.swift  Sequential manual per-segment tagging.
  ManageModelsView.swift       Add/remove custom model IDs (beyond the built-in lists).
  ProviderKeyWizard.swift      Guided BYO-key onboarding wizard (driven by ProviderKeySpec).
  LocalAgentWizard.swift       Guided Local Agent CLI onboarding wizard (no key; driven by LocalAgentSpec).
  TagInputField·KeyboardTokenField.swift  Autocompleting tag entry + its AppKit keystroke field.
  ArchiveThumbnail·ZoomableImageView.swift  Thumbnail + full-image zoom viewer.
  DropReceiver.swift           Drag-and-drop file intake.
  ImproveOCRView.swift         W44 Improve OCR dialog, its controller, the Files-tab hooks and the history sheet.
```

**Companions** (separate build; the phone↔Mac protocol + relay object format are the only shared surface):
- **iPhone** — `ArchiveCaptureiOS/Sources/ArchiveCaptureiOS/`: `App.swift`/`ContentView.swift`;
  `Camera/{CameraController,CaptureRotation}.swift` (each shot carries the EXIF orientation of how the phone was held;
  host tests `scripts/test-ios-capture-rotation.sh`); `Capture/{CaptureModels,CaptureViewModel,SessionStore}.swift` (durable
  capture queue); `Net/{MacEndpoint,MacClient,SegmentTransport,FileRelayTransport,DriveRelayTransport,
  DriveClient,DriveAuth,DriveTokenStore,DriveOAuthConfig,RelayObjectFormat,USBRelay}.swift` (`USBRelay`: the cable
  route's loopback tunnel port 48628 and local relay 48629, the AC1 challenge; host tests `scripts/test-ios-usb-relay.sh`); `UI/{ConnectScreen,CaptureScreen,QRScannerView,CameraPreview,
  SegmentTagSheet}.swift`. Own `project.yml` (`xcodegen generate` after adding files); camera capture needs
  a physical device (the simulator has none).
- **Android** — `ArchiveCapture/` (Gradle, Kotlin + Compose + CameraX), the mirror:
  `net/{MacClient,MacEndpoint,QrAnalyzer,SegmentTransport,FileRelayTransport,DriveRelayTransport,DriveClient,
  DriveAuth,RelayObjectFormat}.kt`, `capture/{CaptureModels,CaptureViewModel}.kt`,
  `data/{SessionStore,PhoneBackup,Prefs}.kt`, `ui/{ConnectScreen,CaptureScreen,SegmentTagSheet}.kt`. Fully
  independent except the phone↔Mac protocol.

**W25.retry-backend correction (2026-09-05).** The earlier A1 discussion of a "retry-with-model" sheet is
superseded: all retries reproduce their immutable run/session backend, the provider/model picker is removed,
and the only per-item retry sheet controls image rotation. Live Capture uses
`retryFailed(groupIds:rotation:)`; its processor-held `rotationRetryTarget` remains part of the finalization
guard, but cannot alter routing or credentials.

---

# Background — full original text of the sections compacted in CLAUDE.md

`CLAUDE.md` keeps the rules of these three sections under the same headings; this is the longer original wording,
kept for the rationale. Where the two differ, `CLAUDE.md` wins.

## Concurrent / multi-agent development

**Worktree-first is mandatory** — the rule + rationale live in the root [`../CLAUDE.md`](../CLAUDE.md)
(*How we work* + *Worktree-first*). The per-app specifics below (build isolation, ownership lanes, shared
hotspots) assume you're already isolated in your own worktree.

**Worktree lifecycle** (paths contain a space — always quote):
```bash
git worktree add "../ap-wt-<lane>" -b <branch>   # isolated sibling checkout on its own branch
cd "../ap-wt-<lane>/ArchiveProcessor" && xcodegen generate   # required: .xcodeproj isn't committed
# ...work, build (below), commit...
git worktree remove "../ap-wt-<lane>"   # ./build is gitignored, so it doesn't block removal
```

**Per-worktree build isolation** — give each worktree its own DerivedData so concurrent builds don't collide:
```bash
xcodebuild -scheme ArchiveProcessor -configuration Debug -derivedDataPath ./build/DD build
# iOS companion (W40.i1): the generic destination needs the bundled SDK only, no simulator runtime.
(cd ../ArchiveCaptureiOS && xcodegen generate && \
 xcodebuild -scheme ArchiveCaptureiOS -destination 'generic/platform=iOS Simulator' -configuration Debug -derivedDataPath ./build/DD build)
```
`./build` is already gitignored, so per-worktree DerivedData is never committed. Note: `-derivedDataPath` isolates DerivedData and module caches but **not** the shared user-level Clang cache (`CACHE_ROOT`) — treat it as "separate DerivedData per worktree," not fully sandboxed.

**Ownership lanes** — avoid two instances editing the same lane at once:
- **Android** — `ArchiveCapture/` (Gradle, Kotlin). Fully independent.
- **iPhone** — `ArchiveCaptureiOS/` (Swift 5). Back in the verify loop since W40.i1 (2026-10-21; parked
  2026-07-18 to 2026-10-21): the health gate builds it (`ios-build`). Independent *except* the phone↔Mac protocol.
- **macOS OCR core** — `Sources/ArchiveProcessor/{OCR, Models, Capture, Net}`.
- **macOS Views + Tagging** — `Sources/ArchiveProcessor/{Views, Tagging}`.

**Shared hotspots that force cross-lane coordination:**
- **`Models/ProviderModels.swift` enums** (`LLMProvider`, `ThinkingLevel`, `DocumentClassification`, `TaggingMode`, `RotationMode`): all **`String`-backed, `Codable`, and persisted** (UserDefaults + encoded snapshots). **Never rename a case or change an explicit rawValue string** — that orphans users' saved settings. Appending new cases is safe; reordering cases is harmless (the persisted key is the string, not the position). (Exception taken under the no-production-material directive, 2026-08-01: W36.seg-opt-review removed `TaggingMode.autoDateManualSeg`, now `autoDate` + the Segmentation approach Manual; a stale stored value reads as the default.)
- **Phone↔Mac protocol:** `Net/CaptureServer.swift` (Bearer-authed routes `GET /ping`, `POST /photo`, `POST /segment/complete`, `POST /session/complete`, `POST /phone/status`, `POST /session/disconnect`) ↔ both companions' `MacClient` (`ArchiveCaptureiOS/.../Net/MacClient.swift` + Android `net/MacClient.kt`). The cloud-relay transport shares a second contract — the object format in [`../SPEC/relay-object-format.md`](../SPEC/relay-object-format.md) (`Net/RelayObjectFormat.swift` ↔ the phones' mirror). Change all sides together. *(The gate's `ios-build`
  step builds the iOS mirror, and `scripts/test-relay-golden.sh` checks its `RelayObjectFormat.swift` for parity.)*
  The iOS view model's queue and session logic lives in UI-free `Capture/CaptureQueue.swift`, tested on the host by
  `scripts/test-ios-capture-queue.sh` (swiftc, gate step `ios-capture-queue`); keep UIKit, AVFoundation and Photos
  out of it, `CaptureModels.swift` and `SessionStore.swift`, and add an iOS queue fix's failing test to `HostTests/`.
- **The two `project.yml` files.**
- **`packages/ArchiveCore` (shared Swift package).** The tag/PDF/link contract both apps depend on. Its
  `CoordinatedTagWriter` (`Tags/TagWrite.swift`) is the single Finder-tag write choke-point — Processor's
  `MacOSTagger` is a *fresh-write adapter* over it and Reader's `TagWriter` a *delta adapter*, so no app calls
  `setResourceValue` directly and the coordinated write + verify can't drift. `DocumentTags`, `PDFFormatStatus`,
  `DurableLink` and `PDFThumbnailer` are the shared cross-app types. A change here is
  **Tier-2** and must build+test **all three** apps (Reader + Processor + Notes), not just Processor. SPEC:
  [`../SPEC/tag-format.md`](../SPEC/tag-format.md); build lane: `swift test` in `packages/ArchiveCore` (~100
  tests; wired via `project.yml` → `packages: ArchiveCore`, `path: ../../packages/ArchiveCore`).

**Rules:** never hand-edit `.pbxproj` (edit `project.yml` + `xcodegen generate`, now also required after clone); keep commits small and rebase often; build-verify before every commit.

---

## Verification & review policy (no human in the loop)

This project is maintained by Claude with **no human reviewer, no CI, and minimal automated tests**, yet it
writes **irreplaceable data** (archival photos that can't be re-shot), uses strict Swift-6 concurrency, and
spends real money on API calls. So verification is **deliberate and tiered by risk** — not the same effort on
every change. **Decision (2026-07-04): yes, do adversarial review before pushing — but tier it as below** so
the cost matches the risk instead of running a heavy review on every trivial edit.

**Tier 1 — every commit (always):** build clean with **no new warnings** (`xcodegen generate` + `xcodebuild … build`),
and self-review the diff (`/code-review`, or read your own diff critically). Cheap; catches most regressions.

**Tier 2 — high-blast-radius changes (adversarial, regardless of diff size):** any change touching a class of
bug that has **no undo** gets a multi-agent *adversarial* review — independent skeptic agents that try to
break it — plus a targeted functional test where feasible. **For the Live Capture / phone↔Mac path
(`Capture/`, `Net/`), that functional test is `scripts/e2e-phone-mac.sh`** — the full round-trip E2E
(emulator ↔ real headless Mac; details in the Smoke-tests block below). This tier is triggered by edits to:
- `Capture/`, `Net/` (Live Capture durability, the phone↔Mac protocol, crash-recovery/manifest logic),
- file-writing tag/output code (`Tagging/MacOSTagger.swift`, PDF/image output, collection numbering that could **overwrite** files),
- batch/manifest persistence, or anything changing `@MainActor`/`Sendable`/actor isolation.

**Tier 3 — before every release (DMG + GitHub release; done sparingly):** run a **multi-agent adversarial
review of the whole accumulated diff since the last release** (the *find → refute* pattern: finders propose
defects, a second set of agents tries to refute each, only survivors are real), and a **live smoke test** if
the OCR/tagging/PDF path changed. Cut the release only after it comes back clean.

**The env-gated drivers are Debug-only (W40.a5).** Every `*TestDriver.swift`, `SegmentationProofDriver.swift`
and `*Contract.swift` is wrapped whole in `#if DEBUG`, as is their dispatch in `ContentView` and the stub branch of
`NetworkSession.activeTestTransport`; every driver script runs the Debug build. A new driver gets the same wrapper.
Check with `nm <Release binary> | swift demangle | grep -E 'TestDriver|Contract'`, which should print nothing.

**Smoke tests (the cheap regression gate).** The suite dispatcher and the app-local scripts make Tier-1 a
one-liner — run the relevant lane before pushing an OCR/pipeline change or as a sanity gate:
- **`ArchiveProcessor/test-smoke.sh`** — headless end-to-end OCR: reads the Gemini key from the Keychain
  (never printed/persisted), builds Debug, then drives the **real** Process-Files pipeline
  (OCR → segmentation → tagging → PDF) on exactly **2 tiny images** via `ProcessFilesTestDriver`
  (`PROCESSFILES_TESTMODE=1` + `ARCHIVEPROC_HEADLESS=1`), and asserts a `TEST_DONE` marker plus ≥1 output
  PDF. All I/O is isolated to a `mktemp -d` scratch (own IN/OUT dirs, deleted on exit) — it never writes
  `Test Files/` or a real corpus. Inputs come from `Test Files/` when present, else 2 synthetic text PNGs
  are generated (CoreGraphics/CoreText, headless). Spend is tiny (2 images × `gemini-2.5-flash-lite`, a
  few cents). A key-free run log persists under `.maintenance/test-results/` (gitignored) for FAIL triage.
- **`ArchiveReader/test-smoke.sh`** — Reader build + full unit-test suite (`xcodebuild test`, ~135 tests);
  no OCR/network/corpus.
- **`./test-smoke.sh archivecore|processor|reader|notes|all`** (Suite root; mirrors `launch.sh`) dispatches to
  the shared ArchiveCore package and all three apps. `archivecore` runs `swift test` in
  `packages/ArchiveCore`; default `all` runs it **first**, before Reader, Notes, and Processor, so a shared
  contract failure is reported before a dependent app build or paid OCR. `chmod +x`'d; the dispatcher calls
  `bash <script>` so it works even if the exec bit is lost. This is the deeper Tier-1 companion to the pre-existing
  `scripts/test-smoke.sh` (raw per-provider OCR calls) and `scripts/test-tier2.sh` (multi-case pipeline).

**Visual / render verification.** XCUITest reports only the accessibility tree, not pixels — it won't catch a
GUI that renders blank/wrong. Reader's headless render guards (`RenderProbe` / `DocumentRenderGuardTests`)
therefore still protect the **2-page PDF output** Processor writes (`PDFGenerator`), verifying the Reader-side
read of exactly what Processor produced. Processor now also has the `ArchiveProcessorUITests` UI target:
run `ops/gui/vm-gui-runner.sh processor xcuitest` for its $0, off-screen scratch checks and
`ops/gui/vm-gui-runner.sh processor sighted` to **read pixels**. The suite sets `ARCHIVEPROC_HEADLESS=1` and
guest `mktemp` IN/OUT paths, so it cannot use a key, CLI login, or a real corpus; it covers the Anthropic
key-wizard copy, multi-page-PDF auto-re-OCR UI, and Local Agent wizard/cost panes. See
[`../ops/gui/README.md`](../ops/gui/README.md) and `AGENTS.md` → *GUI verification*.

**Full phone↔Mac round-trip E2E — `scripts/e2e-phone-mac.sh`** (see `scripts/E2E-PHONE-MAC.md`). The only
test that exercises *both* real apps end to end: a real headless Mac session (`LIVECAPTURE_AUTOSTART`) paired
over LAN to the `ap_test36` emulator running the identical Android app, which "captures" known fixtures via
the **debug-only inject seam** (`files/test_inject.jpg`, stripped from release). The Mac OCRs with a real
key (`LIVECAPTURE_OCRKEY`), auto-skips tag cards (`LIVECAPTURE_AUTOSKIPTAGS`), auto-finalizes
(`LIVECAPTURE_AUTOFINALIZE`, **gated on `LIVECAPTURE_TESTOUT`** so it can never file into the real corpus)
and drops `DONE.txt`; then `assert_mac.py` checks each fixture's unique OCR token + year survived the whole
pipeline, and per-doc phone screencaps are checked. Deterministic + unattended (emulator only). Run:
`OCR_KEY=<key> caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh` (falls back to the Keychain key).
**Needs:** the Mac free + awake (headless, but a live app session — don't drive its GUI meanwhile), the
`ap_test36` emulator + android-36 image installed, `xcodegen` on PATH, and a Gemini key (env or Keychain);
spends ~a few cents. It's the Tier-2 functional gate for `Capture/`/`Net/` — **not** a per-commit/CI check
(use `test-smoke.sh` for that). It pairs over `10.0.2.2`, so it never touches USB: for the `adb reverse` tunnel
run `scripts/usb-reverse-probe.sh` (free, no key; real headless app + emulator; W40.d6).

**Cadence:** **push commits to `origin` frequently** — a clean build + Tier-1 self-review (and Tier-2 for
high-blast-radius diffs) is enough to push; don't hoard local commits. **Releases are the sparse milestone:**
build a DMG + tag a GitHub release only occasionally (a coherent, release-worthy batch), gated by the Tier-3
review above. In short: push often, release rarely.

**Always adversarially *verify* findings before acting on them.** With no human to sanity-check, a plausible-
but-wrong "fix" is its own risk: have a second agent try to *refute* each finding (default to "not a bug" when
uncertain) before you change code. The `Workflow` tool's find→verify pattern is the intended vehicle; a durable
example script lives at `.maintenance/` during active maintenance sessions.

---

### Unit tests (ProcessorCore) — W49.proc-unit-test-target

Owner, 2026-11-24 (Phase 3 pre-release hygiene): new non-UI tests stop adding to the inline `#if DEBUG` drivers
(about 40,700 lines, 35.6% of the app target when the item was filed). The pieces:
- **`ArchiveProcessor/ProcessorCore`** — a local Swift package of pure logic: values in, values out, with no AppKit,
  Keychain, network, file writes or app state. The app links it statically, as it does ArchiveCore and VisionOCRKit.
  Its types are `public`; the app may keep a `typealias` where existing code names the old nested type
  (`OCRProcessor.RotationVerdict`).
- **`ArchiveProcessorTests`** (`macOS/Tests/ArchiveProcessorTests`) — an XCTest bundle that depends on the package,
  **not on the app**, so it has no `TEST_HOST`: nothing launches, nothing draws, and the app's signing stays as
  *Releasing* describes (no debug dylib, no debug entitlement). An app-hosted bundle would need the Reader/Notes
  Debug entitlements; do not add one without revisiting W28.cert-fu2.
- **`ArchiveProcessorUnit` scheme** builds only the package and the bundle (seconds):
  `cd macOS && xcodegen generate && xcodebuild test -scheme ArchiveProcessorUnit -destination platform=macOS
  -only-testing:ArchiveProcessorTests -derivedDataPath ./build/DD`. The `ArchiveProcessor` scheme lists the bundle
  too. Health-gate step `processor-unit`.
- **Migration is lazy:** when a change touches a driver's pure section, move the logic into ProcessorCore and the
  checks into XCTest, leaving the driver only what needs the app (the gateway seam, the bundled model, the run's
  summary). First move: the rotation agreement rule (`RotationAgreement.verdict`, from `RotationRuleTestDriver`
  section 1). Logic that needs app types is not moved by dragging those types along; move it when it can stand alone.

## Releasing (macOS DMG + GitHub release)

Processor Release builds require Apple silicon and macOS 14 or later. On the build Mac, install
CMake and run `scripts/bootstrap-release-compression.sh` through the suite's heavy lock before building
Release. It builds arm64 and x86_64 slices of `jbig2` and `qpdf` for macOS 14 from the same pinned
sources, then combines the slices into universal helpers. Their third-party libraries are linked
statically for each architecture. jbig2 uses Leptonica and libpng for PNG inputs. qpdf uses native
crypto and libjpeg-turbo, with the portable JPEG implementation on x86_64 so the build needs no NASM.
The Xcode build phase checks the bootstrap recipe and both slices before bundling the helpers and
upstream notices. It signs the tools with the app's identity before Xcode signs the outer app.
Developer ID helpers use the hardened runtime and a secure timestamp. The release audit checks
dependencies and the macOS deployment target on both helper slices. The off-screen runner still
stages a portable Homebrew qpdf for Debug.

Versioning is by **git tag** (`vMAJOR.MINOR.PATCH`, e.g. `v3.8.1`) — the tag is the source of truth; `Info.plist` `CFBundleShortVersionString` is left at "1.0". Patch bump for internal-only changes (refactors), minor for user-facing features. Distribution is **owner-only** — signed with the suite's local **self-signed** cert
(`CODE_SIGN_IDENTITY: "Archive Suite Dev"`, not ad-hoc since 2026-08-07), still not notarized, so a fresh
macOS may need right-click→Open the first time. Rationale + setup: root [`CLAUDE.md`](../CLAUDE.md)
§*Conventions* and [`../ops/setup-signing-cert.sh`](../ops/setup-signing-cert.sh). Unlike Reader/Notes this
target **declares** no `get-task-allow` / `disable-library-validation`: its entitlements are xcodegen-generated
from `project.yml`'s `entitlements.properties`, which is not config-scoped, so adding them would ship the key
in every configuration. Xcode still injects `get-task-allow` into the Debug signature automatically. Processor
has no app-hosted XCTest target or SwiftUI previews, so W28.cert-fu2 sets `ENABLE_DEBUG_DYLIB: NO` in the
target's **Debug config** and never needs `disable-library-validation`. Release keeps its default executable
layout, hardened runtime, and strict library validation; its target config also sets
`CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`, because the signed-product audit caught Xcode injecting
`get-task-allow` into Release despite its absence from the map. The Release signature must contain neither
debug entitlement.

**GitHub CLI gotcha:** the real CLI is **`/opt/homebrew/bin/gh`** — call it by full path, because a shadowing Python tool named `gh` is first on `PATH` (bare `gh` fails with an argparse error). It is authenticated as `charlesapetersen` (`repo` scope), so `gh release create` can publish and upload assets.

Build → package → publish:
```bash
cd ArchiveProcessor && xcodegen generate
xcodebuild -scheme ArchiveProcessor -configuration Release -derivedDataPath ./build/rel build
APP="ArchiveProcessor/build/rel/Build/Products/Release/ArchiveProcessor.app"   # from repo root
STAGE=$(mktemp -d); cp -R "$APP" "$STAGE"/; ln -s /Applications "$STAGE/Applications"   # drag-install layout
hdiutil create -volname "Archive Processor <ver>" -srcfolder "$STAGE" -ov -format UDZO "/tmp/ArchiveProcessor-<ver>.dmg"
/opt/homebrew/bin/gh release create v<ver> "/tmp/ArchiveProcessor-<ver>.dmg" \
  --title "Archive Processor <ver>" --target main --notes "…"
```
The `.dmg` is a build artifact — never commit it (build under gitignored `build/` or `/tmp`).

## OCR, Live Capture and Releasing rules — full wording of the bullets compacted in CLAUDE.md (W40.token-fix, 2026-11-19)

The bullets below are verbatim as they stood in `CLAUDE.md` before the 2026-11-19 token pass shortened them; `CLAUDE.md` keeps every rule, this keeps the detail (price sources, method names, the fitted figures).

- **Built-in models** are the REFERENCE.md §LLM Provider & Model Selection lists (`Models/ProviderModels.swift`);
  don't silently add others to them. OpenRouter's are `OpenRouterRoute.catalog`, each pinned as benched (`provider.order`,
  `allow_fallbacks: false`, `max_price`): the open models at their `quantizations`, temp 0; and the measured Gemini, GPT
  and Claude Sonnet 5.5 models on their makers' own endpoints (`makerRoutes`, W41.app-openrouter-any and
  -claude; Claude's windows too, not the mix's), so one OpenRouter key reaches the recommended route. Claude 4.7+
  refuse a `budget_tokens` (`ThinkingLevel.anthropicThinkingFields`).
  Such a model stands for its maker's (`LLMModel.measuredModel`: figures, tokens, Gemini's refusals
  and their second reader), and a route-table row runs through it when the user has only an OpenRouter key
  (`Route.appRoute(keys:)`). Any other model (W41.app-openrouter-unmeasured): every image-reading model in OpenRouter's
  listing (`OCR/OpenRouterListing.swift`, `GET /models`, read with the prices) with token rates or an image or
  request charge, plus IDs typed in Manage custom models, appears after the pinned models, marked not measured.
  These are unpinned (`OpenRouterRoute.unpinned`): no provider order, OpenRouter's fallbacks on, and always
  `data_collection: "deny"`. Token-priced requests include `max_price` at the rate used in the estimate. Models
  with an image or request charge and typed IDs without usable rates show “price not estimated” and omit the ceiling.
  The benched routes stay pinned. An id neither offered nor typed gets no client.
  Their prices are OpenRouter's listing for the pinned upstream only (`OCR/OpenRouterPrices.swift`, read when the
  Settings note for an OpenRouter model shows or the main window opens with an OpenRouter key, at most daily), else the bench's (a maker's: its own price plus a tenth);
  `max_price` is the run's model's price, the one its estimate showed (`OpenRouterRoute.ceiling`). Segmentation's
  OpenRouter voter keeps the bench's.
- **Read-poorly flag** (`OCR/ReadQualityFlag.swift`): Apple Vision's reading whose character-weighted line confidence
  is under 0.9815 sets `OCRResult.readPoorly`; the run summary names the files and the history counts them. UI only,
  never written to a file; only under the default Vision settings it was fitted with; the summary's rebuilds pass it on. The cut is fitted in
  `segbench-results/post-read-flag.md`. Another reader's page (`OCR/ReadQualityDisagreement.swift`, set at the end of
  `performOCRCall`): Vision reads the same image and the page is flagged when the reader's text disagrees with it (1
  minus the bench's NES) past that reader's own cut, fitted by `post_read_flag.py` (`app_readers`, which also checks
  the Swift table); a route the bench has not read has no rule. The summary says per reader what its cut was measured
  on. Contract: `scripts/test-read-quality-flag.sh` (and section 4b of `scripts/test-local-models.sh`).
- **Drive relay** ([`ArchiveCapture/README-oauth.md`](ArchiveCapture/README-oauth.md)): ⚠️ the Android OAuth client
  ID is **NOT in git** (gitignored `ArchiveCapture/local.properties`, `driveOAuthClientId=…`; iOS: gitignored
  `ArchiveCaptureiOS/Config/DriveLocal.xcconfig`); the Android client ID is bound to package + signing SHA-1; an unconfigured build still compiles, LAN/USB
  unaffected; it needs **"Custom URI scheme" enabled**. Scope is `drive.file` (per file); Drive/ChatGPT tokens
  and the Mac's Drive client secret (`DriveClientSecret`) live in the Keychain (iOS: this device only); the phone has
  no secret. The ChatGPT plan route sends `store: false`, and only a completed response answers.
  **Mac and phone sign in to the same Google account**. A mid-session sign-in on the Mac starts the watcher
  and adds Cloud pairing to the current QR. The iPhone uses the relay only by an explicit Cloud choice; Wi-Fi never switches to Drive itself.
- **Finish-window rules**, each load-bearing (`KNOWN_ISSUES.md` §"REFERENCE: the shared Processing pane during a
  finish"): every Live retry is refused while `isFinalizing` **in `retryFailed` itself**, not only in the view
  (`W3.cap-r3-fu7`). `proceedToFinishIfReady` **holds** a finish while a per-item sheet is up (in `finishSession`
  it would discard it; `W3.cap-r3-fu9`), so sheet targets live on `LiveCaptureProcessor` — ⚠️ a view `@State`
  target compiles cleanly and silently disables the guard, untested. The finishing scrim freezes the pointer only;
  keyboard/VoiceOver rely on `.disabled` (`W3.cap-r3-fu10`). An emptied Captured pane still offers Finish and
  Clear while `hasUnfiledWork`; Finish is also `.disabled` on the narrower `canFinish`, and the two gates stay
  separate (`W3.cap-r3-fu12`). Failure taxonomy is label-only (Tier-2): `labelStagedRecord(...)` is the ONE
  labeller and never changes a finalize/deletion decision (that keys off `filedGroupIds` + `pagesComplete`).
**Phone↔Mac E2E** (`scripts/E2E-PHONE-MAC.md`): `OCR_KEY=<key> caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh`
(a few cents). Needs the Mac free + awake (don't drive its GUI meanwhile), the `ap_test36` emulator + android-36
image, `xcodegen` on PATH, a Gemini key. Auto-finalize is gated on `LIVECAPTURE_TESTOUT` so it can never file into
the real corpus; its inject seam (`files/test_inject.jpg`) is debug-only, stripped from release. The Tier-2 gate for `Capture/`/`Net/`, **not** per-commit. It pairs over `10.0.2.2` and never touches USB; for `adb reverse`:
`scripts/usb-reverse-probe.sh` (free).
- Signed with the self-signed **`CODE_SIGN_IDENTITY: "Archive Suite Dev"`** (not ad-hoc), not notarized. The
  target **declares no** `get-task-allow` / `disable-library-validation` (entitlements aren't config-scoped, so
  they'd ship everywhere); Debug sets `ENABLE_DEBUG_DYLIB: NO` (W28.cert-fu2; valid while there is no app-hosted XCTest
  target or SwiftUI previews); Release keeps hardened runtime + strict library validation and
  `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` (Xcode otherwise injects `get-task-allow` into Release). **⛔ The Release signature must contain
  neither debug entitlement.** Why: REFERENCE.md §Releasing.
- **Gateways and the Local Agent skip batch. Remote gateways support LLM rotation.** Local Agent (`OCR/LocalAgentClient.swift`): no shell,
  prompt on stdin not argv, absolute-path binary, per-call timeout, friendly errors (never raw stderr), **no key**,
  $0 for included subscription usage. Setup offers Claude Code, the Antigravity CLI and Codex CLI;
  `runAsync` signals exit via `terminationHandler` (`waitUntilExit()` on GCD missed exits) and kills its child on
  cancel. Precedence localAgent > gateway > direct; concurrency 1–2 + usage-window pacing; the header/history keep
  the model override or `CLI default` and never price the direct-provider fallback. At the plan's usage limit a
  page waits and reads on the plan again (`LocalAgentClient`; W41.app-claude-plan-reading and W49.proc-plan-read-meter).
  $0 harness: `scripts/localagent-fake-cli.sh`, `scripts/test-localagent.sh`, `[3.5]` in `scripts/test-smoke.sh`.
- **LAN security — accepted risk (owner, 2026-07-18):** plaintext HTTP + persistent bearer token; no TLS/AEAD, no
  companion changes, no packet-capture harness — **do not re-promote LANSEC-5/6/7 or the crypto redesign.** The acceptance rests on the shipped mitigations:
  high-entropy `lanToken` + failed-auth backoff (W16.lan2), header-first admission, connection/memory caps,
  `constantTimeEquals`, both receivers' `isSafeGroupId` path-traversal guard (`Net/CaptureValidation.swift`). On
  untrusted venue Wi-Fi use the USB cable (either phone) or Drive relay; LAN only on a trusted network. The Drive-relay
  code never authenticates the LAN server. Pairing is QR-only (a Bonjour-discovery check is moot). Record:
  `KNOWN_ISSUES.md` §"Live Capture LAN channel".
- Verifying a move-only refactor: run the move-proof (`git show --color-moved | grep …`) **tty-independently**
  (piped, it passes for any commit); census-diff private members for access-level changes (grep can't see
  `internal`); gate on a warnings delta (beware a cached "0 warnings"). `LiveCaptureTestDriver` does **not**
  exercise the batch GUI path (`startProcessing → review → performTaggingPhase → finalize`).
- **Institutional computing import** matches only on the image's SHA-256 with model and nonblank `cluster`
  recorded, never on filenames or institution (missing provenance matches nothing), rechecked at use time;
  Retry/Rotate always reads fresh; read-only on the bulk folder and inputs; direct non-batch path only (never gateway, Local Agent, Vision or
  pre-OCRed input); header labels sanitised (separator, one line); estimates still count every page. Contract:
  `scripts/test-institutional-compute-import.sh`.
- **A model on this Mac** always sends the stand-in bearer `local`, never a saved key; escalating its failed pages
  is off by default (it may have been chosen to keep pages on the Mac). Its measured limits are required
  (W41.mac-local-measure: 4,096-token cap, streamed repetition check + one re-read with a repetition penalty, 600 s
  → `length`, temp 0, one page at a time). Contract: `scripts/test-local-models.sh`.
- **Requirements:** Low/High thinking where supported; a cost estimate before processing, standard vs batch side
  by side, updated as files are added, **reflecting the batch discount** (batch total only with batch on, a direct provider and no pre-OCRed
  input; Vision / Local Agent / an unpriced gateway show a note, never a dollar figure); batch toggle; parallel workers. Input:
  drag-and-drop or open panel; JPEG, PNG, TIFF, HEIC, PDF (pre-OCRed input: PDFs only). Model defaults
  (REFERENCE.md) are item decisions (W41.app-ocr-default, W41.app-seg-default): don't change them silently. A
  live-key OCR smoke is the final OpenAI model-ID confirmation.
- **Typing a date (W40.processor-date-field):** each card has one Date field (`Views/TypedDateField.swift`, read by
  ArchiveCore `DateFieldEntry.archiveDate`, the suite's one date field), stored as the same Year/Month/Day strings
  (`Tagging/TypedDateTags.swift`); Sent with is folded below it. Unreadable text disables Save. Live Capture keeps a year and month.

## Bullets compacted in CLAUDE.md (doc-fix, 2026-11-25)

Verbatim as they stood in `CLAUDE.md` before the 2026-11-25 budget pass; `CLAUDE.md` keeps each rule, this keeps the detail.

- **Gateways and the Local Agent skip batch. Remote gateways support LLM rotation.** Local Agent (`OCR/LocalAgentClient.swift`): no shell,
  prompt on stdin not argv, absolute-path binary, per-call timeout, friendly errors (never raw stderr), **CLI-owned login**,
  with API charges reported for a key-backed Claude sign-in. Setup offers Claude Code, the Antigravity CLI and Codex CLI.
  `runAsync` signals exit via `terminationHandler` (`waitUntilExit()` on GCD missed exits) and kills
  its child on cancel. Precedence localAgent > gateway > direct; concurrency 1–2
  + usage-window pacing; the header/history keep the model override or `CLI default` and never price the
  direct-provider fallback. At 90% of the five-hour meter or at a hard usage limit, new Claude subscription reads wait
  for the reset and resume on the plan. $0 harness: `scripts/test-localagent.sh`.
- **Read-poorly flag** (`OCR/ReadQualityFlag.swift`, `ReadQualityDisagreement.swift`) is UI only, never written to a
  file. Vision's own reading: character-weighted line confidence under 0.9815, only under the default Vision settings it was fitted with.
  Another reader: its text disagrees with Vision's reading of the image past that reader's own cut (`post_read_flag.py`
  `app_readers`, which checks the Swift table); a route the bench has not read has no rule. The run summary names the
  files and what each cut was measured on, the history counts them, rebuilds pass it on. Contract:
  `scripts/test-read-quality-flag.sh` (and section 4b of `scripts/test-local-models.sh`).
- A move-only refactor: run the move-proof **tty-independently** (piped, it passes for any commit), census-diff
  private members, gate on a warnings delta (beware a cached "0 warnings"). `LiveCaptureTestDriver` does **not** exercise the batch GUI path.
- **Institutional computing import** matches only on the image's SHA-256 with model and nonblank `cluster`
  recorded (never filenames or institution; missing provenance matches nothing), rechecked at use; Retry/Rotate always
  reads fresh; read-only on the bulk folder and inputs; direct non-batch path only (never gateway, Local Agent,
  Vision or pre-OCRed input); header labels sanitised (separator, one line); estimates count every page.
  Contract: `scripts/test-institutional-compute-import.sh`.
- **Drive relay** ([`ArchiveCapture/README-oauth.md`](ArchiveCapture/README-oauth.md)): ⚠️ the Android OAuth client
  ID is **NOT in git** (gitignored `ArchiveCapture/local.properties`; iOS: gitignored
  `ArchiveCaptureiOS/Config/DriveLocal.xcconfig`); the Android ID is bound to package + signing SHA-1 and needs
  **"Custom URI scheme" enabled**; an unconfigured build still compiles, LAN/USB unaffected. Scope
  `drive.file`; Drive/ChatGPT tokens and the Mac's `DriveClientSecret` live in the Keychain (iOS: this device only);
  the phone has no secret. The ChatGPT plan route sends `store: false`; only a completed response answers.
  **Mac and phone sign in to the same Google account**. A mid-session sign-in on the Mac starts the watcher
  and adds Cloud pairing to the current QR. The iPhone uses the relay only by an explicit Cloud choice, never on its own.


## Rules compacted from ArchiveProcessor/CLAUDE.md (W40.token-fix, 2026-12-03)

- **Built-in models** are the REFERENCE.md §LLM Provider & Model Selection lists (`Models/ProviderModels.swift`);
  don't silently add others. OpenRouter's benched routes (`OpenRouterRoute.catalog`, makers' endpoints in
  `makerRoutes`) stay pinned as benched (`provider.order`, `allow_fallbacks: false`, open models at their
  `quantizations`, temp 0) and stand for their maker's model (`LLMModel.measuredModel`). Any other image model in the
  listing, or any id typed in Manage custom models, is unpinned (`OpenRouterRoute.unpinned`: no provider order,
  OpenRouter's fallbacks on), marked not measured, always `data_collection: "deny"`; a typed id
  with no listed price is `LLMModel.unpriced` (no estimate, no ceiling, the note says so); an id neither listed nor
  typed gets no client. `max_price` is the price the run's estimate showed (`OpenRouterRoute.ceiling`); segmentation's
  OpenRouter voter keeps the bench's prices. Claude 4.7+ refuse a `budget_tokens`. Price sources, key-only routing:
  REFERENCE.md §"OCR, Live Capture and Releasing rules — full wording".
- **LAN security — accepted risk (owner, 2026-07-18):** plaintext HTTP + persistent bearer token; no TLS/AEAD, no
  companion changes, no packet-capture harness — **do not re-promote LANSEC-5/6/7 or the crypto redesign.** It rests
  on the shipped mitigations, which stay: high-entropy `lanToken` + failed-auth backoff, header-first admission,
  connection/memory caps, `constantTimeEquals`, both receivers' `isSafeGroupId` path-traversal guard. Untrusted Wi-Fi: USB
  (either phone) or Drive relay; LAN only on a trusted network. The Drive-relay code never authenticates the LAN server. Pairing is QR-only. Record: `KNOWN_ISSUES.md` §"Live Capture LAN channel".
- **Finish-window rules**, each load-bearing (`KNOWN_ISSUES.md` §"REFERENCE: the shared Processing pane during a
  finish"): `retryFailed` itself refuses every Live retry while `isFinalizing`, not only the view. A finish is
  **held** (`proceedToFinishIfReady`) while a per-item sheet is up, so sheet targets live on `LiveCaptureProcessor` —
  ⚠️ a view `@State` target compiles and silently disables the guard, untested. The scrim freezes the pointer only;
  keyboard/VoiceOver rely on `.disabled`. An emptied Captured pane still offers Finish and Clear while
  `hasUnfiledWork`; Finish is also `.disabled` on the narrower `canFinish`; the two gates stay separate. Failure
  taxonomy is label-only (Tier-2): `labelStagedRecord(...)` is the ONE labeller and never changes a
  finalize/deletion decision (that keys off `filedGroupIds` + `pagesComplete`).
- `Tagging/` is Tier-2; `Segmentation/` is not (writes nothing). `WindowPrompts.swift` is verbatim from the bench
  (a test compares byte for byte). `enclosureOf` uses the OCR `[enclosure]` marker, never adjacency. `PlanUsage`
  reads its meter from the CLI stream; `PlanRunGate` pauses at a 90% five-hour meter; Claude/ChatGPT routes ask "key or
  plan" only when both exist. A segmentation gap no window answer covered is flagged at 0 (contract:
  `execution-plans/segmentation/04-options-build.md` Part 3 §2). Single sources: `DefaultsKeys` (defaults keys),
  `LLMModel.openaiModels` (OpenAI IDs/pricing); `NetworkSession` is the request choke point; `ImageEncoding` output
  is byte-identical across providers. `nonisolated(unsafe)` only for write-once statics. No Spotlight (W26.vocab).
- **Env-gated drivers are Debug-only (W40.a5):** every `*TestDriver.swift`, `SegmentationProofDriver.swift`,
  `*Contract.swift`, every other test-only file (`*Tests`, `*Test`, `*Fixture`, `*Probe`, `*LiveDriver`, or any file whose
  first line is `#if DEBUG`), their `ContentView` dispatch and `NetworkSession.activeTestTransport`'s stub branch sit whole in
  `#if DEBUG`, and a new driver too (`scripts/lint-release-drivers.sh` fails one without); scripts run Debug.
  `nm <Release binary> | swift demangle | grep -E 'TestDriver|Contract'` must print nothing.
- **New non-UI tests go in `ArchiveProcessorTests`, not a new driver:** pure logic moves to package `ProcessorCore`,
  run by `xcodebuild test -scheme ArchiveProcessorUnit -only-testing:ArchiveProcessorTests`; a driver moves when next
  touched. REFERENCE.md §"Unit tests (ProcessorCore)".
- **Releasing (macOS DMG + GitHub release):**
  - Releases ship in the combined Suite DMG, tagged `suite-vMAJOR.MINOR.PATCH` (root [`../CLAUDE.md`](../CLAUDE.md)
    §*Releasing*); the bare `vX.Y.Z` tags (to `v3.8.2`) are this app's pre-merge history. `CFBundleShortVersionString` stays "1.0".
    Owner-only distribution; bumps: REFERENCE.md §Releasing.
  - Signed with the self-signed **`CODE_SIGN_IDENTITY: "Archive Suite Dev"`** (not ad-hoc), not notarized. The
    target **declares no** `get-task-allow` / `disable-library-validation`; Debug sets `ENABLE_DEBUG_DYLIB: NO`
    (W28.cert-fu2; valid with no app-hosted tests or previews); Release keeps hardened runtime, strict library validation and
    `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`. **⛔ The Release signature must contain neither debug entitlement.**
    Why: REFERENCE.md §Releasing.
  - **Call `gh` by full path, `/opt/homebrew/bin/gh`** — a shadowing Python `gh` is first on `PATH`.
  - The release build + DMG + `gh release` commands are in REFERENCE.md §Releasing (a Tier-3, owner-gated step).
    The `.dmg` is a build artifact — never commit it (build under gitignored `build/` or `/tmp`).
