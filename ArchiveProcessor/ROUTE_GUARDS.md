# Route guards: what each `gatewayConfig == nil` / `localAgent == nil` / `isDirect` check does

Audit of W50.beta2-proc-r5-page-kind-subscription-gateway (2026-12-15), the "guard audit" left unfinished by
W50.beta2-proc-r5-local-pipeline-parity. It covers every such guard in `macOS/Sources/ArchiveProcessor` (OCR, Tagging,
Capture, Models, Net and Views, Settings included; test drivers and contracts excluded; about 110 sites). A guard
is **kept** when the feature is tied to one route (a paid API's batch endpoint, an OpenRouter key, Apple Vision's own
text, a model on this Mac) and the route that cannot do it says so; it is **fixed** when it silently left a route
without a feature the route can serve. Re-run the sweep with:

```
grep -rnE "(gatewayConfig|gateway|currentGateway) *(==|!=) *nil|(localAgent|currentLocalAgent) *(==|!=) *nil|isDirectOCR|\.direct\b" \
  macOS/Sources/ArchiveProcessor --include='*.swift'
```

## Fixed

| Guard | What dropped | Now |
|---|---|---|
| `OCRProcessor+OCR.swift` `performOCRCall`: `routed = localAgent == nil && (gatewayConfig == nil \|\| localRunModel != nil)` | The page-kind split on the Local Agent and on every gateway that is not a download | Local Agent pages read through the CLI with the page's model (`PageKindRouting.reader(… localAgent:)`); every gateway takes the split to a download on this Mac |
| `OCRProcessor+Pipeline.swift` plan freeze: `downloadedReaders = gatewayConfig?.managedOCR != nil && localAgent == nil` | The frozen plan was emptied for the same two routes | `(gatewayConfig != nil \|\| localAgent != nil) && !preOCRedInput` |
| `OCRView.swift` `pageKindsActive` / `pageKindLocalRun` | The file list never classified pages, and its menus never offered a reader, on those routes | `pageKindRoute` names the run's candidate (`.localAgent(tool)` or `.gateway`); `PageKindStore.candidates` offers the CLI maker's models, or this Mac's downloads |
| `SettingsProcessingTab`: toggle shown only `isDirect \|\| useAppleVision \|\| readsWithDownload`, with a line saying the split needs one of those | The setting was hidden on subscription and plain gateway | Always shown; its help says what each reader does; Claude Code and Codex say they have no handwriting pick |
| `OCRProcessor+MonthlySpend.swift` `reserveMonthlyImage` priced a plan entry with the API-key rules | A subscription page could be reserved against the monthly cash limit | A Local Agent run adds nothing (it is not API spend) |
| `OCRProcessor+OCR.swift` / `+Pipeline.swift` `splitLocalLane`: Vision only | A remote gateway's pages routed to a download would have run on the gateway's many workers, loading the model concurrently | One-worker lane for Vision runs and remote gateways (`splitsLocalLane`) |
| A page the routed reader failed | Left to OCR Failures although the run's own route had not tried it | Read once more by the run's own CLI or gateway; record reason `pick_failed` |
| `SettingsAdvancedTab` image correction | Switched on, silently skipped on a gateway or subscription run | A one-line note says it is not used on those routes (it stays excluded, below) |

## Kept, by design (each with the reason the route cannot or should not do it)

