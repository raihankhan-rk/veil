import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeilCore

struct MenuBarView: View {
    @ObservedObject var state: AppState
    @ObservedObject var updater: UpdaterController
    @Environment(\.openWindow) private var openWindow
    @State private var vaultPendingUnprotect: VaultRecord?

    init(state: AppState) {
        self.state = state
        self.updater = state.updater
    }

    private var showCoverDisguise: Bool {
        state.settings.disguiseMenuBarUI && !state.isVaultUIRevealed && !state.isEnrolling
    }

    var body: some View {
        Group {
            if showCoverDisguise {
                coverMonitorView
            } else {
                realVaultView
            }
        }
        .frame(width: 340)
        .onAppear {
            state.refresh()
        }
        .onDisappear {
            // Always snap back to Cover Mode when the popover closes
            if state.settings.disguiseMenuBarUI {
                state.hideVaultUI()
            }
        }
    }

    // MARK: - Disguised System Monitor View (Cover Mode)

    private var coverMonitorView: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text("System Monitor")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text(state.systemStats.thermalLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                state.revealVaultUIWithAuth()
            }
            .onTapGesture(count: 1) {
                if NSEvent.modifierFlags.contains(.option) {
                    state.revealVaultUIWithAuth()
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                metricRow(title: "CPU Load", value: state.systemStats.cpuLoadString, fraction: nil)
                metricRow(title: "Memory", value: state.systemStats.memoryUsedString, fraction: state.systemStats.memoryFraction)
                metricRow(title: "Storage", value: state.systemStats.diskFreeString, fraction: state.systemStats.diskUsedFraction)
                metricRow(title: "Uptime", value: state.systemStats.uptimeString, fraction: nil)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)

            Divider()

            HStack {
                Button {
                    state.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Quit") {
                    state.lockAllSynchronouslyOnQuit()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func metricRow(title: String, value: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
            }
            if let fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
            }
        }
    }

    // MARK: - Real Protected Folders View (After Touch ID)

    private var realVaultView: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if let progress = state.enrollmentProgress {
                enrollmentProgressBanner(progress)
                Divider()
            }

            if let banner = state.statusBanner {
                bannerView(banner)
                Divider()
            }

            if let busy = state.busyAlertVault {
                busyFolderBanner(vault: busy.vault, processes: busy.processes)
                Divider()
            }

            if state.hasUnlockedVault {
                searchBar
                Divider()
            }

            if !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.hasUnlockedVault {
                searchResultsView
            } else if state.vaults.isEmpty {
                emptyState
            } else {
                vaultList
            }

