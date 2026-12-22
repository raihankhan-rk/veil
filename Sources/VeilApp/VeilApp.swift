import AppKit
import SwiftUI
import VeilCore

final class VeilAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct VeilApp: App {
    @NSApplicationDelegateAdaptor(VeilAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(state: state)
                .onAppear {
                    appDelegate.onTerminate = { [weak state] in
                        state?.lockAllSynchronouslyOnQuit()
                    }
                }
        } label: {
            Image(systemName: state.menuBarIconName)
                .accessibilityLabel("Veil")
        }
        .menuBarExtraStyle(.window)

        Window("Veil Settings", id: "settings") {
            SettingsView(state: state)
        }
        .windowResizability(.contentSize)
    }
}
