import SwiftUI
import AppKit

/// Sign in with ChatGPT under the segmentation chooser (W36.seg-opt-siwc), shown when the chosen approach has a
/// ChatGPT voter. OpenAI's UI rules (https://developers.openai.com/siwc/ui-ux-guidelines): the button reads
/// "Continue with ChatGPT"; while the plan powers the requests the app says "Using ChatGPT plan" beside a "Manage
/// usage" link to ChatGPT's settings; a welcome is shown on the first sign-in only.
struct ChatGPTPlanControls: View {
    @Binding var routes: SegmentationRoutes
    var canInspectSavedSignIn = false
    @AppStorage(DefaultsKeys.segmentationChatGPTRoute) private var routeRaw = ChatGPTRoute.apiKey.rawValue
    @AppStorage(DefaultsKeys.chatGPTPlanWelcomeShown) private var welcomeShown = false

    @State private var signingIn = false
    @State private var signInTask: Task<Void, Never>?
    @State private var error: String?
    @State private var showWelcome = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if routes.offersChatGPTRouteChoice {
                Picker("ChatGPT connection", selection: $routeRaw) {
                    Text(routes.hasChatGPTPlan && !routes.hasOpenAIKey ? "Automatic" : "By API key")
                        .tag(ChatGPTRoute.apiKey.rawValue)
                    Text("By your ChatGPT plan").tag(ChatGPTRoute.plan.rawValue)
                    if routes.offersCodexRoute {
                        Text("Through Codex CLI").tag(ChatGPTRoute.codexCLI.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .accessibilityIdentifier("ap.segmentation.chatGPTRoute")
            }
            if routes.chatGPTUsesCodex {
                Text("Document breaks use the ChatGPT account signed in to Codex CLI.")
                    .font(.caption)
                    .accessibilityIdentifier("ap.segmentation.usingCodex")
            }
            if let account = routes.chatGPTAccount {
                HStack(spacing: 8) {
                    if routes.chatGPTByPlan {
                        Label("Using ChatGPT plan", systemImage: "checkmark.seal")
                            .font(.caption)
                            .accessibilityIdentifier("ap.segmentation.usingChatGPTPlan")
                    }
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
                Text("A university or organization workspace may block this sign-in. If your workspace allows it, use Codex CLI for document breaks or an institutional API gateway for reading pages.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.segmentation.chatGPTWorkspaceHelp")
            }
            if let error {
                Text(error).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: routeRaw) { _, raw in
            routes.chatGPTRoute = ChatGPTRoute(rawValue: raw) ?? .apiKey
            NotificationCenter.default.post(name: .apiKeyChanged, object: nil)
        }
        // A sign-in left waiting when the view goes away would hold the loopback port for its whole timeout.
        .onDisappear { signInTask?.cancel() }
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
