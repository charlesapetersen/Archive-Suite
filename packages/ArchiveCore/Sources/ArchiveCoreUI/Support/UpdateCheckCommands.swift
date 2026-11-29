import AppKit
import SwiftUI

/// User-initiated check for a newer release of the combined Archive Suite.
public struct UpdateCheckCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .help) {
            Divider()
            Button("Check for Updates…") {
                Task { await Self.checkForUpdates() }
            }
        }
    }

    @MainActor private static var checking = false

    @MainActor
    private static func checkForUpdates() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }

        let alert = NSAlert()
        var page: URL?
        do {
            let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            switch try await SuiteReleaseCheck.check(installedVersion: installed) {
            case .update(let version, let url):
                alert.messageText = "Archive Suite \(version) is available"
                alert.informativeText = "Open the GitHub release page for release notes and downloads."
                alert.addButton(withTitle: "Open Release Page")
                alert.addButton(withTitle: "Cancel")
                page = url
            case .current:
                alert.messageText = "You’re up to date"
                alert.informativeText = "Archive Suite \(installed) is installed."
            case .noRelease:
                alert.messageText = "No newer release is available"
                alert.informativeText = "GitHub has no published Archive Suite release for this build."
            }
        } catch SuiteReleaseCheck.CheckError.invalidInstalledVersion {
            alert.messageText = "Couldn’t Check for Updates"
            alert.informativeText = "This build’s version couldn’t be read."
        } catch let error as URLError where error.code == .notConnectedToInternet {
            alert.messageText = "You’re Offline"
            alert.informativeText = "Connect to the internet and try checking for updates again."
        } catch {
            alert.messageText = "Couldn’t Check for Updates"
            alert.informativeText = "The release information from GitHub is unavailable. Try again later."
        }

        if page == nil { alert.addButton(withTitle: "OK") }
        if alert.runModal() == .alertFirstButtonReturn, let page {
            NSWorkspace.shared.open(page)
        }
    }
}
