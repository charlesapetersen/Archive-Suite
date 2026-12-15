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

/// The estimate is for the single reader Setup can select. Advanced shows per-stage comparisons.
struct AdvisorRecommendation: View {
    let suggestion: SetupReader.Suggestion?
    let pages: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let suggestion {
                let c = suggestion.candidate
                Text(suggestion.local?.pick.displayName ?? c.route.name).font(.headline)
                Text("Estimated reading for \(SettingsSheetModel.count(pages, "page")) · \(SettingsSolver.money(c.usd)) · \(SettingsSheetWords.hours(c.hours))")
                if !suggestion.withinLimits {
                    Text("This reader exceeds your time limit.").font(.callout)
                }
            } else {
                Text("No reader recommendation within your limits").font(.headline)
                Text("Go back to adjust your limits, or choose a connection to set up.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ap.advisor.summary")
    }
}
