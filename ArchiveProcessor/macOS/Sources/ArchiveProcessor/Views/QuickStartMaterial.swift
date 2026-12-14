import ProcessorCore
import SwiftUI

/// Edit just the writing questions. Leave previously measured mixes and
/// multi-script answers intact until someone explicitly replaces them.
struct QuickStartMaterial {
    var answers: CollectionInterviewAnswers
    var changed = false
    var from: String
    var to: String

    init(_ layer: SettingsLayer) {
        answers = CollectionInterviewAnswers(resolver: SettingsResolver(general: layer), own: layer)
        from = answers.periodFrom.map(String.init) ?? ""
        to = answers.periodTo.map(String.init) ?? ""
    }

    var valid: Bool {
        [from, to].allSatisfy { $0.isEmpty || (1...9999).contains(Int($0) ?? 0) }
    }

    var writing: CollectionInterviewAnswers {
        var result = answers
        result.periodFrom = Int(from)
        result.periodTo = Int(to)
        return result
    }

    func apply(to layer: inout SettingsLayer) {
        guard changed || writing != answers else { return }
        var edited = writing
        edited.touch(.mix)
        edited.touch(.verticalText)
        var draft = layer
        edited.apply(to: &draft)
        for key in CollectionInterviewAnswers.mixGroup + [.verticalText] {
            layer.entries[key.rawValue] = draft.entries[key.rawValue]
        }
    }

    var script: CollectionScript? {
        let scripts = answers.scriptShares.filter { $0.value > 0 }
        if scripts.isEmpty && answers.latinForms.isEmpty { return .latin }
        if scripts.isEmpty && answers.latinForms.count == 1 { return answers.latinForms.first }
        if scripts.count == 1, scripts.first?.value == 100, answers.latinForms.isEmpty { return scripts.first?.key }
        return nil
    }

    mutating func choose(_ script: CollectionScript) {
        answers.latinForms = script == .fraktur || script == .kurrent ? [script] : []
        answers.scriptShares = script.isLatinForm ? [:] : [script: 100]
        changed = true
    }
}

struct QuickStartWritingView: View {
    @Binding var material: QuickStartMaterial

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("What writing will you read?").font(.headline)
            HStack {
                Picker("Language", selection: Binding(
                    get: { material.answers.languages.count > 1 ? "mixed" : material.answers.languages.first ?? "" },
                    set: { code in
                        material.answers.languages = code.isEmpty ? [] : [code]
                        material.changed = true
                    })) {
                    Text("Any language").tag("")
                    if material.answers.languages.count > 1 { Text("Several languages").tag("mixed") }
                    ForEach(CollectionInterviewAnswers.languageChoices, id: \.code) { Text($0.label).tag($0.code) }
                }
                .labelsHidden().frame(width: 147)
                .accessibilityIdentifier("ap.quickStart.language")
                Picker("Script", selection: Binding(
                    get: { material.script },
                    set: { if let script = $0 { material.choose(script) } })) {
                    if material.script == nil { Text("Mixed scripts").tag(CollectionScript?.none) }
                    ForEach(CollectionScript.allCases, id: \.self) { script in
                        Text(script == .latin ? "Latin alphabet" : script.label).tag(Optional(script))
                    }
                }
                .labelsHidden().frame(maxWidth: .infinity)
                .accessibilityIdentifier("ap.quickStart.script")
            }
            HStack {
                Text("Years")
                TextField("From", text: $material.from).frame(width: 65)
                    .accessibilityIdentifier("ap.quickStart.from")
                Text("–")
                TextField("To", text: $material.to).frame(width: 65)
                    .accessibilityIdentifier("ap.quickStart.to")
                Spacer()
                Toggle("Vertical text", isOn: Binding(get: { material.answers.verticalText }, set: {
                    material.answers.verticalText = $0
                    material.changed = true
                }))
                .accessibilityIdentifier("ap.quickStart.vertical")
            }
            if !material.valid {
                Text("Enter years from 1 to 9999 or leave them blank.").foregroundStyle(.red)
            } else if let warning = material.writing.writingProfile.visionWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.quickStart.warning")
            }
        }
    }
}

extension QuickStartDownloads.Model {
    var pageModel: ManagedOCRModel? {
        switch self {
        case .qwen9: .qwen35_9B
        case .qwenVL: .qwen3VL8B
        case .lightOn: .lightOnOCR3_4B
        case .ovis: .ovisOCR3
        case .itemFields: nil
        }
    }

    var model: LocalModelSupervisor.Model { pageModel?.model ?? LocalModelSupervisor.qwen35_4b }

    var label: String {
        switch self {
        case .ovis: model.name + " (individual pages)"
        case .itemFields: model.name + " (publication dates)"
        default: model.name
        }
    }
}
