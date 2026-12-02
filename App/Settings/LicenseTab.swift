import SwiftUI
import VoiceCore

struct LicenseTab: View {
    @ObservedObject private var licensing = Licensing.shared
    @State private var typedKey = ""
    @State private var message: String?

    private var hasKey: Bool {
        licensing.status != .notActivated
    }

    var body: some View {
        Form {
            Section("Plan") {
                Text(licensing.statusLine)
                if licensing.tier == .free {
                    Text("Free: 5 meetings a month, clean dictation, 10 vocabulary terms. "
                        + "Pro adds unlimited meetings, Email and Bullets modes, "
                        + "and cloud AI with your own key.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Buy Pro") {
                        licensing.buy()
                    }
                    .disabled(licensing.checkoutURL == nil)
                }
            }
            Section("License key") {
                if hasKey {
                    HStack {
                        Button("Deactivate on this Mac") {
                            run { await licensing.deactivate() }
                        }
                        Button("Check again") {
                            run {
                                await licensing.refresh(force: true)
                                return nil
                            }
                        }
                    }
                    .disabled(licensing.isBusy)
                } else {
                    HStack {
                        TextField("License key", text: $typedKey)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(activate)
                        Button("Activate", action: activate)
                            .disabled(isKeyEmpty || licensing.isBusy || !licensing.isConfigured)
                    }
                }
                if licensing.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if !licensing.isConfigured {
                    Text("This build has no store details, so keys cannot be activated.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Activating sends the key and this Mac's model to Dodo Payments. Nothing else is sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var isKeyEmpty: Bool {
        typedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func activate() {
        guard !isKeyEmpty else {
            return
        }
        let key = typedKey
        run {
            let error = await licensing.activate(key)
            if error == nil {
                typedKey = ""
            }
            return error
        }
    }

    private func run(_ work: @escaping @MainActor () async -> String?) {
        message = nil
        Task {
            message = await work()
        }
    }
}