            Divider()
            footer
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            handleDrop(providers: providers)
        }
        .confirmationDialog(
            "Remove protection from \"\(vaultPendingUnprotect?.displayName ?? "")\"?",
            isPresented: Binding(
                get: { vaultPendingUnprotect != nil },
                set: { if !$0 { vaultPendingUnprotect = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore to Normal Folder", role: .destructive) {
                if let vault = vaultPendingUnprotect {
                    vaultPendingUnprotect = nil
                    state.unprotect(vault: vault)
                }
            }
            Button("Cancel", role: .cancel) {
                vaultPendingUnprotect = nil
            }
        } message: {
            Text("Files will be decrypted back into the folder and Spotlight indexing will be re-enabled.")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Veil")
                .font(.system(size: 14, weight: .semibold))

            if let newVersion = updater.availableUpdateVersion {
                Button {
                    updater.checkForUpdates()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 9.5))
                        Text("v\(newVersion)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Update available: v\(newVersion) — click to install")
            } else {
                Text("v\(state.appVersion)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }

            Spacer()

            if state.settings.disguiseMenuBarUI {
                Button {
                    state.hideVaultUI()
                } label: {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Return to Cover Mode")
            }

            if state.hasUnlockedVault {
                Button {
                    state.lockAll()
                } label: {
                    Label("Lock All", systemImage: "lock.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                state.chooseAndProtectFolder()
            } label: {
                if state.isEnrolling {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Protect a folder")
            .disabled(state.isEnrolling)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func enrollmentProgressBanner(_ progress: VaultManager.EnrollmentProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Protecting \"\(progress.folderName)\"")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if progress.totalBytes > 0 {
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(progress.copiedBytes), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(progress.totalBytes), countStyle: .file))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            Text(progress.stage)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.accentColor.opacity(0.06))
    }

    private func bannerView(_ banner: AppState.StatusBanner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.isError ? .red : .green)
                .font(.system(size: 12))
            Text(banner.message)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                state.statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(banner.isError ? Color.red.opacity(0.08) : Color.green.opacity(0.08))
    }

    private func busyFolderBanner(vault: VaultRecord, processes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\"\(vault.displayName)\" is in use")
                .font(.system(size: 12, weight: .semibold))
            Text(processes.isEmpty
                 ? "Close open files or force lock now."
                 : "Open in: \(processes.joined(separator: ", "))")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                Button("Force Lock") {
                    state.lock(vault: vault, force: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)

                Button("Dismiss") {
                    state.busyAlertVault = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.09))
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            TextField(
                "Search unlocked folders...",
                text: Binding(
                    get: { state.searchQuery },
                    set: { state.updateSearch(query: $0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))

            if state.isSearching {
                ProgressView()
                    .controlSize(.mini)
            } else if !state.searchQuery.isEmpty {
                Button {
                    state.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.03))
    }

    private var searchResultsView: some View {
        Group {
            if state.searchResults.isEmpty && !state.isSearching {
                VStack(spacing: 6) {
                    Text("No matching files")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(state.searchResults) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(item.isDirectory ? Color.accentColor : .secondary)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text("\(item.vaultName) / \(item.relativePath)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 4)

                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10.5))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("Reveal in Finder")
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                NSWorkspace.shared.open(item.url)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 240)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            Text("No Protected Folders")
                .font(.system(size: 13, weight: .semibold))

            Text("Encrypt any folder with Touch ID. When locked, it looks like an ordinary folder and stays invisible to Spotlight and Raycast.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                state.chooseAndProtectFolder()
            } label: {
                Label("Choose Folder to Protect", systemImage: "plus.circle.fill")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 4)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity)
    }

    private var vaultList: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(state.vaults) { vault in
                    vaultRow(vault)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(maxHeight: 280)
    }

    private func vaultRow(_ vault: VaultRecord) -> some View {
        let lockState = state.lockStates[vault.id] ?? .locked
        let isBusy = state.busyVaultIDs.contains(vault.id)

        return HStack(spacing: 10) {
            Circle()
                .fill(statusColor(lockState))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(vault.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(abbreviatedPath(vault.folderPath))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else if lockState == .unlocked {
                Button {
                    state.revealInFinder(vault: vault)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open in Finder")

                Button("Lock") {
                    state.lock(vault: vault)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Button {
                    state.unlock(vault: vault, openInFinder: true)
                } label: {
                    Label("Unlock", systemImage: "touchid")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Menu {
                if lockState == .unlocked {
                    Button("Open in Finder") {
                        state.revealInFinder(vault: vault)
                    }
                    Button("Lock Folder") {
                        state.lock(vault: vault)
                    }
                } else {
                    Button("Unlock & Open") {
                        state.unlock(vault: vault, openInFinder: true)
                    }
                    Button("Unlock Silently") {
                        state.unlock(vault: vault, openInFinder: false)
                    }
                }
                Divider()
                Button("Remove Protection...", role: .destructive) {
                    vaultPendingUnprotect = vault
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 20)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "settings")
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Button {
                updater.checkForUpdates()
            } label: {
                HStack(spacing: 4) {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5))
                    if updater.availableUpdateVersion != nil {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(updater.availableUpdateVersion != nil ? Color.accentColor : .secondary)
            .disabled(!updater.canCheckForUpdates)
            .help("Check for one-click updates")

            Divider()
                .frame(height: 12)

            Button("Quit") {
                state.lockAllSynchronouslyOnQuit()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func statusColor(_ state: VaultLockState) -> Color {
        switch state {
        case .unlocked: return .green
        case .locked: return Color.secondary.opacity(0.45)
        case .missing: return .red
        }
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil)
            else { return }
            Task { @MainActor in
                state.protectFolder(at: url)
            }
        }
        return true
    }
}
