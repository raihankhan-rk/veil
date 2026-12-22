import SwiftUI
import VeilCore

struct SettingsView: View {
    @ObservedObject var state: AppState
    @State private var tokenInput = ""

    var body: some View {
        TabView {
            securityTab
                .tabItem {
                    Label("Security", systemImage: "touchid")
                }

            stealthTab
                .tabItem {
                    Label("Stealth", systemImage: "eye.slash")
                }

            updatesTab
                .tabItem {
                    Label("Updates", systemImage: "arrow.triangle.2.circlepath")
                }
        }
        .frame(width: 440, height: 320)
        .padding(16)
    }

    private var securityTab: some View {
        Form {
            Section("Authentication") {
                LabeledContent("Unlock method") {
                    Text(state.vaultManager.biometryDescription)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Auto-Lock") {
                Picker("Lock after idle", selection: $state.settings.autoLockIdleMinutes) {
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("Never").tag(0)
                }
                .onChange(of: state.settings.autoLockIdleMinutes) { _, _ in
                    state.saveSettings()
                }

                Toggle("Lock when Mac sleeps", isOn: $state.settings.lockOnSleep)
                    .onChange(of: state.settings.lockOnSleep) { _, _ in state.saveSettings() }

                Toggle("Lock when screen locks", isOn: $state.settings.lockOnScreenLock)
                    .onChange(of: state.settings.lockOnScreenLock) { _, _ in state.saveSettings() }

                Toggle("Lock all folders when quitting Veil", isOn: $state.settings.lockOnQuit)
                    .onChange(of: state.settings.lockOnQuit) { _, _ in state.saveSettings() }

                Toggle("Force lock on sleep/screen lock if files are open", isOn: $state.settings.forceLockOnSystemEvents)
                    .onChange(of: state.settings.forceLockOnSystemEvents) { _, _ in state.saveSettings() }
            }
        }
        .formStyle(.grouped)
    }

    private var stealthTab: some View {
        Form {
            Section("Menu Bar") {
                Toggle("Use subtle monochrome dot icon", isOn: $state.settings.stealthMenuBarIcon)
                    .onChange(of: state.settings.stealthMenuBarIcon) { _, _ in state.saveSettings() }
            }

            Section("How Stealth Works") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("• Locked folders look like ordinary macOS folders with no lock badge or warning dialog.")
                    Text("• Any files placed inside a folder while it is locked act as harmless decoys and hide automatically when you unlock.")
                    Text("• Spotlight, Raycast, and macOS global search are disabled via .metadata_never_index on both the encrypted volume and vault storage.")
                    Text("• Unlocked volumes mount with -nobrowse so they never appear on your Desktop or Finder sidebar.")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var updatesTab: some View {
        Form {
            Section("One-Click Updates") {
                LabeledContent("Current version") {
                    Text("v\(state.appVersion)")
                        .font(.system(.body, design: .monospaced))
                }

                Toggle(
                    "Automatically check for updates",
                    isOn: Binding(
                        get: { state.updater.automaticallyChecksForUpdates },
                        set: { state.updater.automaticallyChecksForUpdates = $0 }
                    )
                )

                Button("Check for Updates Now") {
                    state.updater.checkForUpdates()
                }
                .disabled(!state.updater.canCheckForUpdates)

                if let status = state.updater.updaterStatusMessage {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }

            Section("Private GitHub Repo Feed") {
                TextField("Repository (owner/repo)", text: $state.settings.githubRepo)
                    .onSubmit { state.saveSettings() }
                    .onChange(of: state.settings.githubRepo) { _, _ in state.saveSettings() }

                HStack {
                    SecureField(
                        state.githubTokenConfigured ? "Token saved in Keychain (paste to replace)" : "GitHub PAT (read-only Contents)",
                        text: $tokenInput
                    )
                    Button("Save") {
                        state.saveGitHubToken(tokenInput)
                        tokenInput = ""
                    }
                    .disabled(tokenInput.isEmpty && !state.githubTokenConfigured)
                }

                TextField("Custom Appcast URL (optional override)", text: $state.settings.customAppcastURL)
                    .onChange(of: state.settings.customAppcastURL) { _, _ in state.saveSettings() }
            }
        }
        .formStyle(.grouped)
    }
}
