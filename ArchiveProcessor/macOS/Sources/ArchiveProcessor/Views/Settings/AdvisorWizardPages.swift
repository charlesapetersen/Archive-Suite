import ProcessorCore
import SwiftUI

extension AdvisorWizard.Step {
    var question: String {
        switch self {
        case .writing: "Dates, Languages & Scripts"
        case .material: "Your Materials"
        case .limits: "Budget, Time & Priority"
        case .review: "Recommended Setup"
        case .connection: "Storage & Connections"
        case .features: "Features"
        }
    }
}

struct AdvisorProgress: View {
    let step: AdvisorWizard.Step

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AdvisorWizard.Step.allCases.filter { $0 != .material }, id: \.self) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(item.number <= step.number ? Color.accentColor : Color.secondary.opacity(0.22))
                        .frame(height: 4)
                    Text(label(item))
                        .font(.callout.weight(item.number == step.number ? .semibold : .regular))
                        .foregroundStyle(item.number == step.number ? .primary : .secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Step \(step.number) of \(AdvisorWizard.Step.features.number), \(step.question)")
        .accessibilityIdentifier("ap.advisor.progress")
    }

    private func label(_ item: AdvisorWizard.Step) -> String {
        switch item {
        case .writing, .material: "1  Collection"
        case .limits: "2  Limits"
        case .review: "3  Recommendation"
        case .connection: "4  Model setup"
        case .features: "5  Features"
        }
    }
}

struct AdvisorScriptChoices: View {
    @Binding var answers: CollectionInterviewAnswers

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WritingPicker(catalog: .script, answers: $answers, prefix: "ap.advisor")
                .frame(maxWidth: 420)
            let scripts = answers.selectedScripts.filter { !$0.isLatinForm }
            if !scripts.isEmpty {
                Text("Approximate share of pages in each script").font(.callout)
                ForEach(scripts, id: \.rawValue) { script in
                    HStack {
                        Text(script.label)
                        Spacer()
                        TextField(script.label, value: Binding(
                            get: { answers.scriptShares[script] ?? 0 },
                            set: { value in
                                answers.scriptShares[script] = value > 0 ? min(100, value) : nil
                                answers.touch(.scripts)
                                answers.touch(.mix)
                            }), format: .number.precision(.fractionLength(0...1)))
                            .labelsHidden().textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing).frame(width: 60)
                            .accessibilityIdentifier("ap.advisor.share.script.\(script.rawValue)")
                        Text("%")
                    }
                    .frame(maxWidth: 420)
                }
            }
        }
    }
}

