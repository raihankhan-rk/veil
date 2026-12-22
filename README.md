# Veil

**Hardware-backed, invisible folder encryption for macOS.**

Veil is a lightweight native macOS menu bar utility built for corporate employees, consultants, and engineers who handle confidential company or client data on personal or BYOD laptops. It locks sensitive workspaces behind **Touch ID** and **AES-256 APFS encryption**, prevents accidental leaks through **Spotlight, Raycast, and Finder global search**, and keeps locked folders completely indistinguishable from ordinary directories.

---

## Why Veil?

Modern hybrid work often means confidential board decks, financial models, client repositories, or legal documents live on a laptop you also share during screen-shares, demos, flights, or at home. Standard macOS FileVault protects your disk while powered off, but once your Mac is awake and unlocked, anyone glancing at your screen, borrowing your laptop, or watching a Spotlight/Raycast demo can stumble onto sensitive corporate files.

Veil adds a zero-friction, per-folder security boundary right on top of your existing directory layout:

- **Touch ID & AES-256 encryption at rest**: Each protected folder is backed by an AES-256 encrypted APFS sparsebundle (`hdiutil`) with a unique random 256-bit passphrase stored in macOS Keychain and gated by `LocalAuthentication` (Touch ID with login password fallback).
- **Zero-trace Spotlight & Raycast stealth + built-in search**: Protected workspaces are always excluded from macOS Spotlight, Raycast, and Finder global search via `.metadata_never_index` so confidential filenames never leak during screen-shares. When unlocked, use Veil's built-in instant search bar to find and open files across your unlocked folders directly.
- **Discreet Cover Mode (optional)**: In **Settings → Stealth**, disguise the menu bar popover as a standard **System Monitor** (live CPU, Memory, Storage, Uptime). Double-click `"System Monitor"` (or Option-click it) and authenticate with Touch ID to reveal your protected folders; closing the popover snaps right back to the disguise.
- **No obvious lock badges**: Locked folders remain at their original paths as ordinary folders with no padlock icons or password prompts. Any files placed in the folder while locked remain visible as ordinary files and are transparently overlaid when unlocked.
- **Automatic locking**: Locks all open workspaces automatically on Mac sleep, screen lock, idle timeout (5 / 15 / 30 min), or app quit.
- **Large-folder streaming migration**: Encrypts multi-hundred-GB folders one file at a time with per-file byte-size verification, requiring only free space equal to your single largest file + 512 MB.
- **One-click signed updates**: Powered by [Sparkle 2](https://sparkle-project.org/) with Ed25519 signature verification and an in-app update pill.

---

## Installation

1. Download the latest `Veil-*.dmg` from [**GitHub Releases**](https://github.com/raihankhan-rk/veil/releases/latest).
2. Drag **Veil.app** into `/Applications`.
3. Because builds are currently ad-hoc signed (not yet Apple Developer ID notarized), clear the browser quarantine attribute once in Terminal before first launch:
   ```bash
   xattr -cr /Applications/Veil.app
   ```
4. Launch **Veil** from `/Applications`. Future updates install automatically in one click via Sparkle without touching a DMG again.

---

## Usage

1. Click the subtle menu bar icon.
   - If **Disguised (System Monitor)** mode is active (default), **double-click "System Monitor"** (or **Option-click** it) and authenticate with Touch ID to open your folder list.
   - Prefer direct access? Switch to **Original (Veil)** in **Settings → Stealth**.
2. Click **`+`** (or drag-and-drop a folder onto the popover) to encrypt a workspace.
3. Click **Unlock** (Touch ID) when you need to work, and **Lock** (or let sleep/screen-lock/idle auto-lock handle it) when you step away or start a screen share.
4. To permanently restore a folder to an unencrypted standard directory, open its `...` menu and choose **Remove Protection...**.

---

## What Happens If You Uninstall Veil?

Deleting `Veil.app` from `/Applications` does **not** delete your encrypted data. Encrypted sparsebundles are stored in `~/Library/Application Support/Veil/Vaults/` (`0700` owner-only) and passphrases live in macOS Keychain (`com.veil.vault.passphrase`). Reinstalling `Veil.app` immediately restores access. Before permanently uninstalling Veil, run **Remove Protection...** on each folder so Veil decrypts your files back into ordinary folders first.

---

## Building from Source

Requirements: **macOS 14+ (Sonoma or newer)** and **Xcode 16+ / Swift 6**.

```bash
git clone https://github.com/raihankhan-rk/veil.git
cd veil

# Run unit & real APFS sparsebundle integration tests
swift test

# Build a packaged Veil.app bundle
./scripts/build-app.sh
open dist/Veil.app
```

---

## Architecture

- **`Sources/VeilCore`**: Pure Swift core library — `VaultManager`, `SparsebundleEngine` (`hdiutil` AES-256 APFS sparsebundles + streaming `copyfile` migration), `KeychainStore`, `BiometricAuth` (`LocalAuthentication`), `SpotlightStealth`, and `AutoLockMonitor`.
- **`Sources/VeilApp`**: Native SwiftUI menu bar application (`MenuBarExtra` + `LSUIElement = true`), `SystemStatsHelper` for Cover Mode, and `UpdaterController` (Sparkle 2).
- **`Tests/VeilCoreTests`**: End-to-end integration tests exercising real encrypted sparsebundles, macOS Keychain, and Spotlight (`mdfind`) exclusion.

---

## Security & Contributing

- Read [SECURITY.md](SECURITY.md) for our cryptographic design, threat model, and vulnerability reporting process.
- Read [CONTRIBUTING.md](CONTRIBUTING.md) to get started with pull requests.
- Licensed under the [MIT License](LICENSE).
