import SwiftUI
import VoiceCore

struct LanguageTab: View {
    @AppStorage(SettingsKeys.transcriptionLanguage) private var language = WhisperLanguage.auto
    @State private var vocabulary = Vocabulary.load()
    @State private var newTerm = ""
    @State private var heard = ""
    @State private var written = ""

    var body: some View {
        Form {
            Section("Spoken language") {
                Picker("Language", selection: $language) {
                    Text("Auto-detect").tag(WhisperLanguage.auto)
                    Divider()
                    ForEach(WhisperLanguage.all) { item in
                        Text(item.name).tag(item.code)
                    }
                }
            }
            Section("Custom vocabulary") {
                Text("Names and terms Voice should recognize. Put the most important first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(vocabulary.terms, id: \.self) { term in
                    HStack {
                        Text(term)
                        Spacer()
                        Button("Remove") {
                            vocabulary.terms.removeAll { $0 == term }
                        }
                    }
                }
                HStack {
                    TextField("Add a term, for example Kubernetes", text: $newTerm)
                        .onSubmit(addTerm)
                    Button("Add", action: addTerm)
                        .disabled(trimmed(newTerm).isEmpty)
                }
                if Licensing.tier == .free, vocabulary.terms.count > FeatureGate.freeVocabularyTerms {
                    Text("Free plan: only the first \(FeatureGate.freeVocabularyTerms) terms are used.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if vocabulary.promptTerms().count < Set(vocabulary.terms.map { $0.lowercased() }).count {
                    Text("Too long: only the first \(vocabulary.promptTerms().count) terms are used.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Section("Replacements (heard → write)") {
                ForEach(vocabulary.replacements.sorted { $0.key < $1.key }, id: \.key) { pair in
                    HStack {
                        Text("\(pair.key) → \(pair.value)")
                        Spacer()
                        Button("Remove") {
                            vocabulary.replacements[pair.key] = nil
                        }
                    }
                }
                HStack {
                    TextField("Heard", text: $heard)
                    TextField("Write", text: $written)
                        .onSubmit(addReplacement)
                    Button("Add", action: addReplacement)
                        .disabled(trimmed(heard).isEmpty || trimmed(written).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: vocabulary) { _, value in
            value.save()
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addTerm() {
        let term = trimmed(newTerm)
        let isKnown = vocabulary.terms.contains { $0.lowercased() == term.lowercased() }
        guard !term.isEmpty, !isKnown else {
            return
        }
        guard FeatureGate.allows(
            .customVocabulary,
            tier: Licensing.tier,
            usage: Usage(vocabularyTerms: vocabulary.terms.count)
        ) else {
            PaywallWindow.show(.vocabulary)
            return
        }
        vocabulary.terms.append(term)
        newTerm = ""
    }

    private func addReplacement() {
        let key = trimmed(heard).lowercased()
        let value = trimmed(written)
        guard !key.isEmpty, !value.isEmpty else {
            return
        }
        vocabulary.replacements[key] = value
        heard = ""
        written = ""
    }
}
