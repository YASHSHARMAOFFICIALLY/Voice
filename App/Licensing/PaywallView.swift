import AppKit
import SwiftUI
import VoiceCore

/// Why the paywall is shown.
enum PaywallReason: Equatable {
    case meetingQuota
    case rewriteModes
    case cloudAI
    case vocabulary

    var title: String {
        switch self {
        case .meetingQuota:
            return "You have used this month's 5 free meetings"
        case .rewriteModes:
            return "Email and Bullets modes are part of Pro"
        case .cloudAI:
            return "Cloud AI with your own key is part of Pro"
        case .vocabulary:
            return "The free plan holds 10 vocabulary terms"
        }
    }

    var detail: String {
        switch self {
        case .meetingQuota:
            return "Free recordings start again on the 1st. Pro has no limit. "
                + "Your earlier meetings stay available either way."
        case .rewriteModes:
            return "Clean and Raw dictation stay free and unlimited."
        case .cloudAI:
            return "Notes written on this Mac stay free."
        case .vocabulary:
            return "Pro has no limit on names and terms."
        }
    }
}

struct PaywallView: View {
    let reason: PaywallReason
    let close: () -> Void

    @ObservedObject private var licensing = Licensing.shared
    @State private var isEnteringKey = false
    @State private var typedKey = ""
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(reason.title)
                .font(.headline)
            Text(reason.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if isEnteringKey {
                TextField("License key", text: $typedKey)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(activate)
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            HStack {
                Button("Not now", action: close)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isEnteringKey {
                    Button("Activate", action: activate)
                        .keyboardShortcut(.defaultAction)
                        .disabled(typedKey.isEmpty || licensing.isBusy || !licensing.isConfigured)
                } else {
                    Button("Enter key") {
                        isEnteringKey = true
                    }
                    Button("Buy") {
                        licensing.buy()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(licensing.checkoutURL == nil)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func activate() {
        message = nil
        let key = typedKey
        Task {
            message = await licensing.activate(key)
            if message == nil {
                close()
            }
        }
    }
}

/// The paywall as a small window: the app has no main window to attach a sheet to.
@MainActor
enum PaywallWindow {
    private static var window: NSWindow?

    static func show(_ reason: PaywallReason) {
        window?.close()
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Voice Pro"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PaywallView(reason: reason) {
            PaywallWindow.window?.close()
        })
        window.setContentSize(window.contentView?.fittingSize ?? NSSize(width: 420, height: 180))
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Email and Bullets are Pro. Picking one on the free plan shows the paywall and keeps Clean.
@MainActor
enum DictationModeGate {
    /// A picker binding that refuses the Pro modes on the free plan.
    static func gated(_ stored: Binding<String>) -> Binding<String> {
        Binding(
            get: { stored.wrappedValue },
            set: { chosen in
                if DictationMode(rawValue: chosen)?.usesLLM == true,
                   !FeatureGate.allows(.rewriteModes, tier: Licensing.tier) {
                    stored.wrappedValue = DictationMode.clean.rawValue
                    PaywallWindow.show(.rewriteModes)
                } else {
                    stored.wrappedValue = chosen
                }
            }
        )
    }
}
