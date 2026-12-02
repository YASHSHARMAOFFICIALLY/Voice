import SwiftUI

struct MainWindowView: View {
    var body: some View {
        Text("Your meetings will appear here.")
            .foregroundStyle(.secondary)
            .frame(minWidth: 720, minHeight: 480)
            .onAppear(perform: AppDelegate.mainWindowDidOpen)
            .onDisappear(perform: AppDelegate.mainWindowDidClose)
    }
}