struct AdvisorMaterialChoices: View {
    @Binding var draft: SettingsAdvisor.Draft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose one or more kinds for a rough estimate, or let this Mac check a sample.")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { choice(.handwritten, "Handwritten letters and notes"); choice(.typewritten, "Typewritten pages") }
                GridRow { choice(.printed, "Printed pages"); choice(.mixed, "Typing with handwritten notes") }
                GridRow { choice(.forms, "Forms and tables"); choice(.registers, "Registers and ledgers") }
                GridRow { choice(.newspapers, "Newspaper pages"); choice(.clippings, "Clippings") }
            }
            Text("Choosing several kinds gives each an equal share. You can adjust the percentages in Advanced.")
                .font(.callout).foregroundStyle(.primary.opacity(0.78))
        }
    }

    private func choice(_ kind: PageKindName, _ title: String) -> some View {
        let selected = draft.answers.documentKindShares[kind.rawValue] != nil
        return Button {
            draft.toggleKind(kind.rawValue)
        } label: {
            HStack {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(selected ? Color.accentColor.opacity(0.09) : Color.secondary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("ap.advisor.kind.\(kind.rawValue)")
    }
}

struct AdvisorPrivacyBanner: View {
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Keep pages on this Mac", systemImage: "lock.shield")
                    .font(.headline)
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("ap.advisor.staysOnMac")
            Text("Turn on to use readers that keep page images on this Mac. Turn off to allow readers that send page images to a subscription or API provider.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct AdvisorReadingPlans: View {
    let options: [SetupReader.Suggestion]
    let recommended: String?
    let selected: String?
    var missingRouteTable: Bool = false
    let select: (SetupReader.Suggestion) -> Void

    var body: some View {
        let ordered = options.sorted {
            ($0.candidate.hours, -$0.candidate.value, $0.candidate.usd, $0.planID)
                < ($1.candidate.hours, -$1.candidate.value, $1.candidate.usd, $1.planID)
        }
        let best = ordered.max { $0.candidate.value < $1.candidate.value }?.planID
        let lowest = ordered.min { $0.candidate.usd < $1.candidate.usd }?.planID
        VStack(alignment: .leading, spacing: 8) {
            Text("Reading plans").font(.headline).accessibilityAddTraits(.isHeader)
            if missingRouteTable {
                Text("The measured figures are missing from this build. Choose a reader below, or go back to adjust your settings.")
                    .font(.callout)
                    .accessibilityIdentifier("ap.advisor.missingRouteTable")
            } else if ordered.isEmpty {
                Text("No measured reading plan fits your limits. Go back to change them, or choose a reader below.")
                    .font(.callout)
            }
            // Per-kind figures add each reader's score for its kind; a misjudged page's loss is not counted.
            if ordered.contains(where: { $0.kindSummary != nil }) {
                Text("These estimates assume each page goes to the reader chosen for its kind. "
                     + "Some pages are misjudged, so the actual accuracy can be a little lower.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.readingPlanRoutingNote")
            }
            ForEach(ordered, id: \.planID) { option in
                let chosen = option.planID == selected
                let title = label(for: option, fastest: ordered.first?.planID, best: best, lowest: lowest)
                Button {
                    select(option)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).fontWeight(.semibold)
                            Text("\(SettingsSolver.num(option.candidate.value))% estimated accuracy · " + option.figures)
                                .monospacedDigit()
                            Text(option.kindSummary ?? "All pages — " + option.name)
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(chosen ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("ap.advisor.readingPlan." + option.planID)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.advisor.readingFrontier")
    }

    private func label(for option: SetupReader.Suggestion, fastest: String?, best: String?, lowest: String?) -> String {
        let id = option.planID
        var labels: [String] = []
        if id == recommended { labels.append("Recommended") }
        if options.count > 1 {
            if id == fastest { labels.append("Fastest") }
            if id == best { labels.append("Most accurate") }
            if id == lowest, options.contains(where: { $0.candidate.usd > option.candidate.usd }) {
                labels.append("Lowest cost")
            }
        }
        return labels.isEmpty ? "Speed and accuracy trade-off" : labels.joined(separator: " · ")
    }
}

/// The recommendation follows the draft across steps and the estimate covers reading the batch.
struct AdvisorRecommendation: View {
    let suggestion: SetupReader.Suggestion?
    let name: String
    let mode: QuickStartChoice?
    let limit: Double?
    let storage: LocalAIPlan?
    var storageLimit: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion?.kindSummary == nil ? "Reader" : "Default reader").font(.caption).foregroundStyle(.secondary)
                Text(name)
                    .font(.callout.weight(.semibold))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: suggestion?.candidate.id)
                if let storage {
                    let additional = storage.selected.filter { $0.reader != nil && $0.reader != suggestion?.local }.count
                    let figures = [storageLimit.map { "\($0.formatted()) GB limit" },
                                   "\(LocalAIDownload.size(storage.downloadMB)) to add",
                                   additional > 0 ? "\(additional) other \(additional == 1 ? "reader" : "readers")" : nil]
                    Text(figures.compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let summary = suggestion?.kindSummary {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let suggestion {
                let candidate = suggestion.candidate
                let accuracy = min(100, max(0, candidate.value))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Estimated reading accuracy").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            Capsule().fill(Color.accentColor)
                                .frame(width: 72 * accuracy / 100)
                        }
                        .frame(width: 72, height: 5)
                        .accessibilityHidden(true)
                        Text((accuracy / 100).formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Estimated processing time & cost").font(.caption).foregroundStyle(.secondary)
                Text(suggestion?.figures ?? mode.map(SetupReader.unknownFigures(for:)) ?? "No estimate within your limits")
                    .monospacedDigit()
                if suggestion?.withinLimits == false || limit != nil {
                    let limitText = limit.map { "Weekly limit \($0.formatted())%" }
                    Text([suggestion?.withinLimits == false ? "Outside your limits" : nil, limitText]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 132, alignment: .leading)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ap.advisor.liveRecommendation")
    }

}
