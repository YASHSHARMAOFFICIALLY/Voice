import AppKit
import SwiftUI
import VoiceCore

enum StorageMaintenance {
    /// Deletes audio older than the retention setting. Runs when the setting changes.
    static func applyRetention() {
        let services = AppServices.shared
        guard let store = services.meetings else {
            return
        }
        let paths = services.paths
        Task.detached(priority: .utility) {
            do {
                try RetentionPolicy.load().apply(store: store, paths: paths)
            } catch {
                Log.storage.error("Retention failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static var timer: Timer?

    /// Archives finished recordings and applies retention now, then every 24 hours.
    @MainActor
    static func start() {
        runJob()
        let timer = Timer.scheduledTimer(withTimeInterval: StorageJob.interval, repeats: true) { _ in
            runJob()
        }
        timer.tolerance = 600
        Self.timer = timer
    }

    private static func runJob() {
        let services = AppServices.shared
        guard let store = services.meetings else {
            return
        }
        let job = StorageJob(paths: services.paths, store: store)
        Task.detached(priority: .background) {
            do {
                _ = try job.run()
            } catch {
                Log.storage.error("Storage job failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The open database and loaded models point at the old folder, so the app starts again.
    @MainActor
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}

@MainActor
final class StorageTabModel: ObservableObject {
    @Published private(set) var usedBytes: Int64 = 0
    @Published private(set) var moveProgress: Double?
    @Published var message: String?

    let paths = AppServices.shared.paths

    var isIdle: Bool {
        MeetingController.shared.state == .idle
    }

    func refresh() {
        let root = paths.root
        Task.detached(priority: .utility) {
            let bytes = DiskUsage.bytes(at: root)
            await MainActor.run { self.usedBytes = bytes }
        }
    }

    func chooseFolder() {
        guard isIdle else {
            message = "Stop the recording and wait for it to finish processing first."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Move Data Here"
        guard panel.runModal() == .OK, let folder = panel.url else {
            return
        }
        move(to: folder)
    }

    private func move(to folder: URL) {
        let source = paths.root
        moveProgress = 0
        Task.detached(priority: .userInitiated) {
            do {
                try DataMover().move(from: source, to: folder) { value in
                    Task { @MainActor in self.moveProgress = value }
                }
                await MainActor.run { StorageMaintenance.relaunch() }
            } catch {
                await MainActor.run {
                    self.moveProgress = nil
                    self.message = error.localizedDescription
                }
            }
        }
    }

    func deleteEverything() {
        guard isIdle else {
            message = "Stop the recording and wait for it to finish processing first."
            return
        }
        let files = FileManager.default
        for item in (try? files.contentsOfDirectory(at: paths.root, includingPropertiesForKeys: nil)) ?? [] {
            try? files.removeItem(at: item)
        }
        Log.storage.notice("All data deleted by the user")
        StorageMaintenance.relaunch()
    }
}

struct StorageTab: View {
    @StateObject private var model = StorageTabModel()
    @AppStorage(SettingsKeys.audioRetentionDays) private var retentionDays = 0
    @State private var confirmDelete = false
    @State private var confirmDeleteAgain = false

    var body: some View {
        Form {
            Section("Data folder") {
                Text(model.paths.root.path)
                    .font(.callout)
                    .textSelection(.enabled)
                if let progress = model.moveProgress {
                    ProgressView("Moving…", value: progress)
                } else {
                    HStack {
                        Button("Change…", action: model.chooseFolder)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.paths.root])
                        }
                    }
                }
                LabeledContent("Disk usage", value: DiskUsage.formatted(model.usedBytes))
                Text("Moving copies everything, checks the copy, then restarts Voice.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Audio retention") {
                Picker("Delete audio", selection: $retentionDays) {
                    Text("Never").tag(0)
                    Text("After 7 days").tag(7)
                    Text("After 30 days").tag(30)
                    Text("After 90 days").tag(90)
                }
                Text("Transcripts and notes are always kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Delete All Data…", role: .destructive) {
                    confirmDelete = true
                }
                .disabled(model.moveProgress != nil)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.refresh)
        .onChange(of: retentionDays) { _, _ in
            StorageMaintenance.applyRetention()
        }
        .alert("Delete all data?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Continue", role: .destructive) {
                confirmDeleteAgain = true
            }
        } message: {
            Text("This removes every meeting, recording, transcript, dictation and downloaded model.")
        }
        .alert("This cannot be undone", isPresented: $confirmDeleteAgain) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Everything", role: .destructive, action: model.deleteEverything)
        } message: {
            Text("Voice will delete \(DiskUsage.formatted(model.usedBytes)) and restart.")
        }
        .alert("Storage", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
