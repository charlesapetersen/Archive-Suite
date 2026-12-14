import ProcessorCore
import SwiftUI

extension AdvisorWizard.Step {
    var question: String {
        switch self {
        case .material: "What kinds of pages do you have?"
        case .writing: "How are the pages written?"
        case .limits: "What fits your budget and schedule?"
        case .review: "Your recommendation"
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
        case .material: "1  Pages"
        case .writing: "2  Writing"
        case .limits: "3  Limits"
        case .review: "4  Review"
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

/// All figures come from the live model. Never compare a reader's list price
/// per thousand to the cost of the proposed whole job.
struct AdvisorRecommendation: View {
    let model: SettingsSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reading = model.cards.first(where: { $0.id == "reading" }) {
                comparison(reading)
            }
            Divider()
            Text("Estimate for \(SettingsSheetModel.count(model.answers.pages, "page"))").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(model.totals.filter { $0.id != "plan" || $0.value == "In use" }) { total in
                    GridRow {
                        Text(total.label)
                        Text(total.value).fontWeight(.semibold).monospacedDigit()
                        if let detail = total.detail {
                            Text(detail).font(.callout).foregroundStyle(.primary.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .accessibilityIdentifier("ap.advisor.totals")
            SheetDisclosure("Document grouping, dates and names", identifier: "ap.advisor.otherStages") {
                ForEach(model.cards.filter { $0.id != "reading" }) { card in
                    Text(card.title).fontWeight(.medium)
                    Text(card.routeName).fixedSize(horizontal: false, vertical: true)
                    if let note = card.runsNow, card.apply == nil { Text(note) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.advisor.summary")
    }

    private func comparison(_ card: SettingsSheetModel.Card) -> some View {
        let comparison = SettingsAdvisor.ReadingComparison(model)
        return VStack(alignment: .leading, spacing: 8) {
            if SettingsAdvisor.noReadingMatch(model) {
                Label("No suitable reader for these pages", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                if SettingsAdvisor.missingHandwritingReader(model) {
                    Text("These pages are handwritten. The current choices would skip all of them. Try a downloaded reader in Settings › Models or a cloud reader in Accounts.")
                } else {
                    Text("Review your limits or check the available readers in Advanced.")
                }
                Text("Save answers keeps your current reader.").font(.callout)
            } else {
                Text(card.isCustom ? "Your chosen reader" : "Reading the text").font(.headline)
                Text(card.routeName).font(.title3.weight(.semibold))
                if let figure = comparison.figure {
                    Text("On similar test pages · \(figure) · \(card.cost)")
                }
                if let detail = comparison.detail {
                    Text(detail).font(.callout)
                }
                ForEach(card.parts.filter(\.warning)) { part in
                    if part.id == "handwritten" && SettingsAdvisor.missingHandwritingReader(model) {
                        Label("Handwritten pages will be skipped. They need a downloaded reader or a cloud reader.",
                              systemImage: "exclamationmark.triangle")
                    } else {
                        Label("\(part.label) — \(part.figure)", systemImage: "exclamationmark.triangle")
                    }
                }
            }
            if case .readingByPlan = card.apply, let note = card.runsNow {
                Text(note)
            } else if let warning = card.apply == nil ? card.runsNow : card.readingWarning {
                Text(warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.advisor.comparison")
    }
}
