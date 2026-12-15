import SwiftUI

/// Report the limits the Advisor actually resolves for this scope. Nothing here
/// solves routes or writes preferences while Process Files is redrawing.
extension SettingsResolver {
    var advisorSummary: String {
        var parts: [String] = []
        if resolve(.staysOnMac).value.bool == true { parts.append("On this Mac") }
        if let cap = batchSpendingCapUSD {
            parts.append(cap == 0 ? "$0 budget" : CostEstimate.money(cap) + "/batch")
        }
        if let monthlyLimitUSD { parts.append(CostEstimate.money(monthlyLimitUSD) + "/month") }
        if batchSpendingCapUSD == nil && monthlyLimitUSD == nil { parts.append("No spending limit") }
        parts.append(SettingsKey.hours.describe(resolve(.hours).value))
        return parts.joined(separator: " · ")
    }
}

struct WorkflowCard: View {
    let title: String
    let summary: String
    let symbol: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold))
                    Text(summary).font(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(9)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .help(summary)
    }
}

struct SidebarWorkflowCards: View {
    let output: URL?
    let reader: String
    let openAdvisor: () -> Void
    @ObservedObject private var store = SettingsLayerStore.shared
    @State private var collection: CollectionSettingsDocument?

    var body: some View {
        let resolver = store.resolver(for: collection)
        WorkflowCard(title: "Setup Wizard", summary: "\(reader) · \(resolver.advisorSummary)",
                     symbol: "slider.horizontal.3", identifier: "ap.ocr.advisor", action: openAdvisor)
        .onChange(of: output, initial: true) { _, _ in reload() }
        .onChange(of: store.collectionRevision) { _, _ in reload() }
    }

    private func reload() {
        if let output, case .document(let doc) = CollectionSettingsFile.read(in: output) { collection = doc }
        else { collection = nil }
    }
}
