import SwiftUI
import AppKit

/// Advanced override for document breaks. The direct plan uses browser sign-in and
/// shows a welcome after the first sign-in. Codex uses the CLI's own ChatGPT sign-in.
struct ChatGPTPlanControls: View {
    @Binding var routes: SegmentationRoutes
    var canInspectSavedSignIn = false
    @AppStorage(DefaultsKeys.segmentationChatGPTRoute) private var routeRaw = ChatGPTRoute.apiKey.rawValue
    @AppStorage(DefaultsKeys.chatGPTPlanWelcomeShown) private var welcomeShown = false

    @State private var signingIn = false
    @State private var signInTask: Task<Void, Never>?
    @State private var error: String?
    @State private var showWelcome = false
    @State private var codexCheck: Task<Void, Never>?
    @State private var codexStatus: String?

    private var automaticPlanFallback: Bool {
        !routes.hasOpenAIKey && (routes.hasChatGPTPlan || canInspectSavedSignIn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("ChatGPT connection", selection: $routeRaw) {
                Text(automaticPlanFallback ? "Automatic" : "By API key").tag(ChatGPTRoute.apiKey.rawValue)
                Text("By your ChatGPT plan").tag(ChatGPTRoute.plan.rawValue)
                Text("Through Codex CLI").tag(ChatGPTRoute.codexCLI.rawValue)
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .accessibilityIdentifier("ap.segmentation.chatGPTRoute")

            switch ChatGPTRoute(rawValue: routeRaw) ?? .apiKey {
            case .apiKey:
                if automaticPlanFallback {
                    caption("With no OpenAI API key, Processor uses an active direct ChatGPT sign-in if available. Choose By your ChatGPT plan to manage that sign-in.")
                } else if !routes.hasOpenAIKey {
                    caption("Add an OpenAI API key in Settings › APIs to use this connection.")
                }
            case .plan:
                directPlanControls
            case .codexCLI:
                codexControls
            }
        }
        .onChange(of: routeRaw) { _, raw in
            cancelChecks()
            routes.chatGPTRoute = ChatGPTRoute(rawValue: raw) ?? .apiKey
        }
        .onChange(of: routes.hasCodexCLI) { _, _ in cancelCodexCheck() }
        // A sign-in left waiting when the view goes away would hold the loopback port for its whole timeout.
        .onDisappear(perform: cancelChecks)
        .alert("You're using your ChatGPT plan", isPresented: $showWelcome) {
            Button("Got it") { welcomeShown = true }
            Button("Manage usage") {
                welcomeShown = true
                NSWorkspace.shared.open(ChatGPTAuth.manageUsageURL)
            }
        } message: {
            Text("Eligible usage in this app uses your ChatGPT plan. Manage usage in your ChatGPT settings.")
        }
    }

    @ViewBuilder private var codexControls: some View {
        caption("Processor reuses your Codex CLI ChatGPT sign-in for document breaks. If you’re already signed in there, you don’t need to sign in again.")
            .accessibilityIdentifier("ap.segmentation.usingCodex")
        if routes.hasCodexCLI {
            Button(codexCheck == nil ? "Check Codex sign-in" : "Checking Codex sign-in…", action: checkCodexSignIn)
                .controlSize(.small)
                .disabled(codexCheck != nil)
                .accessibilityIdentifier("ap.segmentation.checkCodexSignIn")
            if let codexStatus {
                caption(codexStatus)
                    .accessibilityIdentifier("ap.segmentation.codexStatus")
            }
        } else {
            caption(CodexWindowTransport.binaryMissing)
                .accessibilityIdentifier("ap.segmentation.codexStatus")
        }
    }

    @ViewBuilder private var directPlanControls: some View {
        if let account = routes.chatGPTAccount {
            HStack(spacing: 8) {
                Label("Using ChatGPT plan", systemImage: "checkmark.seal")
                    .font(.caption)
                    .accessibilityIdentifier("ap.segmentation.usingChatGPTPlan")
                Link("Manage usage", destination: ChatGPTAuth.manageUsageURL).font(.caption)
                Spacer()
                Text(account).font(.caption2).foregroundStyle(.primary).lineLimit(1)
                Button("Sign out") {
                    Task {
                        await ChatGPTAuth.shared.signOut()
                        refreshAccountState()
                    }
                }
                .controlSize(.small)
            }
        } else if signingIn {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Finish signing in in your browser…").font(.caption)
                Button("Cancel") { signInTask?.cancel() }.controlSize(.small)
            }
        } else {
            let needsSignInCheck = canInspectSavedSignIn && !routes.chatGPTStale
            HStack(spacing: 6) {
                if needsSignInCheck {
                    Button("Check saved sign-in", action: inspectSavedSignIn)
                        .controlSize(.small)
                }
                if !needsSignInCheck || error != nil {
                    Button("Continue with ChatGPT", action: signIn)
                        .controlSize(.small)
                        .accessibilityIdentifier("ap.segmentation.chatGPTSignIn")
                }
                if routes.chatGPTStale {
                    // The saved registration would be reused; forgetting it lets another account sign in.
                    Button("Use a different account") {
                        Task {
                            await ChatGPTAuth.shared.signOut()
                            refreshAccountState()
                        }
                    }
                    .controlSize(.small)
                }
                HelpButton(text: "Run ChatGPT's share of segmentation on your own ChatGPT plan instead of an OpenAI API key. You sign in on OpenAI's own page in your browser; Archive Processor never sees your password. ChatGPT reports no usage figure an app can read, so the cost shown is the token count and what the same calls would cost by API key. Your plan's own limits apply; see Manage usage in ChatGPT's settings.")
            }
            caption("A university or organization workspace may block this sign-in. If your workspace allows Codex, choose Through Codex CLI for document breaks.")
                .accessibilityIdentifier("ap.segmentation.chatGPTWorkspaceHelp")
        }
        if let error {
            Text(error).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
    }

    private func cancelChecks() {
        signInTask?.cancel()
        error = nil
        cancelCodexCheck()
    }

    private func cancelCodexCheck() {
        codexCheck?.cancel()
        codexCheck = nil
        codexStatus = nil
    }

    private func checkCodexSignIn() {
        codexStatus = nil
        codexCheck = Task {
            guard let binary = await CodexWindowTransport.resolveBinaryPath() else {
                guard !Task.isCancelled else { return }
                codexStatus = CodexWindowTransport.binaryMissing
                codexCheck = nil
                return
            }
            let status: String
            do {
                try await CodexWindowTransport(binaryPath: binary).verifySignIn()
                status = "Codex CLI is signed in to ChatGPT."
            } catch WindowTransportError.fatal(let message) {
                status = message
            } catch {
                status = "Could not check the Codex CLI sign-in. Try again."
            }
            guard !Task.isCancelled else { return }
            codexStatus = status
            codexCheck = nil
        }
    }

    private func refreshAccountState() {
        routes = SegmentationRoutes.current()
        NotificationCenter.default.post(name: .apiKeyChanged, object: nil)
    }

    private func inspectSavedSignIn() {
        guard let credentials = ChatGPTAuth.shared.store.load() else {
            error = "Could not open the saved ChatGPT sign-in in the Keychain."
            return
        }
        error = nil
        routes.chatGPTAccount = credentials.isUsable ? (credentials.email ?? "ChatGPT account") : nil
        routes.chatGPTStale = !credentials.isUsable
    }

    private func signIn() {
        error = nil
        signingIn = true
        signInTask = Task {
            do {
                _ = try await ChatGPTAuth.shared.signIn(open: { url in
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                })
                try Task.checkCancellation()
                refreshAccountState()
                if !welcomeShown { showWelcome = true }
            } catch where Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            } catch {
                self.error = (error as? ChatGPTAuthError)?.description ?? error.localizedDescription
            }
            signingIn = false
        }
    }
}
