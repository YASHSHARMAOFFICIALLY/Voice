import SwiftUI
import VoiceCore

/// Download state of the models shown in Settings → Models.
@MainActor
final class ModelsTabModel: ObservableObject {
    /// Download progress (0…1) by model ID.
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var totalBytes: Int64 = 0
    @Published var message: String?
    /// Bumped to re-read what is on disk.
    @Published private(set) var revision = 0

    let models = AppServices.shared.models
    private let paths = AppServices.shared.paths
    private var tasks: [String: Task<Void, Never>] = [:]

    func refresh() {
        revision += 1
        let directory = paths.modelsDir
        Task.detached(priority: .utility) {
            let bytes = DiskUsage.bytes(at: directory)
            await MainActor.run { self.totalBytes = bytes }
        }
    }

    func download(_ variant: WhisperVariant) {
        run(variant.id) { [models] report in
            try await models.download(variant, progress: report)
        }
    }

    func download(_ variant: LLMVariant) {
        run(variant.id) { [models] report in
            try await models.downloadLLM(variant, progress: report)
        }
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
    }

    func delete(_ variant: WhisperVariant) {
        guard variant != models.selectedVariant else {
            message = "\(variant.displayName) is the model in use. Choose another model first."
            return
        }
        perform { try models.delete(variant) }
    }

    func delete(_ variant: LLMVariant) {
        guard variant != models.selectedLLMVariant else {
            message = "\(variant.displayName) is the model in use. Choose another model first."
            return
        }
        perform { try models.deleteLLM(variant) }
    }

    func use(_ variant: WhisperVariant) {
        models.selectedVariant = variant
        refresh()
    }

    func use(_ variant: LLMVariant) {
        models.selectedLLMVariant = variant
        refresh()
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    private func run(
        _ id: String,
        _ download: @escaping (@escaping @Sendable (Double) -> Void) async throws -> URL
    ) {
        guard tasks[id] == nil else {
            return
        }
        progress[id] = 0
        tasks[id] = Task {
            do {
                _ = try await download { value in
                    Task { @MainActor in
                        if self.progress[id] != nil {
                            self.progress[id] = value
                        }
                    }
                }
            } catch is CancellationError {
                // Stopped by the user; the partial files are reused next time.
            } catch {
                message = "Download failed: \(error.localizedDescription)"
            }
            progress[id] = nil
            tasks[id] = nil
            refresh()
        }
    }
}

struct ModelsTab: View {
    @StateObject private var model = ModelsTabModel()
    @AppStorage(SettingsKeys.keepModelWarmMinutes) private var warmMinutes = 15

    var body: some View {
        Form {
            Section("Speech models (Whisper)") {
                ForEach(WhisperVariant.selectable) { variant in
                    ModelRow(
                        name: variant.displayName,
                        size: variant.formattedSize,
                        isDownloaded: model.models.isDownloaded(variant),
                        isInUse: model.models.selectedVariant == variant,
                        progress: model.progress[variant.id],
                        download: { model.download(variant) },
                        cancel: { model.cancel(variant.id) },
                        delete: { model.delete(variant) },
                        use: { model.use(variant) }
                    )
                }
            }
            Section("Notes models (run on this Mac)") {
                ForEach(LLMVariant.all) { variant in
                    ModelRow(
                        name: variant.displayName,
                        size: variant.formattedSize,
                        isDownloaded: model.models.isLLMDownloaded(variant),
                        isInUse: model.models.selectedLLMVariant == variant,
                        progress: model.progress[variant.id],
                        download: { model.download(variant) },
                        cancel: { model.cancel(variant.id) },
                        delete: { model.delete(variant) },
                        use: { model.use(variant) }
                    )
                }
            }
            Section {
                LabeledContent("Models on disk", value: DiskUsage.formatted(model.totalBytes))
                Stepper(
                    "Keep dictation model warm for \(warmMinutes) min",
                    value: $warmMinutes,
                    in: 1...120
                )
            }
        }
        .formStyle(.grouped)
        .id(model.revision)
        .onAppear(perform: model.refresh)
        .alert("Models", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}

private struct ModelRow: View {
    let name: String
    let size: String
    let isDownloaded: Bool
    let isInUse: Bool
    let progress: Double?
    let download: () -> Void
    let cancel: () -> Void
    let delete: () -> Void
    let use: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let progress {
                ProgressView(value: progress)
                    .frame(width: 100)
                Button("Cancel", action: cancel)
            } else if isDownloaded {
                if !isInUse {
                    Button("Use", action: use)
                }
                Button("Delete", role: .destructive, action: delete)
            } else {
                Button("Download", action: download)
            }
        }
    }

    private var status: String {
        if let progress {
            return "\(size) · downloading \(Int(progress * 100))%"
        }
        if isDownloaded {
            return isInUse ? "\(size) · in use" : "\(size) · downloaded"
        }
        return isInUse ? "\(size) · selected, not downloaded" : "\(size) · not downloaded"
    }
}
