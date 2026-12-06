import SwiftUI
import ArchiveCoreUI
import ArchiveCore
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ProcessorCore

/// Receiving end of Live Capture: advertises the Mac, shows a pairing QR for the phone, and
/// displays photos streaming in — grouped exactly as marked on the phone. "Process" stages the
/// ordered, pre-grouped photos into the main Files view for the normal OCR run.
struct LiveCaptureView: View {
    @ObservedObject var session: CaptureSession
    @ObservedObject var processor: OCRProcessor
    @ObservedObject var liveProc: LiveCaptureProcessor
    @State private var selectedGroupID: String?
    @State private var capturePreview: URL?
    @State private var captureQuery = ""
    @State private var showsCaptureFilter = false
    @State private var captureFilterFocused = false
    @FocusState private var capturedGroupsFocused: Bool
    /// Switch the app back to the Files tab after staging captured photos for processing.
    var onProcess: () -> Void

    /// Saved choice, shared with Settings › Capture. The receiver reads it when it takes the session snapshot.
    @AppStorage(DefaultsKeys.liveProcessingMode) private var preferredMode: LiveProcessingMode = .stage
    /// Whether THIS session streams live: its own mode once it has one, the Settings choice only while it is
    /// undecided (W40.fix-processor-live-settings-per-run — a Settings change reaches the next session, not
    /// the running one, so the pane must not switch under it).
    private var sessionIsLive: Bool {
        session.processingMode == .undecided
            ? preferredMode == .live
            : session.processingMode == .live
    }
    /// Where finalized live collections are written (shared with Process Files). Empty → Downloads.
    @AppStorage(DefaultsKeys.outputDirectory) private var outputDirPath: String = ""
    // A1 — shared Processing-list state: which segment is expanded.
    @State private var expandedSegmentID: String?
    @State private var confirmingEmptyPaneClear = false
    @State private var driveConfigured = false
    @State private var showConnectionHelp = false
    /// The control panel's width with its padding, so the finishing card centres on the capture pane rather than
    /// the window: centred on the window it straddled the divider and cut the start off the pane's hint
    /// (W40.fix-processor-visual-polish).
    @State private var controlPanelWidth: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    // W3.cap-r3-fu9 — the two per-item action sheets' targets are NOT `@State` here: they live on
    // `liveProc`, because the finish flow has to be able to see that one of them is up before it raises the
    // rotation review over it. The rationale (and the three ways SwiftUI could mishandle the concurrent
    // presentation) is at `LiveCaptureProcessor.rotationRetryTarget`. Keeping no view-local copy is the point
    // — it makes the wiring compile-enforced instead of something a later edit can quietly bypass.

