import ProcessorCore
import SwiftUI

extension AdvisorWizard.Step {
    var question: String {
        switch self {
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
            ForEach(AdvisorWizard.Step.allCases, id: \.self) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? Color.accentColor : Color.secondary.opacity(0.22))
                        .frame(height: 4)
                    Text(label(item))
                        .font(.callout.weight(item == step ? .semibold : .regular))
                        .foregroundStyle(item == step ? .primary : .secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Step \(step.rawValue + 1) of \(AdvisorWizard.Step.allCases.count), \(label(step))")
        .accessibilityIdentifier("ap.advisor.progress")
    }

    private func label(_ item: AdvisorWizard.Step) -> String {
        switch item {
        case .material: "1  Materials"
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

/// The recommendation follows the draft across steps and the estimate covers reading the batch.
struct AdvisorRecommendation: View {
    let suggestion: SetupReader.Suggestion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recommended reader").font(.caption).foregroundStyle(.secondary)
                Text(name)
                    .font(.callout.weight(.semibold))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: suggestion?.candidate.id)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let suggestion {
                let candidate = suggestion.candidate
                let accuracy = min(100, max(0, candidate.value))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Estimated accuracy").font(.caption).foregroundStyle(.secondary)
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
                VStack(alignment: .leading, spacing: 4) {
                    Text(suggestion.withinLimits ? "Estimated time & cost" : "Exceeds time limit")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("\(SettingsSheetWords.hours(candidate.hours)) · \(SettingsSolver.money(candidate.usd))")
                        .monospacedDigit()
                }
                .frame(minWidth: 132, alignment: .leading)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ap.advisor.liveRecommendation")
    }

    private var name: String {
        guard let suggestion else { return "No reader matches your setup and limits" }
        if let local = suggestion.local { return local.pick.displayName }
        let provider = suggestion.mode == .subscription ? .anthropic : suggestion.provider
        if let model = provider?.models.first(where: { $0.id == suggestion.modelID }) {
            return model.displayName
        }
        return suggestion.mode == .subscription ? "Claude Code" : suggestion.candidate.route.name
    }
}
