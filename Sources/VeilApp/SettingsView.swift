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
        .frame(width: 480, height: 390)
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
            Section("Menu Bar Disguise") {
                Toggle("Disguise menu bar as System Monitor (Touch ID to reveal)", isOn: $state.settings.disguiseMenuBarUI)
                    .onChange(of: state.settings.disguiseMenuBarUI) { _, _ in state.saveSettings() }

                Text("Double-click \"System Monitor\" (or Option-click it) and authenticate with Touch ID to reveal your protected folders.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Toggle("Use subtle monochrome dot icon", isOn: $state.settings.stealthMenuBarIcon)
                    .onChange(of: state.settings.stealthMenuBarIcon) { _, _ in state.saveSettings() }
            }

            Section("Spotlight & Raycast") {
                Toggle("Allow Spotlight & Raycast search while unlocked", isOn: $state.settings.indexWhenUnlocked)
                    .onChange(of: state.settings.indexWhenUnlocked) { _, _ in state.saveSettings() }

                Text("When locked, files are unmounted and completely invisible to Spotlight, Raycast, and Finder global search.")
                    .font(.system(size: 11))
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
                VStack(alignment: .leading, spacing: 4) {
                    Text("Repository (owner/repo)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("raihankhan-rk/veil", text: $state.settings.githubRepo)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: state.settings.githubRepo) { _, _ in state.saveSettings() }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("GitHub PAT (Contents: Read-only)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if state.githubTokenConfigured {
                            Label("Saved in Keychain", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.green)
                        }
                    }

                    HStack(spacing: 8) {
                        SecureField("Paste github_pat_... here", text: $tokenInput)
                            .textFieldStyle(.roundedBorder)

                        Button("Save") {
                            state.saveGitHubToken(tokenInput)
                            tokenInput = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if state.githubTokenConfigured {
                            Button("Clear") {
                                state.saveGitHubToken("")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom Appcast URL (optional override)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Leave blank to use private GitHub releases", text: $state.settings.customAppcastURL)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: state.settings.customAppcastURL) { _, _ in state.saveSettings() }
                }
            }
        }
        .formStyle(.grouped)
    }
}
