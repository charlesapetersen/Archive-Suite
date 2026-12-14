import ProcessorCore
import SwiftUI

/// Edit just the writing questions. Leave previously measured mixes and
/// multi-script answers intact until someone explicitly replaces them.
struct QuickStartMaterial {
    var answers: CollectionInterviewAnswers
    private let initial: CollectionInterviewAnswers
    var from: String
    var to: String

    init(_ layer: SettingsLayer) {
        answers = CollectionInterviewAnswers(resolver: SettingsResolver(general: layer), own: layer)
        initial = answers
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
        guard writing != initial else { return }
        var edited = writing
        edited.touch(.mix)
        edited.touch(.verticalText)
        var draft = layer
        edited.apply(to: &draft)
        for key in CollectionInterviewAnswers.mixGroup + [.verticalText] {
            layer.entries[key.rawValue] = draft.entries[key.rawValue]
        }
    }
}

struct QuickStartWritingView: View {
    @Binding var material: QuickStartMaterial
    let choice: QuickStartChoice?
    let offersLocalModels: Bool

    var warning: String? {
        material.writing.writingProfile.warning(for: choice, offersLocalModels: offersLocalModels)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("What writing will you read?").font(.headline)
            HStack {
                WritingPicker(catalog: .language, answers: $material.answers, prefix: "ap.quickStart")
                WritingPicker(catalog: .script, answers: $material.answers, prefix: "ap.quickStart")
            }
            HStack {
                Text("Years")
                TextField("From", text: $material.from).frame(width: 65)
                    .accessibilityIdentifier("ap.quickStart.from")
                Text("–")
                TextField("To", text: $material.to).frame(width: 65)
                    .accessibilityIdentifier("ap.quickStart.to")
                Spacer()
                Toggle("Vertical text", isOn: $material.answers.verticalText)
                    .accessibilityIdentifier("ap.quickStart.vertical")
            }
            if !material.valid {
                Text("Enter years from 1 to 9999 or leave them blank.").foregroundStyle(.red)
            } else if let warning {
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