| Where | Guard | Why it stays |
|---|---|---|
| `Pipeline` `isDirectOCR`, `useBatch`; `OCRView.isDirectOCR`, `effectiveBatchMode`; `ProcessingHistory.reserveNewspaperBatch`; `CostEstimator` batch rows; `SettingsProcessingTab` "Not used: no batch discount" | Paid batch is a provider endpoint | Neither a CLI nor a gateway has a batch API; the Settings text says so |
| `makePostCorrection`, `performOCRCall` `postCorrection` | Image correction | Sends the page and its text to OpenRouter on the user's OpenRouter key. A subscription or gateway run chose to keep pages on that route; Advanced now says so |
| `institutionalComputeImport` (`performOCRCall`, `Pipeline`) | Imported cluster text | Direct API runs only; the import replaces a paid read |
| `OCRCascade.resolve` and refusal fallback for `localAgent == nil, gatewayConfig == nil` | A second paid reader after a failure or a Gemini refusal | The CLI and the gateway are the user's single route; a download may opt in (`localEscalates`) |
| `Pipeline` OpenRouter-only guards (resume, unavailable-model checks, data policy) | OpenRouter model ids and data policy | Concern OpenRouter model ids; no other route reaches them |
| `LLMRotationDetector` (`hasRoute`, `callsGateway`, `usesLocalAgent: false`) | LLM rotation vote | No comparative-rotation request exists for a CLI; a remote gateway uses the measured route, a download uses Vision and LCNet. Rotation Review now starts upright anyway (W50.beta2-proc-r5-rotation-and-review-keys) |
| `DateRoute.measuredRoute`, `ItemFieldExtractor.route`, `EntityExtractor.family` | Image date pass and item fields | Measured on the remote gateway route and on this Mac's models; a CLI has the Mac route when enabled. The cost estimate and the sidecar name the route |
| `VisionPhotoRetry.supports`, `dateLocalImage` (`provider == .appleVision && gateway == nil …`) | Vision-first photo re-read, local date search | Defined on Apple Vision's own text; no other route has the signal |
| `visionReaders`, `prepareLocalRotations`, `groupedByLocalReader` (`managedOCR`) | Loading each download once, orientation prep | Properties of an app-managed worker in a Process Files batch; a remote gateway has no model to load. In Live Capture (`W49.proc-s304-verify`), photos stream in one at a time while shooting so there is no batch to pre-pass or group: `performOCRCall` still rotates each local-model photo upright on the fly (`detectRotation` + `writeUprightCopy`) before reading it, and `LiveCaptureProcessor.ocrTask` now shares the managed local fallback cascade (`OCRLocalFallback` / `OCRRetryBackend.localFallbackOrder`) |
| `LiveCaptureProcessor.ocrTask` (`readers: .empty`, no `BoxFolderDetector`, no `StageMetrics`) | Per-kind reader routing, Core ML container router, batch stage metrics | Kept Process Files-only (`W49.proc-s304-verify`): (1) per-kind routing relies on `OCRView+PageKind` pre-run classification, user per-file overrides and `groupedByLocalReader` batching — switching 6–8 GB local models page-by-page on an ungrouped live capture stream would thrash model loads; (2) the phone companion already marks every Box and Folder photo explicitly at capture time (and Live Capture batches Gemma label reads to Finish); (3) `StageMetrics` measures sequential batch stages, not an asynchronous capture stream |
| `PostOCRFinalizer` `runConfig.gateway.isLocalModel` | Local container-label detection and collection-name prefetch | Needs the Mac's label reader; other routes read labels through their own pass (`ContainerLabelCapture`, `LiveCaptureProcessor`) |
| `ChatGPTAuth`, `GeneralInterviewView`, `ProcessorUITestConfiguration` (`.direct`) | Names, not route checks | Not guards |
| Resume validators (`pendingRunSnapshotIsValid`, `MixedPDFRecovery`) `gatewayConfig == nil \|\| localAgent == nil` | A journal naming both routes | Rejects a corrupt record; Settings makes the two exclusive |

## Still open (named, not guessed)

- A photo that failed page OCR is not offered to the Box & Folder detector's Gemma stage
  (`W50.beta2-proc-r5-fast-box-folder-detector`, "Not done"). The detector and the stage are on this Mac and are not a route
  guard, so this audit does not change them.
- The page plan hands the Antigravity CLI (`agy`, which replaced the Gemini CLI on 2026-12-16) no model ids: its own names
  (`gemini-4-hydrogen-low`) are not the app's API ids, so its pages stay on its model (W50.beta2-proc-gemini-agy-route).