    var body: some View {
        HSplitView {
            controlPanel
                .frame(minWidth: 300, maxWidth: 360)
                .padding()
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { controlPanelWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, width in controlPanelWidth = width }
                })
            capturePanel
                .padding()
        }
        // After rotation review, changed segments' PDFs regenerate before the collection-naming sheet
        // appears — `isFinalizing` is true but no sheet is up, which used to look hung. Surface a throbber
        // so the operator sees work is still happening. (During the finalize move itself the sheet is up
        // with its own spinner, so this stays gated off then.)
        //
        // W3.cap-r3-fu10 — THIS SCRIM IS MEANT TO BLOCK INPUT. It shipped without saying so: `Color` is
        // hit-testable and there was no `.allowsHitTesting(false)`, so it blocked as a side effect and the
        // next reader could not tell an omission from a choice. The item asked for the INTENT to be decided
        // and written down, so read the next paragraph as a decision (normative) and the one after it as the
        // limits of what has actually been observed.
        //
        // DECIDED: frozen, not live, on three grounds. (1) This overlay stands in for the sheet that is not
        // up yet — the comment above says so — and a sheet is modal, so freezing is what makes the whole
        // `isFinalizing` window behave uniformly instead of splitting into a modal half and a live half.
        // (2) Every MUTATING affordance under it is a hazard in this window: retry re-buys the OCR
        // (`W3.cap-r3-fu7`), Clear Trashes the sources the detached write is still reading
        // (`W3.cap-r3-fu11`), removing a photo strands a placeholder page (`W3.cap-r3-fu3`), and Finish is
        // already `.disabled`. Three of those four now ALSO refuse at the model layer — `retryFailed`,
        // `clearSession` and `finalize` — which is what the scrim being pointer-only makes necessary rather
        // than redundant; `removePhoto` (`W3.cap-r3-fu3`) is the one still relying on this overlay alone. ⚠️ Not "nothing under it is worth reaching", which an earlier draft claimed
        // and the adversarial pass refuted: `SegmentItem.actions(for:finalizing:)` deliberately KEEPS
        // `.viewText`/`.revealFiles` while finalizing, and driver check 7 asserts it, so freezing takes two
        // read-only affordances with it. That is accepted collateral, not an oversight — the window is short,
        // the actions lose nothing by waiting, and passing clicks through to reach them would re-expose all
        // four hazards above. It does mean check 7's preservation is, for the pointer, a statement about
        // after the window rather than during it. (3) It is not a lock-out: the mode Picker is a sibling in
        // `ContentView.mainContent`'s VStack — outside this view, so outside the frame this overlay is sized
        // to, and `.ignoresSafeArea()` reclaims safe-area INSETS rather than a sibling's layout space. So the
        // operator can still leave the tab.
        //
        // The overlay is still a pointer barrier, but a scrim alone does not constrain focus or accessibility.
        // A presented sheet floats ABOVE
        // the overlay — the predicate does not mention `rotationRetryTarget`, so the rotation sheet is up with the
        // scrim uselessly behind it. Keyboard focus and accessibility activation similarly bypass hit testing.
        // `W3.cap-r3-fu10-fu1` therefore disables the real split panel for this same narrow window, preserving
        // the overlay above it. The VM test proves the throbber renders while the underlying Start control is
        // visible but accessibility-disabled; that is the shared SwiftUI predicate for keyboard and AX
        // activation, not merely a pointer inference. The model-layer guards remain the durable backstop.
        .disabled(liveProc.isFinishingScrimUp)
        .overlay {
            if liveProc.isFinishingScrimUp {
                ZStack(alignment: .top) {
                    // 0.2 black barely showed on the dark appearance's dark grey; 0.45 reads as dimmed there.
                    Color.black.opacity(colorScheme == .dark ? 0.45 : 0.2).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        Text("Finishing — processing segments…").font(.callout).foregroundStyle(.primary)
                            // The VM UI test waits on this, then confirms the underlying Start control remains
                            // visible but accessibility-disabled. It is the rendered counterpart of
                            // `LiveCaptureProcessor.isFinishingScrimUp`.
                            .accessibilityIdentifier("live.finishing-throbber")
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    // In the capture pane (the leading padding moves its centre past the control panel and
                    // the divider), below the pane's header and above its centred empty-state hint.
                    .padding(.top, 110)
                    .padding(.leading, controlPanelWidth + 1)
                }
                // The decision, in code rather than only in the comment: the whole overlay is one hit target.
                // Same shape the app already uses to absorb clicks deliberately
                // (`ManualSegmentTagView.swift:307`), minus its tap handler — there is nothing here to
                // dismiss. ⚠️ The `.frame` is load-bearing, not decoration. A first draft claimed
                // `.contentShape` alone would survive someone later removing the `Color`; it would not — the
                // `Color` is the only greedy view in this ZStack, so without it the stack collapses to the
                // padded throbber card and the hit target would shrink to that card. Pinning the frame open
                // is what makes the claim true, so the blocking now survives both restyling AND removal.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
        }
        .onAppear {
            SystemTagsProvider.shared.warmUp()   // prime subject autocomplete
            refreshDriveCredentials()
            // W40.fix-processor-pending-invisible-after-relaunch: a session restored at launch shows its
            // staged rows (a failed document with its Retry) as soon as this pane appears, not only after
            // Start or the first page from the phone. A no-op unless every restored page is already staged
            // or filed, so it never starts an OCR call by itself (`CaptureSession.resumeRecoveredSessionIfNeeded`).
            session.resumeRecoveredSessionIfNeeded()
            if ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1", !session.serverRunning {
                session.start()
            }
        }
        .onDisappear { /* keep the session/server running across tab switches */ }
        .onReceive(NotificationCenter.default.publisher(for: .driveCredentialsChanged)) { _ in
            refreshDriveCredentials()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshDriveCredentials()
        }
        // Auto-advancing tag card: pops up for each completed document segment as it arrives, and for each box or
        // folder marker once its label is read, then advances to the next.
        .sheet(item: Binding(
            get: { session.pendingTagGroup },
            // Dismissal is not a semantic action. Only the card's explicit Apply or Skip buttons may
            // resolve the group; treating Escape/click-outside as Skip silently discards typed metadata.
            set: { _ in }
        )) { group in
            Group {
                if let type = group.type.itemType {
                    // W47.ct-processor-capture — a box or folder label's read, for correction.
                    ContainerLabelCard(group: group, type: type, session: session)
                } else {
                    SegmentTagCard(group: group, session: session)
                }
            }
            // W40.live-capture-queued-card-fix (S-076): when a card is saved while the next is queued, the sheet
            // stays up and SwiftUI would update the card in place, keeping the previous group's `@State` fields
            // (set in `onAppear`) for Save to write onto the new segment. Keying by the group gives each card
            // fresh state and a fresh `onAppear`.
            .id(group.id)
            .safeAreaInset(edge: .top) { LiveTrainingNotice(liveProc: liveProc) }
            .interactiveDismissDisabled(true)
        }
        .sheet(isPresented: $liveProc.showFinalizeSheet) {
            CollectionFinalizeSheet(liveProc: liveProc)
        }
        .sheet(isPresented: $liveProc.showRotationReview) {
            LiveRotationReviewSheet(liveProc: liveProc)
        }
        // Per-item rotate-and-re-run keeps the session's locked backend and changes only rotation.
        .sheet(item: $liveProc.rotationRetryTarget) { target in
            RotationRetrySheet(
                title: "Rotate & re-run",
                subtitle: "Re-run OCR for this segment; its old staged output is replaced.",
                backendDescription: session.config?.retryBackendDescription ?? "this session's backend",
                initialRotation: 0,
                onApply: { rotation in
                    liveProc.retryFailed(groupIds: [target.groupId], rotation: rotation)
                    liveProc.rotationRetryTarget = nil
                },
                onCancel: { liveProc.rotationRetryTarget = nil })
        }
        // Per-item "view text": the retained OCR text + any error reason.
        .sheet(item: $liveProc.textViewerTarget) { target in
            SegmentTextViewerSheet(
                text: liveProc.retainedText(for: target.id),
                errorMessage: liveProc.statuses.first(where: { $0.id == target.id })?.errorMessage,
                onDismiss: { liveProc.textViewerTarget = nil })
        }
    }

    private func refreshDriveCredentials() {
        driveConfigured = !KeychainHelper.isHeadlessTestMode
            && KeychainHelper.exists(account: DriveAuth.refreshTokenAccount)
    }

    // MARK: A1 — shared Processing list (per-item actions)

    private func performSegmentAction(_ action: ItemAction, on id: String) {
        switch action {
        case .retry:
            liveProc.retryFailed(groupIds: [id])
        case .changeRotation:
            liveProc.rotationRetryTarget = .init(groupId: id)
        case .viewText:
            liveProc.textViewerTarget = .init(id: id)
        case .revealFiles:
            let urls = liveProc.stagedURLs(for: id)
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            else { session.revealBackupFolder() }
        case .reclassify:
            break   // not offered by SegmentItem (reclassify is Files-only)
        }
    }

    // MARK: Left — capture mode, connection and pairing

    private var captureModeBox: some View {
        let modeLocked = session.processingMode != .undecided
        let pickerTitle = modeLocked ? "Next session" : "When capturing"
        let explanation = sessionIsLive ? "Reads and tags photos as you shoot."
                                        : "Photos wait here until you send them to Process Files."
        return GroupBox("Capture mode") {
            VStack(alignment: .leading, spacing: 6) {
                if modeLocked {
                    Text("This session: \(sessionIsLive ? LiveProcessingMode.live.title : LiveProcessingMode.stage.title)")
                        .font(.callout.weight(.medium))
                        .accessibilityIdentifier("live.active-mode")
                    Text(explanation).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker(pickerTitle, selection: $preferredMode) {
                    ForEach(LiveProcessingMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel(pickerTitle)
                .accessibilityIdentifier("live.mode-picker")
                if !modeLocked {
                    Text(explanation).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private var controlPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Live Capture")
                        .font(.title).fontWeight(.bold)
                    Spacer()
                    // Obvious one-click access to the durable backup folder: every photo the phone sends
                    // is kept there until the run's output is fully written, so the operator can recover
                    // and copy the originals in Finder if anything goes wrong (even if the app can't relaunch).
                    Button {
                        session.revealBackupFolder()
                    } label: {
                        Label("Backup Folder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .help("Open the Live Capture backup folder in Finder (~/Pictures/Archive Processor Live Capture). Every photo received from the phone is stored there until this run's output is fully written — so you can recover and copy the originals if anything fails.")
                }

                captureModeBox

                if session.config?.keepPreservationCopies ?? SettingsLayerStore.shared.keepsPreservationCopies,
                   !session.photos.isEmpty {
                    let sizes = session.photos.compactMap { $0.preservationFingerprint?.byteCount }
                    let bytes = sizes.reduce(0, +)
                    let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                    Text(sizes.count == session.photos.count
                         ? "Preservation originals received · \(size)"
                         : "Preservation originals with known sizes · \(size)")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("\(bytes.formatted()) bytes of received originals with known sizes.")
                }

                LiveTrainingNotice(liveProc: liveProc)

                GroupBox("Connection") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            let running = session.receiverActive
                            Circle().fill(running ? .green : .secondary).frame(width: 8, height: 8)
                            Text(running ? "Active" : "Stopped").font(.callout).fontWeight(.medium)
                            Spacer()
                            if running {
                                Button("Stop") { session.stop() }
                            } else {
                                Button("Start") { session.start() }
                                    .prominentButtonStyle()
                                    .accessibilityIdentifier("live.start")
                            }
                        }
                        // DUAL receiver status: the Mac always listens on the LAN AND (when signed into Drive)
                        // watches Google Drive — both run at once, so a single QR serves any phone transport.
                        if session.receiverActive {
                            // PHONE connection (B4-ii): split "a phone is actively here" (green · derived from
                            // the /phone/status heartbeat + recent ingest via `phoneConnected`) from mere
                            // "receiver listening" below — so a stale green receiver dot never reads as "still
                            // paired" after the phone re-pairs or walks away.
                            HStack(spacing: 6) {
                                Circle().fill(session.phoneConnected ? .green : .secondary).frame(width: 6, height: 6)
                                Image(systemName: "iphone").font(.caption2).foregroundStyle(.secondary)
                                Text(session.phoneConnected
                                     ? (session.connectedDeviceName.map { "Connected · \($0)" } ?? "Connected")
                                     : "No phone connected")
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                            }
                            HStack(spacing: 6) {
                                Circle().fill(session.serverRunning ? .green : .secondary).frame(width: 6, height: 6)
                                Image(systemName: "wifi").font(.caption2).foregroundStyle(.secondary)
                                Text(session.serverRunning ? "Listening (Wi-Fi / USB)" : "LAN off").font(.caption)
                            }
                            if session.serverRunning, let cable = Self.cableLine(session.cableStatus) {
                                HStack(spacing: 6) {
                                    Circle().fill(session.cableStatus == .connected ? .green : .secondary)
                                        .frame(width: 6, height: 6)
                                    Image(systemName: "cable.connector").font(.caption2).foregroundStyle(.secondary)
                                    Text(cable).font(.caption)
                                }
                            }
                            if session.driveWatching || session.cloudRelayStarted || driveConfigured {
                                HStack(spacing: 6) {
                                    Circle().fill(session.driveWatching ? .green : .secondary).frame(width: 6, height: 6)
                                    Image(systemName: "cloud").font(.caption2).foregroundStyle(.secondary)
                                    Text(session.driveWatching ? "Watching Drive"
                                         : (session.cloudRelayStarted ? "Drive starting…" : "Drive off — check Settings › Capture"))
                                        .font(.caption)
                                }
                            }
                        }
                        Text(session.statusMessage)
                            .font(.caption).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        PlanPauseCaption()
                    }
                    .padding(6)
                }

                if let notice = liveProc.stagingRecoveryNotice {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .background(.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("live.staging-recovery-notice")
                }

                // B2: the Processing status/segment list lives in its own view that OWNS the observation of
                // `liveProc` (and `session`). When a segment's OCR/tag phase changes while the per-segment
                // tag card sheet is up, SwiftUI invalidates THIS child directly (it subscribed to liveProc),
                // so "N/M segments processed" and the per-row "OCR…/Tagging…/Staged" stay live behind the
                // modal instead of freezing until the sheet is dismissed.
                if sessionIsLive, session.config != nil || !liveProc.statuses.isEmpty {
                    LiveProcessingBox(
                        liveProc: liveProc,
                        session: session,
                        expandedSegmentID: $expandedSegmentID,
                        onAction: performSegmentAction)
                        .disabled(liveProc.stagingRecoveryBlocked)
                }

                // Same setting as the Process Files output folder (DefaultsKeys.outputDirectory, one source
                // of truth for both panes). Shown only in "Process live" mode — hidden in "Stage for later"
                // so no disabled control clutters the sidebar (W52.ux-processor-calm).
                if sessionIsLive {
                    GroupBox {
                        HStack(spacing: 8) {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(outputDirPath.isEmpty ? "Downloads (default)" : URL(fileURLWithPath: outputDirPath).lastPathComponent)
                                .font(.callout).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Choose…") { chooseOutputFolder() }.font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(6)
                    } label: {
                        HStack(spacing: 6) {
                            Text("Output folder")
                            HelpButton(text: "Where finalized Process live collections are written. This is the same setting as the Process Files output folder and defaults to your Downloads folder if unset.")
                        }
                    }
                    .accessibilityIdentifier("live.outputFolder")
                }

                if session.serverRunning, session.paired {
                    GroupBox("Phone") {
                        HStack(spacing: 6) {
                            // Green only while the phone is actually being heard from (`phoneConnected`); a
                            // paired-but-quiet phone reads "Paired (idle)" rather than a misleading green.
                            Image(systemName: "iphone.gen3").foregroundStyle(session.phoneConnected ? .green : .secondary)
                            Text(session.phoneConnected
                                 ? (session.connectedDeviceName.map { "Connected · \($0)" } ?? "Connected")
                                 : (session.connectedDeviceName.map { "Paired (idle) · \($0)" } ?? "Paired (idle)"))
                                .font(.callout)
                            Spacer()
                            Button("Show QR") { session.unpairDisplay() }.font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(6)
                    }
                } else if session.serverRunning, let payload = pairingPayload {
                    GroupBox("Pair the phone") {
                        VStack(spacing: 8) {
                            if let qr = Self.qrImage(from: payload) {
                                Image(nsImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 200, height: 200)
                            }
                            Text(session.cloudRelayStarted
                                 ? "Scan in Archive Capture to pair over USB, Wi-Fi, or Cloud (Google Drive)."
                                 : "Scan in Archive Capture to pair over USB or Wi-Fi.")
                                .font(.caption).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            let ips = Self.allIPv4Candidates()
                            if let ip = Self.primaryIPv4() ?? ips.first {
                                Text("\(ip):\(session.listenPort)")
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            } else {
                                Text(session.cloudRelayStarted
                                     ? "No network address. Pair over USB or Cloud."
                                     : "No network address. Pair over USB.")
                                    .font(.caption).foregroundStyle(.primary)
                            }
                            if let cable = Self.cableLine(session.cableStatus) {
                                Text(cable).font(.caption).foregroundStyle(.primary)
                            }
                            // When signed into Drive, the same QR also carries the relay code (additive `relay`
                            // key); a phone that picks Cloud reads it. Shown so it can be typed for manual entry.
                            if session.cloudRelayStarted {
                                Text("Cloud relay code: \(session.token)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.primary).textSelection(.enabled)
                            }
                            let others = ips.filter { $0 != (Self.primaryIPv4() ?? ips.first) }
                            DisclosureGroup("Having trouble connecting?", isExpanded: $showConnectionHelp) {
                                VStack(alignment: .leading, spacing: 6) {
                                    if !others.isEmpty {
                                        Text("Alternate addresses: " + others.joined(separator: ", "))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                    Text("Public, guest, or hotel Wi-Fi often blocks device-to-device connections. Fixes: connect with a **USB cable**, or turn on a **personal hotspot** and join both devices to it.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 2)
                            }
                            .font(.caption)
                            .accessibilityIdentifier("live.connectionHelp")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(6)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    /// ONE combined pairing payload encoded in the QR: `{host, port, token, name}` PLUS an OPTIONAL `relay`
    /// token (emitted only while the Mac is signed into the Drive relay). The extra key is ADDITIVE — an
    /// older companion that ignores it still pairs over LAN byte-for-byte (when not signed in the payload is
    /// exactly the original four keys); a current companion reads `relay` and can upload via Drive if the
    /// operator picks Cloud. W16.lan2 split the two credentials: `token` is the high-entropy LAN/USB bearer
    /// (`CaptureServer`), while `relay` stays the SPEC-pinned 6-char Drive-relay code (the value
    /// `DriveObjectStore` stamps as `appProperties.relayToken`). Both are opaque to the companions, so the
    /// only migration cost of the LAN split is one QR re-scan per phone.
    ///
    /// S-037 (W40.i-usb-mac): the QR is shown whenever the server listens. Cable pairing needs no Wi-Fi
    /// address, so with no en0/en1 address `host` falls back to another non-loopback IPv4 (a hotspot or USB
    /// Ethernet), and with none at all it is empty: valid for the cable and Cloud, refused for Wi-Fi.
    private var pairingPayload: String? {
        guard session.serverRunning else { return nil }
        var dict: [String: Any] = [
            "host": Self.pairingHost(primary: Self.primaryIPv4(), candidates: Self.pairableFallbackIPv4()),
            "port": Int(session.listenPort),
            "token": session.lanToken,
            "name": Host.current().localizedName ?? "Mac"
        ]
        if session.cloudRelayStarted { dict["relay"] = session.token }   // optional Cloud path (additive key)
        return (try? JSONSerialization.data(withJSONObject: dict)).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: Right — live grouped photos

    /// W3.cap-r3-fu9-fu1 — the pending-Finish row: the throbber, the message saying what the finish is
    /// waiting for, and the operator's way OUT of the wait.
    ///
    /// Extracted because it has TWO renderers with different surroundings — beside the Finish button in the
    /// normal header, and alone when the Captured pane has been emptied out from under an armed finish (see
    /// that call site for why the second one exists). A copy-paste would let the escape drift out of one of
    /// them, which is the shape of the bug this item is fixing in the first place.
    ///
    /// ⚠️ WHICH HOLDS THE BUTTON ACTUALLY RESCUES, stated because the obvious reading is wrong. A finish can
    /// be held by four things — an outstanding Mac tag card, in-flight OCR, the phone still draining, or
    /// (since `W3.cap-r3-fu9`) a per-item sheet — and this button serves only the middle two, plus the
    /// ≤1.5 s `perItemSheetGrace` tail. The other two hold the finish by putting a `.sheet` over this whole
    /// panel, so the button is behind it and cannot be pressed; for those, dismissing the sheet IS the exit
    /// (the tag card's Apply/Skip, the per-item sheet's own Cancel), and Clear was never reachable in that
    /// state either. Do not "fix" that by adding a `.disabled` or a second button here — covering the tag
    /// card would mean an affordance inside `SegmentTagCard` itself, which is a different item.
    ///
    /// Before this row had a Cancel at all, the only way out of the wait was **Clear**, which Trashes every
    /// source photo of the session; re-tapping Finish is not one either (`requestFinish` just re-arms). See
    /// `LiveCaptureProcessor.cancelPendingFinish` for exactly what cancelling does and does not undo — it
    /// un-arms the wait, and nothing else: no OCR cancelled, no staged output dropped, no file touched.
    ///
    /// NOT given a `.disabled(liveProc.isFinalizing)` like Clear and Finish, and that is a decision rather
    /// than an oversight: `pendingFinish` cannot be true alongside `isFinalizing` — `requestFinish` is the
    /// only writer that raises it and it guards `!isFinalizing`, while both `isFinalizing = true` sites are
    /// reached only with one of the finish flow's own modals already up. So this row never draws during a
    /// regeneration, and the modifier would be dead code asserting a reachability that does not exist.
    @ViewBuilder private var pendingFinishRow: some View {
        ProgressView().controlSize(.small)
        if session.relayPhonePendingCount > 0 || liveProc.finishWaitingForRelayScan {
            VStack(alignment: .leading, spacing: 2) {
                if session.relayPhonePendingCount > 0 {
                    Text("Waiting for the phone to send \(session.relayPhonePendingCount) more photo(s).")
                } else if let message = liveProc.finishRelayScanMessage {
                    Text(message)
                }
                Text("If this continues, cancel Finish, check Drive sign-in, then restart the connection and try Finish again.")
            }
            .font(.caption).foregroundStyle(.primary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live.finish-relay-wait")
        } else if session.phonePendingActive {
            Text("Finishing — the phone still has \(session.phonePendingCount) photo(s) to send. Waiting for them to arrive…")
                .font(.caption).foregroundStyle(.primary)
        } else if liveProc.processingCount > 0 {
            Text("Finishing when processing completes (\(liveProc.processingCount) left). Keep shooting to add another segment; tap Finish again to include one you didn't tag.")
                .font(.caption).foregroundStyle(.primary)
        } else {
            Text("Finishing…").font(.caption).foregroundStyle(.primary)
        }
        Button("Cancel finish") { liveProc.cancelPendingFinish() }
            .accessibilityIdentifier("live.cancel-finish")
            .help("Stop waiting to finish. Nothing captured or processed is lost — the session stays open.")
    }

    /// Clear resets BOTH panes as one (B1): `CaptureSession.clear()` empties the Captured pane (received
    /// photos → Trash, recoverable) and the processing-side reset drops the Processing pane's in-memory
    /// segment/staged state (also cancels any pending Finish + summary). No on-disk deletion beyond what
    /// `session.clear()` already does; staged `_processed` output stays recoverable in the backup folder
    /// (Recovery Core Directive intact).
    ///
    /// W3.cap-r3-fu11 — the two halves are ONE model call now, and it refuses while a finish is regenerating.
    /// This used to read `session.clear(); liveProc.clearSessionState()`, which is a pair a refusal could
    /// split — and the split is worse than either half: the sources go to the Trash while `staged` still lists
    /// the segments pointing at them. The load-bearing guard is inside `clearSession()`; this `.disabled` is
    /// the operator-facing half, so the affordance is visibly off rather than silently ignored. It is also the
    /// only layer covering the KEYBOARD and VoiceOver routes: `W3.cap-r3-fu10` decided the throbber's scrim
    /// freezes the panel, but a scrim stops the pointer and nothing else (`W3.cap-r3-fu10-fu1`). Matches the
    /// Finish button, which was already gated — note the trap this came out of, since it cost one round of
    /// mis-citation: Finish is the `.disabled(… || liveProc.isFinalizing)` in `liveFinishControls`, NOT this.
    ///
    /// Extracted from the header by `W3.cap-r3-fu12`, which draws it from a second place (the emptied pane).
    /// The `.accessibilityIdentifier` is new with that item and is not decoration: no headless driver can read
    /// this view, so the only thing that can ever prove the button DRAWS where it should is `W21.vmgui-d`'s
    /// Processor GUI lane, and it needs something to press.
    /// The `.help` is new with `W3.cap-r3-fu12` and came out of its adversarial pass, which pointed out that
    /// this was the only button in the cluster without one — and that the label's one honest meaning in the
    /// photos-present arm ("throw away the photos you can see") is exactly the meaning that is ABSENT in the
    /// second arm, where `photos` is already empty and what Clear discards is the app's memory of processed,
    /// paid-for segments. It sits immediately beside "Cancel finish", which costs nothing. So the tooltip says
    /// what is dropped and what survives in the photos-present arm. In the emptied-pane arm, the button names
    /// the staged-document count and confirms the action; that confirmation explicitly says the finish summary
    /// is cleared too.
    @ViewBuilder private var clearButton: some View {
        Button {
            if session.photos.isEmpty {
                confirmingEmptyPaneClear = true
            } else {
                liveProc.clearSession()
            }
        } label: {
            // The compact title may need two lines beside Finish at the minimum width.
            ViewThatFits(in: .horizontal) {
                Text(clearButtonTitle)
                Text(clearButtonShortTitle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
            .accessibilityLabel(clearButtonTitle)
            .disabled(liveProc.isFinalizing || liveProc.stagingRecoveryBlocked)
            .accessibilityIdentifier("live.clear")
            .help("Abandon this session: received photos go to the Trash (recoverable) and the app forgets every processed segment. Already-processed PDFs stay in the Backup Folder's _processed subfolder — but they are no longer offered for filing.")
            .confirmationDialog(emptyPaneClearTitle, isPresented: $confirmingEmptyPaneClear,
                                titleVisibility: .visible) {
                Button("Discard", role: .destructive) { liveProc.clearSession() }
                    .accessibilityIdentifier("live.clear-confirm")
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier("live.clear-cancel")
            } message: {
                Text(emptyPaneClearMessage)
            }
    }

    private var clearButtonTitle: String {
        guard session.photos.isEmpty else { return "Clear" }
        let documents = stagedDocumentCount
        let markers = liveProc.staged.count - documents
        if documents == 0 && markers == 0 { return "Discard session" }
        if markers == 0 { return "Discard \(documents) processed document\(documents == 1 ? "" : "s")" }
        return "Discard \(documents) processed document\(documents == 1 ? "" : "s") + \(markers) Box/Folder marker\(markers == 1 ? "" : "s")"
    }

    /// `clearButtonTitle` for a narrow header: the same counts, shorter nouns.
    private var clearButtonShortTitle: String {
        guard session.photos.isEmpty else { return "Clear" }
        let documents = stagedDocumentCount
        let markers = liveProc.staged.count - documents
        if documents == 0 && markers == 0 { return "Discard" }
        if markers == 0 { return "Discard \(documents) document\(documents == 1 ? "" : "s")" }
        return "Discard \(documents) doc\(documents == 1 ? "" : "s") + \(markers) marker\(markers == 1 ? "" : "s")"
    }

    private var emptyPaneClearTitle: String {
        let documents = stagedDocumentCount
        let markers = liveProc.staged.count - documents
        if documents == 0 && markers == 0 { return "Discard this session?" }
        if markers == 0 { return "Discard \(documents) processed document\(documents == 1 ? "" : "s")?" }
        return "Discard \(documents) processed document\(documents == 1 ? "" : "s") and \(markers) Box/Folder marker\(markers == 1 ? "" : "s")?"
    }

    private var stagedDocumentCount: Int {
        liveProc.staged.filter { $0.type == CaptureGroupType.document.rawValue }.count
    }

    private var emptyPaneClearMessage: String {
        "This clears the current session, including processed Box/Folder markers and any in-progress status. Any received photos go to the Trash (recoverable). The finish summary, including which segments did not file, is cleared too. Processed PDFs remain in the Backup Folder's _processed folder, but are no longer offered for filing."
    }

    /// Live mode, session active. Always show Finish so the user sees where the session ends — grayed with a
    /// spinner while segments are still being OCR'd/tagged (so it's clear work is happening, not just a
    /// "Clear" button), and enabled once at least one segment has finished (staged). If Finish is tapped while
    /// segments are still processing, we WAIT for them (`pendingFinish`) so none are missing from the rotation
    /// review, and any un-tagged/open segment is recovered.
    ///
    /// Extracted from the header by `W3.cap-r3-fu12` for the same reason `pendingFinishRow` was by
    /// `W3.cap-r3-fu9-fu1`: it now has two call sites (photos present, and the emptied-but-unfiled pane), and a
    /// copy-paste is how the two would drift apart. `processing` reads `liveProc.processingCount`, which since
    /// fu12 excludes rows whose group has left the session — see that property: unfiltered, this spinner
    /// becomes one that can never stop in the very state the second call site exists for.
    @ViewBuilder private var liveFinishControls: some View {
        let processing = liveProc.processingCount > 0
        HStack(spacing: 8) {
            if liveProc.pendingFinish {
                pendingFinishRow
            } else if processing && liveProc.staged.isEmpty {
                ProgressView().controlSize(.small)
                Text("Processing…").font(.caption).foregroundStyle(.primary)
            }
            Button(liveProc.staged.isEmpty ? "Finish session →" : "Finish session (\(liveProc.staged.count)) →") {
                liveProc.requestFinish()
            }
            .prominentButtonStyle()
            // Enabled once anything is captured (not only when staged): Finish also recovers an un-ended/
            // un-tagged segment (completeAllOpenDocGroups). Kept TAPPABLE while a finish is pending so a
            // newly-added, still-un-tagged segment can be recovered by re-tapping (no deadlock) — new photos
            // extend the same pending finish rather than cancelling it. Only blocked during the actual file
            // move (isFinalizing).
            //
            // `!liveProc.canFinish` was ADDED by `W3.cap-r3-fu12`'s adversarial pass, and it is the term that
            // keeps this button from lying in the state that item newly draws it in: with a roster of nothing
            // but an orphaned row, `finishSession` returns on its own `guard !staged.isEmpty` and the press
            // does nothing at all — no sheet, no status line, one orphaned watchdog Task. See `canFinish` for
            // why the second disjunct is `!session.groups.isEmpty`: it preserves exactly the recovery case the
            // three lines above describe. ADDED to the existing terms rather than replacing them — the
            // `statuses.isEmpty` term arguably implies it, but this is a money path and a derived-equivalence
            // argument is not worth the trade for one `||`.
            .disabled(liveProc.statuses.isEmpty || liveProc.isFinalizing || liveProc.stagingRecoveryBlocked
                      || liveProc.trainingWarning != nil || !liveProc.canFinish)
            .accessibilityIdentifier("live.finish")
        }
    }

    private var capturePanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Captured")
                    .font(.headline)
                Text("\(session.photos.count) photo\(session.photos.count == 1 ? "" : "s") · \(session.groups.count) group\(session.groups.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.primary)
                if session.phonePendingActive {
                    Label("phone sending \(session.phonePendingCount)", systemImage: "iphone.and.arrow.forward")
                        .font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                if !session.photos.isEmpty {
                    clearButton
                    if !sessionIsLive {
                        Button("Process \(session.photos.count) →") { stageForProcessing() }
                            .prominentButtonStyle()
                            .disabled(processor.isProcessing)
                    } else if session.processingMode == .undecided {
                        // Live mode, but the session was never activated — e.g. photos recovered after
                        // a restart. Resume the live pipeline (OCR + per-segment tag cards) so these
                        // photos can be processed instead of only cleared.
                        Button("Process \(session.photos.count) →") { session.activateProcessingIfNeeded() }
                            .prominentButtonStyle()
                    } else {
                        liveFinishControls
                    }
                } else if liveProc.hasUnfiledWork {
                    // W3.cap-r3-fu12 — THE EMPTIED PANE, and the whole point of this arm: the cluster above is
                    // gated on `!session.photos.isEmpty`, but the session's unfiled work is not. Delete every
                    // received page with the per-thumbnail ✕ and the segments already OCR'd, tagged and written
                    // to `_processed/` are still there — with, before this item, no Finish to file them and no
                    // Clear to abandon them. The pane just said "Waiting for photos…". Recovery existed (shoot
                    // one more photo and the cluster returns) but nothing said so.
                    //
                    // THE DECISION, since the item was filed as one rather than as a bug: the pane offers the
                    // SAME two controls it always did. Finish, because the OCR behind those segments is already
                    // BOUGHT and filing them is the only way the operator sees it — stranding paid work behind
                    // an undiscoverable gesture is the money-path harm, and the button's own
                    // `.disabled(liveProc.statuses.isEmpty …)` already keyed off the roster rather than the
                    // photos, so the gate was the only thing in the way. Clear, because abandoning is the other
                    // half of the same choice and an operator who cannot abandon is stuck. (Undo: delete this
                    // arm and restore `else if liveProc.pendingFinish { HStack(spacing: 8) { pendingFinishRow } }`,
                    // which is what `W3.cap-r3-fu9-fu1` shipped here.)
                    //
                    // It also un-strands a case the item did not name: a finish whose move PARTLY failed leaves
                    // the failed groups in `statuses`/`staged` while `clearFiled` retires only the FILED
                    // sources, so a pane emptied of the rest showed the green "Session complete" summary with
                    // no way to re-Finish or discard what did not make it.
                    //
                    // ⚠️ TWO COSTS THIS ARM CARRIES, both found by the item's adversarial pass. (i) In that
                    // same partial-finalize case, **Clear** wipes `finalizeSummary` — the only on-screen record
                    // of what did not file — along with the roster. `W3.cap-r3-fu12-fu1` addressed that with a
                    // count in the button label and a confirmation that says the summary is cleared too.
                    // (ii) With "Review rotation" ON (default OFF), Finish from a ✕-emptied pane raises a
                    // review over pages whose sources are all in the Trash, and
                    // `applyRotationReviewAndFinalize`'s `allSatisfy { fileExists }` filter then discards every
                    // correction SILENTLY and files the PDFs unrotated. Pre-existing — that filter's own
                    // comment cites "the operator hit Clear before Finish", which is unreachable since Clear
                    // also empties `staged` — but this arm promotes it from a two-step recovery to one tap.
                    // Filed as `W3.cap-r3-fu12-fu2`, NOT fixed here: the fix belongs in `finishSession`'s page
                    // seeding, which is the finalize path and wants its own Tier-2 gate.
                    //
                    // WHY THE SAME SUBVIEWS rather than a tailored copy: `W3.cap-r3-fu9-fu1` shipped its Cancel
                    // button in two renderers, and its own comment warns that a copy-paste is how one of them
                    // drifts. So both arms compose `clearButton`/`liveFinishControls`; the arms differ only in
                    // WHEN they draw, never in what. `hasUnfiledWork` includes `pendingFinish`, so this arm
                    // fires in every state fu9-fu1's did (that row is inside `liveFinishControls`) — and no
                    // `session.processingMode` term is added on purpose: it would be the one thing that could
                    // narrow fu9-fu1's escape back out of existence.
                    clearButton
                    liveFinishControls
                }
            }
            .padding(.bottom, 8)

            Divider()

            if showsCaptureFilter {
                NavigationFilter("Filter Captured Groups", query: $captureQuery, focus: $captureFilterFocused,
                                 resume: focusCapturedGroups, close: closeCaptureFilter)
                    .padding(.vertical, 6)
            }
            if session.photos.isEmpty {
                Spacer()
                if let summary = liveProc.finalizeSummary {
                    // Session complete: the captured photos have been processed & filed, so the pane
                    // shows the result here in their place until the next photo starts a new batch.
                    // W40.fix-processor-live-emptied-mixed — the green check only for a clean finish: a
                    // summary that reports something not filed (or kept, or untagged) gets the warning
                    // triangle instead, so a success mark never sits over a failure. And the next-step hint
                    // follows the connection, since "shoot on the phone" is wrong while the server is stopped.
                    let problem = LiveCaptureProcessor.summaryReportsProblem(summary)
                    VStack(spacing: 10) {
                        Image(systemName: problem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 40)).foregroundStyle(problem ? .orange : .green)
                            .accessibilityLabel(problem ? "Finished with problems" : "Finished")
                            .accessibilityIdentifier(problem ? "live.summary-warning" : "live.summary-done")
                        Text(summary)
                            .font(.title3).multilineTextAlignment(.center)
                            .accessibilityIdentifier("live.summary-text")
                        Text(session.receiverActive ? "Shoot on the phone to start a new batch."
                                                    : "Start the server, then shoot on the phone to start a new batch.")
                            .font(.caption).foregroundStyle(.primary)
                            .accessibilityIdentifier("live.summary-next")
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "camera.badge.clock").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text(session.receiverActive ? "Waiting for photos…\nShoot on the phone; they'll appear here grouped."
                                                   : "Start the server, then pair the phone.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.primary)
                    }
                }
                Spacer()
            } else {
                // W40.fix-live-finalize-failure-silent — a finalize that filed nothing (or only part) leaves
                // the unfiled photos in place, so the emptied-pane summary above never drew and a failed
                // Finalize looked like a click that did nothing. The summary now draws over the photos too.
                // A new photo still clears it (`CaptureSession` → `clearFinalizeSummary`), as before.
                // ⚠️ No `.fixedSize(vertical:)` on the Text: it made SwiftUI size the long summary at its
                // narrowest width, and that minimum height (~3,500 pt) pushed the whole window's content
                // off-screen — a blank window in the VM until it was removed. Plain wrapping is enough here.
                if let summary = liveProc.finalizeSummary {
                    let problem = LiveCaptureProcessor.summaryReportsProblem(summary)
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: problem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(problem ? .orange : .green)
                            .accessibilityLabel(problem ? "Finished with problems" : "Finished")
                            .accessibilityIdentifier(problem ? "live.summary-warning" : "live.summary-done")
                        Text(summary)
                            .font(.callout)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("live.summary-text")
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background((problem ? Color.orange : Color.green).opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 8)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if visibleGroups.isEmpty { Text("No matching groups").foregroundStyle(.secondary) }
                            ForEach(visibleGroups, id: \.element.id) { idx, group in
                                groupSection(index: idx + 1, group: group)
                                    .id(group.id)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .focusable()
                    .focused($capturedGroupsFocused)
                    .onChange(of: selectedGroupID) { _, group in
                        if let group { proxy.scrollTo(group, anchor: .center) }
                    }
                }
            }
        }
        .disabled(liveProc.stagingRecoveryBlocked)
        .windowNavigation(liveProc.stagingRecoveryBlocked || liveProc.isFinishingScrimUp ? [:] : captureNavigation,
                          contentFocused: capturedGroupsFocused, filterFocused: captureFilterFocused)
        .filePreviewSheet($capturePreview, onDismiss: focusCapturedGroups)
    }

    private var visibleGroups: [(offset: Int, element: CaptureGroup)] {
        let query = captureQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return session.groups.enumerated().filter { index, group in
            query.isEmpty || "Group \(index + 1) \(group.type.rawValue)".localizedStandardContains(query)
                || group.photos.contains { $0.url.lastPathComponent.localizedStandardContains(query) }
        }
    }

    private var captureNavigation: WindowNavigation.Actions {
        var commands: WindowNavigation.Actions = [:]
        if !session.photos.isEmpty {
            commands[.find] = {
                capturedGroupsFocused = false
                showsCaptureFilter = true
                captureFilterFocused = true
            }
        }
        let order = visibleGroups.map { $0.element.id }
        if ProcessorNavigation.neighbor(in: order, from: selectedGroupID, by: -1) != nil {
            commands[.previousItem] = { moveCapturedGroup(-1) }
        }
        if ProcessorNavigation.neighbor(in: order, from: selectedGroupID, by: 1) != nil {
            commands[.nextItem] = { moveCapturedGroup(1) }
        }
        if let photo = visibleGroups.first(where: { $0.element.id == selectedGroupID })?.element.photos.first {
            commands[.preview] = { capturePreview = photo.url }
        }
        if showsCaptureFilter { commands[.escape] = closeCaptureFilter }
        else if !session.photos.isEmpty && !capturedGroupsFocused { commands[.escape] = focusCapturedGroups }
        return commands
    }

    private func moveCapturedGroup(_ direction: Int) {
        let groups = visibleGroups.map { $0.element.id }
        guard let next = ProcessorNavigation.neighbor(in: groups, from: selectedGroupID, by: direction) else { return }
        selectedGroupID = next
        focusCapturedGroups()
    }

    private func focusCapturedGroups() {
        captureFilterFocused = false
        capturedGroupsFocused = !session.photos.isEmpty
    }

    private func closeCaptureFilter() {
        guard captureFilterFocused || !TextEditingGuard.isEditingText else { return }
        showsCaptureFilter = false
        captureQuery = ""
        focusCapturedGroups()
    }

    /// The dot for the Finder colour the user chose for a group's item type (W40.suite-item-types).
    private static func swatch(_ label: FinderLabel) -> Color {
        switch label {
        case .gray: return .gray
        case .green: return .green
        case .purple: return .purple
        case .blue: return .blue
        case .yellow: return .yellow
        case .red: return .red
        case .orange: return .orange
        }
    }

    private func groupSection(index: Int, group: CaptureGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let type = group.type.itemType, let label = ItemTypeColourSetting.colour(for: type) {
                    Circle().fill(Self.swatch(label)).frame(width: 8, height: 8)
                }
                Text("Group \(index) · \(group.type.rawValue.capitalized)")
                    .font(.subheadline).fontWeight(.medium)
                Text("\(group.photos.count)")
                    .font(.caption).foregroundStyle(.primary)
            }
            .background(selectedGroupID == group.id ? Color.accentColor.opacity(0.18) : .clear,
                        in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
            .onTapGesture {
                selectedGroupID = group.id
                focusCapturedGroups()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selectedGroupID == group.id ? .isSelected : [])
            .accessibilityIdentifier("live.group.\(index)")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(group.photos) { photo in
                    ArchiveThumbnail(url: photo.url, maxSize: 300)
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                        .overlay(alignment: .topTrailing) {
                            Button { session.removePhoto(photo) } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.5))
                            }
                            .buttonStyle(.plain).padding(4)
                        }
                }
            }
        }
        .padding(10)
        .background(
            group.type == .box ? Color.red.opacity(0.06) :
            group.type == .folder ? Color.purple.opacity(0.06) : Color.gray.opacity(0.05)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Handoff

    /// Pick where finalized live collections are written (persists to the shared output-directory setting).
    private func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { outputDirPath = url.path }
    }

    private func stageForProcessing() {
        let (files, boundaries, types, qualities, years, months, subjects) = session.orderedFilesAndGroups()
        guard !files.isEmpty, !processor.isProcessing else { return }
        session.registerHandoff(files)
        processor.stagedCaptureFiles = files
        processor.stagedCaptureBoundaries = boundaries
        processor.stagedCaptureTypes = types
        processor.stagedCaptureQualities = qualities
        processor.stagedCaptureYears = years
        processor.stagedCaptureMonths = months
        processor.stagedCaptureSubjects = subjects
        onProcess()
    }

    // MARK: Helpers

    static func qrImage(from string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    /// The QR's `host`: en0/en1 first, else any other non-loopback IPv4, else empty (S-037).
    static func pairingHost(primary: String?, candidates: [String]) -> String {
        primary ?? candidates.first ?? ""
    }

    /// The pane's cable line, or nil when there is nothing to say (no iPhone on the cable).
    static func cableLine(_ status: USBMuxBridge.Status) -> String? {
        switch status {
        case .connected: return "iPhone on the cable: connected"
        case .awaitingPairing: return "iPhone on the cable: scan the QR in Archive Capture"
        case .appNotOpen: return "iPhone plugged in: open Archive Capture"
        case .unavailable: return "Cable route unavailable"
        case .noDevice: return nil
        }
    }

    /// Primary LAN IPv4 (prefers en0/en1) for the pairing payload.
    static func primaryIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING) else { continue }
            let family = ptr.pointee.ifa_addr.pointee.sa_family
            guard family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name == "en0" || name == "en1" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(ptr.pointee.ifa_addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                        &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            // Decode the null-terminated C string without the deprecated [CChar] String(cString:).
            address = String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if name == "en0" { break }   // prefer Wi-Fi/primary
        }
        return address
    }

    /// Whether an address on another interface may stand in for en0/en1 in the QR: not a VPN tunnel, AirDrop
    /// or low-latency WLAN interface, and not a self-assigned 169.254 address. A hotspot or USB Ethernet is.
    static func isPairableFallback(interface: String, ip: String) -> Bool {
        let skipped = ["utun", "ipsec", "awdl", "llw", "lo", "gif", "stf"]
        return !skipped.contains { interface.hasPrefix($0) } && !ip.hasPrefix("169.254.") && !ip.isEmpty
    }

    /// The QR's fallback candidates: up, non-loopback IPv4s that pass `isPairableFallback`.
    static func pairableFallbackIPv4() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0,
                  ptr.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(ptr.pointee.ifa_addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                        &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let name = String(cString: ptr.pointee.ifa_name)
            if isPairableFallback(interface: name, ip: ip), !result.contains(ip) { result.append(ip) }
        }
        return result
    }

    /// Every non-loopback IPv4 the Mac currently has (any interface), for the "try an alternate"
    /// hint — on a personal hotspot the reachable address is often not en0 (e.g. bridge100).
    static func allIPv4Candidates() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0,
                  ptr.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(ptr.pointee.ifa_addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                        &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !ip.isEmpty, ip != "127.0.0.1", !result.contains(ip) { result.append(ip) }
        }
        return result
    }
}

// MARK: - Processing status box (B2: owns liveProc observation so it refreshes behind the tag-card sheet)

/// The Live Capture "Processing" GroupBox, extracted into its own view so it **independently observes**
/// `LiveCaptureProcessor` (and `CaptureSession`). Because this child subscribes to `liveProc` directly,
/// SwiftUI re-renders it whenever a segment's phase/progress changes — even while the parent
/// `LiveCaptureView` is presenting the per-segment tag card sheet (whose modal presentation otherwise left
/// the parent-rendered status frozen). View-only fix; the mapping into the shared row model + the per-item
/// action wiring are unchanged (moved verbatim from `LiveCaptureView`).
private struct LiveProcessingBox: View {
    @ObservedObject var liveProc: LiveCaptureProcessor
    @ObservedObject var session: CaptureSession
    @Binding var expandedSegmentID: String?
    let onAction: (ItemAction, String) -> Void

    /// Segments mapped into the shared read model. Actions + provider·model line only when expanded, so
    /// collapsed rows stay compact in the narrow control panel.
    private var segmentItems: [any ProcessableItem] {
        let pm = session.config?.retryBackendDescription
        // W3.cap-r3-fu7 — read once for the whole list: `liveProc` is observed, so flipping `isFinalizing`
        // rebuilds these rows and the retry-family actions come and go with the regeneration window.
        let finalizing = liveProc.isFinalizing
        return liveProc.statuses.map { s in
            let expanded = (expandedSegmentID == s.id)
            return SegmentItem(status: s,
                               ocrText: liveProc.retainedText(for: s.id),
                               providerModel: expanded ? pm : nil,
                               expanded: expanded, finalizing: finalizing)
        }
    }

    var body: some View {
        GroupBox("Processing") {
            VStack(alignment: .leading, spacing: 8) {
                // W40.fix-processor-live-settings-per-run — the route is the session's snapshot, not Settings
                // as they are now, so say which one this session uses and when a change takes effect.
                if let cfg = session.config {
                    Text("This session: \(cfg.summary)").font(.caption2).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.session-route")
                    Text(liveProc.trainingWarning == nil
                         ? "Processing settings apply after this session ends."
                         : "Use Check Settings again to apply processing settings while paused.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !liveProc.statuses.isEmpty {
                    Divider()
                    // "Processed" = staged OR filed-with-a-warning (succeededNoText / W23.h5's
                    // succeededPlaceholderImage are warnings, not in-flight, so they count as done).
                    let done = liveProc.statuses.filter {
                        $0.phase == .staged || $0.phase == .succeededNoText || $0.phase == .succeededPlaceholderImage
                    }.count
                    Text("\(done)/\(liveProc.statuses.count) segments processed")
                        .font(.caption).foregroundStyle(.primary)
                    // Shared, detailed, retry-capable list (reasons + per-item actions on expand).
                    // Min height + internal scroll so the box hosts disclosure without collapsing.
                    ScrollView {
                        ProcessableItemListView(
                            items: segmentItems,
                            selection: $expandedSegmentID,
                            badgeStyle: .dot,
                            actions: ItemActionHandler { action, id in onAction(action, id) })
                    }
                    .frame(minHeight: 120, maxHeight: 280)
                    // Bulk footer = G1 ("Retry failed only") — the all-failed case of the same
                    // per-item retry path. `succeededNoText` docs are excluded from failedGroupIds,
                    // so the count no longer over-counts a successfully-filed image-only doc.
                    if !liveProc.failedGroupIds.isEmpty {
                        Button("Retry \(liveProc.failedGroupIds.count) failed") {
                            liveProc.retryFailed(groupIds: liveProc.failedGroupIds)
                        }
                        .font(.caption).foregroundStyle(.red)
                        // W3.cap-r3-fu7 — the same gate the **Finish session** button already carries (`:438`),
                        // for the same window: the end-of-session rotation review regenerates segments from a
                        // detached task with this panel visible and no sheet over it, and a retry pressed there
                        // re-buys the OCR the regeneration is still writing. `retryFailed` refuses it outright;
                        // this is so the button says so instead of looking like it did nothing.
                        // ⚠️ `W3.cap-r3-fu10` decided that the throbber's scrim is MEANT to block the pointer,
                        // which narrows what this modifier is for WITHOUT making it redundant: to the mouse it
                        // is now the second of two layers, but a scrim is not a focus barrier or an AX
                        // barrier, so this `.disabled` is what keeps ⇥+Space (macOS "Keyboard navigation",
                        // off by default) and VoiceOver off the button. It also greys the button, which is how
                        // the operator learns the affordance is off rather than merely dimmed along with
                        // everything else behind the scrim.
                        // ⚠️ The item, and this comment's first draft, called `:438` "the Clear button" — it is
                        // not, and the adversarial pass caught it. **Clear (`:396`) carries no gate at all**,
                        // and in this window it is the more destructive of the two: it Trashes the sources the
                        // detached `writeSegmentFiles` is reading and empties `staged`/`retained` under the
                        // loop that is about to index them. Filed as `W3.cap-r3-fu11` — NOT fixed here, because
                        // gating a delete path is its own decision and its own Tier-2 gate.
                        .disabled(liveProc.isFinalizing)
                    }
                }
            }
            .padding(6)
            // Full width, like the Connection and Output folder cards around it (W40.fix-processor-visual-polish).
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Auto-advancing tag card for one completed document segment during Live Capture. Subjects are the
/// piece the phone doesn't capture; year/month/Quality default to the phone's values and are editable.
/// Built for keyboard speed: type subjects, ↑/↓ to pick a suggestion, ⇥ to autocomplete, ⏎ to add
/// (⏎ on an empty field saves), ⌫ on an empty field deletes the previous tag, esc clears a draft.
private struct SegmentTagCard: View {
    let group: CaptureGroup
    @ObservedObject var session: CaptureSession
    /// Observed so the "building suggestions…" note clears the moment the vocabulary harvest finishes.
    /// Since `W26.vocab` that note only appears on a genuinely cold first run — the vocabulary is
    /// persisted, so there is normally nothing to wait for (see `SystemTagsProvider.isReady`).
    @ObservedObject private var tagsProvider = SystemTagsProvider.shared

    @State private var subjects: [String] = []
    @State private var input: String = ""
    @State private var suggestions: [String] = []
    @State private var highlighted: Int = -1     // -1 = typed text is the candidate; ≥0 = a suggestion
    /// The segment's date, typed in one field (W40.processor-date-field); Live Capture keeps a year and a month.
    @State private var date: ArchiveDate? = nil
    @State private var dateFallback = ""
    @State private var dateUnreadable = false
    @State private var quality = 0
    /// W23.m7: Save/Skip only resolve the card once the decision is durably in the session manifest. When
    /// the write fails the session rolls its state back — the card stays up with everything typed still
    /// here — so the operator needs to be TOLD, not left tapping a button that appears to do nothing.
    @State private var persistFailure: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tag this segment").font(.title2).fontWeight(.semibold)
            Text("\(group.photos.count) page\(group.photos.count == 1 ? "" : "s"). Subjects become archive tags; date & Quality came from the phone.")
                .font(.caption).foregroundStyle(.primary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(group.photos) { photo in
                        ArchiveThumbnail(url: photo.url, maxSize: 320)
                            .frame(width: 120, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                    }
                }
            }

            subjectsSection

            HStack(alignment: .top, spacing: 16) {
                TypedDateField(label: "Date", date: $date, unreadable: $dateUnreadable,
                               fallbackText: dateFallback, read: TypedDateTags.liveCaptureReading,
                               presentation: .displayInField,
                               placeholder: "e.g. 1968 or March 1968", width: 200,
                               accessibilityID: "ap.date.own")
                QualityPicker(quality: $quality)
                    .frame(width: 150)
                    .padding(.top, 14)
                Spacer()
            }

            Text("↑↓ pick · ⇥ complete · ⏎ add (⏎ on empty saves) · ⌫ delete last · esc clear draft")
                .font(.caption2).foregroundStyle(.primary)

            if let persistFailure {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(persistFailure)
                }
                .font(.caption).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Skip") { skip() }
                Spacer()
                Button("Save ▸") { save() }
                    .disabled(dateUnreadable)
                    .prominentButtonStyle()
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: input) { _, _ in recompute() }
        .onAppear {
            persistFailure = nil   // reset with the other fields, so one card's failure can't haunt the next
            let existing = session.macTags[group.id]
            subjects = existing?.subjects ?? []
            let year = existing?.year ?? group.year
            let month = existing?.month ?? group.month
            date = year.flatMap { y in month.flatMap { ArchiveDate(year: y, month: $0) } ?? ArchiveDate(year: y) }
            dateFallback = date == nil ? [year, month].compactMap { $0.map(String.init) }.joined(separator: "-") : ""
            quality = existing?.quality ?? DocumentTags.parseQuality(group.quality ?? "") ?? 0
        }
    }

    // MARK: Subjects (keyboard-driven autocomplete)

    private var subjectsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Subjects").font(.callout).fontWeight(.medium)
                // A cold first-run vocabulary harvest is still walking the archive root — tell the operator,
                // so an empty suggestion list reads as "still loading" rather than "no matching tags."
                // Since W26.vocab the vocabulary is PERSISTED, so this shows once, not on every launch.
                if !tagsProvider.isReady {
                    ProgressView().controlSize(.small)
                    Text("building tag suggestions…").font(.caption2).foregroundStyle(.primary)
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(subjects, id: \.self) { tag in
                    TagChip(tag, font: .systemFont(ofSize: NSFont.smallSystemFontSize)) { subjects.removeAll { $0 == tag } }
                }
                KeyboardTokenField(
                    text: $input,
                    placeholder: subjects.isEmpty ? "Add subject…" : "",
                    onMoveUp: { moveHighlight(-1) },
                    onMoveDown: { moveHighlight(1) },
                    onTab: { onTab() },
                    onReturn: { onReturn() },
                    onDeleteWhenEmpty: { deletePrevious() },
                    onEscape: { onEscape() },
                    focusOnAppear: true
                )
                .frame(minWidth: 140, minHeight: 22)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35)))

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element) { idx, s in
                        HStack(spacing: 6) {
                            Image(systemName: "tag").font(.caption2).foregroundStyle(.secondary)
                            Text(s).font(.caption)
                            Spacer()
                            if idx == highlighted {
                                Text("⏎").font(.caption2).foregroundStyle(.primary)
                            }
                        }
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(idx == highlighted ? Color.accentColor.opacity(0.25) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { commit(s) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            }
        }
    }

    // MARK: Keyboard actions

    private func recompute() {
        let p = input.trimmingCharacters(in: .whitespaces)
        suggestions = p.isEmpty ? [] : SystemTagsProvider.shared.suggestions(prefix: input, excluding: subjects, limit: 6)
        highlighted = -1   // the typed text is the default candidate; arrows dive into the list
    }

    private func moveHighlight(_ delta: Int) {
        guard !suggestions.isEmpty else { return }
        if highlighted < 0 {
            highlighted = delta > 0 ? 0 : suggestions.count - 1
        } else {
            highlighted = (highlighted + delta + suggestions.count) % suggestions.count
        }
    }

    private func commit(_ raw: String) {
        let t = SystemTagsProvider.shared.spelling(of: raw.trimmingCharacters(in: .whitespaces))
        input = ""; suggestions = []; highlighted = -1
        guard !t.isEmpty, !subjects.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        subjects.append(t)
        SystemTagsProvider.shared.register([t])
    }

    /// Return: the highlighted suggestion if one is chosen, else the typed text.
    private func returnCandidate() -> String? {
        if highlighted >= 0, highlighted < suggestions.count { return suggestions[highlighted] }
        let t = input.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    /// Tab (autocomplete): the highlighted suggestion, else the top suggestion, else the typed text.
    private func tabCandidate() -> String? {
        if highlighted >= 0, highlighted < suggestions.count { return suggestions[highlighted] }
        if let first = suggestions.first { return first }
        let t = input.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private func onReturn() -> Bool {
        if let c = returnCandidate() { commit(c); return true }
        save(); return true                 // empty field → save & advance
    }

    private func onTab() -> Bool {
        if let c = tabCandidate() { commit(c); return true }
        return false                        // empty field → let focus move to Date
    }

    private func deletePrevious() -> Bool {
        guard !subjects.isEmpty else { return false }
        subjects.removeLast()
        return true
    }

    private func onEscape() {
        guard !input.isEmpty else { return }
        input = ""
        suggestions = []
        highlighted = -1
    }

    private func save() {
        persistFailure = nil
        guard !dateUnreadable else { return }   // the field says why; an unread date is never saved as none
        let durable = session.applyMacTags(groupId: group.id, subjects: subjects,
                                           quality: quality, year: date?.year, month: date?.month)
        if !durable { persistFailure = CaptureSession.tagDecisionNotDurableMessage }
    }

    /// Skip is a decision too — it must be as durable as Save, or a relaunch re-asks for a segment whose
    /// output live processing already produced.
    private func skip() {
        persistFailure = nil
        if !session.skipMacTags(groupId: group.id) {
            persistFailure = CaptureSession.tagDecisionNotDurableMessage
        }
    }
}

private struct LiveTrainingNotice: View {
    @ObservedObject var liveProc: LiveCaptureProcessor
    @State private var showDetails = true

    var body: some View {
        if let warning = liveProc.trainingWarning {
            VStack(alignment: .leading, spacing: 8) {
                Label("Live processing paused", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                if showDetails {
                    Text(warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.training-warning")
                    Text("Photos already received stay in the Backup Folder.")
                        .font(.caption)
                    HStack {
                        Button("Cancel") {
                            liveProc.cancelTrainingWarning()
                            showDetails = false
                        }
                        .accessibilityIdentifier("live.training-cancel")
                        Button("Run anyway") { liveProc.approveTrainingWarning() }
                            .accessibilityIdentifier("live.training-continue")
                    }
                    Button("Check Settings again") { liveProc.recheckTrainingWarning() }
                } else {
                    Button("Review training warning…") { showDetails = true }
                        .accessibilityIdentifier("live.training-review")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .onAppear { showDetails = true }
        }
    }
}

// MARK: - Live end-of-session rotation review

/// Process Live rotation review: a dedicated, keyboard-fast pass over every captured page shown at
/// Finish (before collection naming). Confirming regenerates the affected staged PDF/JPG with the
/// corrected rotation; images preview already-oriented.
struct LiveRotationReviewSheet: View {
    @ObservedObject var liveProc: LiveCaptureProcessor
    @State private var thumbnailSize: CGFloat = 320
    @State private var focusedIndex = 0
    @State private var pagePreview: URL?
    @FocusState private var pagesFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Rotation").font(.title2).fontWeight(.semibold)
                    Text("Keys: \u{2190}\u{2192} or [ ]=Rotate  \u{2191}\u{2193}=Navigate  Return=Continue")
                        .font(.caption).foregroundStyle(.primary)
                }
                Spacer()
            }
            .padding()

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "photo.artframe").font(.caption2).foregroundStyle(.secondary)
                Slider(value: $thumbnailSize, in: 60...800, step: 10)
                Image(systemName: "photo.artframe").font(.body).foregroundStyle(.secondary)
                Text("\(Int(thumbnailSize))px").font(.caption2).foregroundStyle(.primary).frame(width: 40)
            }
            .padding(.horizontal).padding(.vertical, 6)

            Divider()

            LiveTrainingNotice(liveProc: liveProc)
                .padding(.horizontal)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(liveProc.rotationReviewPages.indices, id: \.self) { idx in
                            LiveRotationRow(page: $liveProc.rotationReviewPages[idx],
                                            thumbnailSize: thumbnailSize,
                                            isFocused: idx == focusedIndex)
                                .id(idx)
                                .onTapGesture { focusedIndex = idx; pagesFocused = true }
                        }
                    }
                    .padding()
                }
                .focusable()
                .focused($pagesFocused)
                .onChange(of: focusedIndex) { _, n in withAnimation { proxy.scrollTo(n, anchor: .center) } }
            }

            Divider()

            HStack {
                Text("\(liveProc.rotationReviewPages.count) page\(liveProc.rotationReviewPages.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.primary)
                Spacer()
                Button("Cancel") { liveProc.cancelRotationReview() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { liveProc.applyRotationReviewAndFinalize() }
                    .disabled(liveProc.trainingWarning != nil)
                    .prominentButtonStyle()
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: [])
            }
            .padding()
        }
        .frame(minWidth: 800, idealWidth: 1200, maxWidth: .infinity, minHeight: 700, idealHeight: 1000, maxHeight: .infinity)
        .onAppear { pagesFocused = true }
        .filePreviewSheet($pagePreview) { pagesFocused = true }
        .windowNavigation(navigation, contentFocused: pagesFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, "[", "]"]) { press in
            guard pagesFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            switch press.key {
            case .upArrow: move(-1)
            case .downArrow: move(1)
            case .leftArrow, "[": rotate(-90)
            case .rightArrow, "]": rotate(90)
            default: return .ignored
            }
            return .handled
        }
    }

    private var navigation: WindowNavigation.Actions {
        guard liveProc.rotationReviewPages.indices.contains(focusedIndex) else { return [:] }
        return [
            .previousItem: { move(-1) },
            .nextItem: { move(1) },
            .preview: { pagePreview = liveProc.rotationReviewPages[focusedIndex].sourceURL },
        ]
    }

    private func move(_ direction: Int) {
        let next = focusedIndex + direction
        guard liveProc.rotationReviewPages.indices.contains(next) else { return }
        focusedIndex = next
        pagesFocused = true
    }

    private func rotate(_ delta: Int) {
        guard focusedIndex < liveProc.rotationReviewPages.count else { return }
        let cur = liveProc.rotationReviewPages[focusedIndex].rotationDegrees
        liveProc.rotationReviewPages[focusedIndex].rotationDegrees = (((cur + delta) % 360) + 360) % 360
    }
}

private struct LiveRotationRow: View {
    @Binding var page: LiveCaptureProcessor.RotationReviewPage
    let thumbnailSize: CGFloat
    var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArchiveThumbnail(url: page.sourceURL, maxSize: 1000, rotationDegrees: page.rotationDegrees)
                .frame(width: thumbnailSize, height: thumbnailSize)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 8) {
                Text(page.sourceURL.lastPathComponent)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 180, alignment: .leading)
                HStack(spacing: 8) {
                    Text("Rotate:").font(.caption).foregroundStyle(.primary)
                    ForEach([0, 90, 180, 270], id: \.self) { deg in
                        Button { page.rotationDegrees = deg } label: {
                            HStack(spacing: 3) {
                                Image(systemName: page.rotationDegrees == deg ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(page.rotationDegrees == deg ? .orange : .secondary)
                                    .font(.system(size: 10))
                                Text("\(deg)°").font(.caption2)
                                    .foregroundStyle(page.rotationDegrees == deg ? .orange : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 4).padding(.horizontal, 8)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isFocused ? Color.accentColor : Color.clear, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Live Capture adapter into the shared per-item read model (A1)

/// Maps a `LiveCaptureProcessor.SegmentStatus` (joined with its retained OCR text + provider·model) into
/// the shared `ProcessableItem`, so the Processing pane renders with the same row/list as the Files pane.
struct SegmentItem: ProcessableItem {
    let itemID: String
    let title: String
    let subtitle: String?
    let state: ItemState
    let classification: DocumentClassification?
    let rotationDegrees: Int?
    let ocrText: String?
    let errorMessage: String?
    let errorCode: String?
    let providerModel: String?
    let availableActions: [ItemAction]
    let warningMessage: String?

    init(status s: LiveCaptureProcessor.SegmentStatus, ocrText: String?, providerModel: String?,
         expanded: Bool, finalizing: Bool) {
        self.itemID = s.id
        self.title = "\(s.index). \(s.type.rawValue.capitalized) · \(s.pageCount)p"
        self.subtitle = nil
        let st = Self.state(for: s)
        self.state = st
        self.classification = Self.classification(for: s.type)
        self.rotationDegrees = nil
        self.ocrText = ocrText
        self.errorMessage = s.errorMessage
        self.errorCode = s.errorCode
        self.providerModel = providerModel
        self.availableActions = expanded ? Self.actions(for: st, finalizing: finalizing) : []
        self.warningMessage = s.taggingFailure.map { reason in
            if s.taggingUsedTextFallback { return "Used text-only metadata because \(reason)." }
            return "No subject tags from the model: its tagging call failed (\(reason)). Its text and date will still be filed."
        }
    }

    static func state(for s: LiveCaptureProcessor.SegmentStatus) -> ItemState {
        switch s.phase {
        case .ocr: return .processing(label: "OCR…")
        case .tagging: return .processing(label: "Tagging…")
        case .itemFields: return .processing(label: ItemFieldExtractor.macCost)
        case .staged: return .succeeded
        case .succeededNoText: return .succeededNoText
        case .succeededPlaceholderImage: return .succeededPlaceholderImage
        case .failed: return .failed(s.failureKind ?? .noOutput)
        }
    }

    static func classification(for type: CaptureGroupType) -> DocumentClassification? {
        switch type {
        case .box: return .boxLabel
        case .folder: return .folderLabel
        case .document: return nil
        }
    }

    /// Actions offered per state. Reclassify is Files-only; file-as-image-only isn't offered here (§4a
    /// already files a complete image-only doc automatically as `succeededNoText`).
    ///
    /// `finalizing` is `W3.cap-r3-fu7`: while a finish is regenerating segments, every action that leads to
    /// `retryFailed` is withheld — `.retry` directly and `.changeRotation` through its retry sheet — because
    /// pressing one in that window re-buys the segment's OCR and races the regeneration's
    /// record replace. The bulk "Retry N failed" button is gated on the same flag and `retryFailed` refuses
    /// the call outright, which is the gate that actually holds; withholding here is so the menu does not
    /// offer it. `.viewText`/`.revealFiles` are read-only and stay. Answering the item's open question: YES,
    /// the per-item menu needs the same gate as the bulk button — it reaches the same function and spends the
    /// same money, and the expanded row is on screen in exactly the window that is exposed, so gating only
    /// the bulk button would have left the money path open through the menu beside it.
    ///
    /// `W3.cap-r3-fu10` then decided that the window's throbber scrim is meant to block the pointer, so "on
    /// screen" no longer implies "clickable". That does not retire this: a scrim is not a focus or AX barrier
    /// (⇥+Space with macOS "Keyboard navigation" on, and VoiceOver, both reach straight through one), and
    /// withholding is also what stops the menu ADVERTISING a retry that `retryFailed` would refuse. See the
    /// overlay for the three-way split — and note the same decision freezes the `.viewText`/`.revealFiles`
    /// this function deliberately KEEPS, which is accepted collateral, recorded there rather than here.
    ///
    /// `finalizing` has NO default on purpose: both call sites should have to say which case they mean, so a
    /// third one cannot inherit "not finalizing" silently.
    static func actions(for state: ItemState, finalizing: Bool) -> [ItemAction] {
        switch state {
        case .failed:
            return gate([.retry, .changeRotation, .viewText, .revealFiles], finalizing)
        case .succeededNoText:
            return gate([.retry, .viewText, .revealFiles], finalizing)
        case .succeededPlaceholderImage:
            // Same recovery affordances: the source photo is deliberately still in the Backup Folder, so a
            // retry (optionally after a rotate) is exactly how the operator gets the scan into the archive.
            return gate([.retry, .changeRotation, .viewText, .revealFiles], finalizing)
        case .succeeded:
            return gate([.viewText, .revealFiles], finalizing)
        default:
            return gate([], finalizing)
        }
    }

    /// Drops the retry-family actions when a finish is mid-regeneration (`W3.cap-r3-fu7`). Expressed as a
    /// filter over the state's own list rather than a second set of per-state literals, so a retry added to
    /// one state later cannot be gated in one place and forgotten in the other. EVERY branch routes through
    /// here, including the two that currently offer no retry at all — the adversarial pass caught that
    /// exempting them made the sentence above false, since adding `.retry` to `.succeeded` later would have
    /// produced exactly the ungated retry it claims is impossible. The calls are no-ops today; that is the
    /// point.
    private static func gate(_ actions: [ItemAction], _ finalizing: Bool) -> [ItemAction] {
        guard finalizing else { return actions }
        return actions.filter { $0 != .retry && $0 != .changeRotation }
    }
}

/// Read-only viewer for a segment's OCR text + any error reason (the shared `viewText` action, Live side).
private struct SegmentTextViewerSheet: View {
    let text: String?
    let errorMessage: String?
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("OCR Text").font(.title2).fontWeight(.semibold)
            if let text, !text.isEmpty {
                ScrollView {
                    Text(text)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            } else {
                Text("No OCR text was returned for this segment.")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let errorMessage, !errorMessage.isEmpty {
                GroupBox("Error") {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("Done") { onDismiss() }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 480)
    }
}
