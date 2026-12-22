# Security Policy

## Cryptographic Design

- **Encryption at rest**: Each protected folder is stored in an APFS sparsebundle image encrypted with **AES-256** via macOS's native `/usr/bin/hdiutil` (`APFS`, `-encryption AES-256`).
- **Key management**: Each vault generates an independent 256-bit random passphrase via `SecRandomCopyBytes`, stored in the user's macOS Keychain (`com.veil.vault.passphrase`). Passphrases are never written to disk in plaintext or passed on the command line (they are piped via `stdinpass`).
- **Authentication**: Unlocking a vault or revealing Cover Mode requires `LocalAuthentication` (`LAContext` with `.deviceOwnerAuthentication` — Touch ID with macOS login password fallback).
- **Search & metadata hygiene**: Vault storage (`~/Library/Application Support/Veil/Vaults`) is restricted to `0700` owner-only permissions and excluded from Spotlight/Raycast via `.metadata_never_index`. Mounted volumes attach with `-nobrowse -noautoopen` so they do not appear on the Desktop or Finder sidebar.
- **Update verification**: In-app updates via Sparkle 2 verify Ed25519 signatures against the embedded public key before installation and lock all open vaults prior to relaunch.

## Threat Model

Veil is designed to protect confidential corporate/client files on a personal or hybrid Mac against:
- Casual unauthorized access when your Mac is awake or briefly unattended.
- Accidental disclosure of confidential filenames or document contents via Spotlight, Raycast, or Finder global search (e.g. during live screen-shares or demos).
- Offline inspection of your `~/Library/Application Support/Veil/Vaults` directory while vaults are locked.

Veil is **not** designed to defend against an attacker who already has root/admin code execution on your Mac *while* a vault is actively unlocked, or who knows your macOS login password and has physical access to your Keychain. Always pair Veil with macOS FileVault and a strong login password.

## Reporting a Vulnerability

If you discover a security issue in Veil, **please do not open a public GitHub issue**. Instead, report it privately via GitHub Security Advisories (`Security → Advisories → Report a vulnerability` on this repository). We will acknowledge receipt promptly and coordinate a fix before public disclosure.
