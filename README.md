# Veil

A lightweight native macOS menu bar utility that locks folders with Touch ID, keeps them invisible to Spotlight, Raycast, and macOS global search, and leaves no obvious sign that a folder is locked.

## How It Works

- **AES-256 Encrypted APFS Sparsebundles**: Each protected folder is backed by an AES-256 encrypted APFS sparsebundle stored in `~/Library/Application Support/Veil/Vaults` (`0700` owner-only permissions). Disk usage grows dynamically only with actual file size.
- **Touch ID Unlock**: A unique random 256-bit passphrase per folder is stored in your macOS Keychain and gated by `LocalAuthentication` (Touch ID on supported Macs, Apple Watch, or macOS login password fallback).
- **Zero Visual Clues When Locked**: When locked, the encrypted volume unmounts and your folder remains a completely ordinary macOS folder (`drwxr-xr-x`, normal icon, no red lock badge, no password prompt). Any files you place inside the folder while locked act as harmless decoys and hide automatically when unlocked.
- **Invisible to Spotlight & Raycast**: `.metadata_never_index` is baked into the encrypted volume root, underlying folder, and vault storage directory, and unlocked volumes attach with `-nobrowse` so they never appear on the Desktop or Finder sidebar.
- **Auto-Lock**: Automatically locks all folders on Mac sleep, screen lock, idle timeout, or app quit.
- **One-Click In-App Updates**: Built with Sparkle 2 (`SPUStandardUpdaterController`) with EdDSA signature verification and built-in support for private GitHub Releases via a read-only GitHub PAT stored in Keychain.

## Build & Run Locally

```bash
# Run unit & real sparsebundle encryption tests
swift test

# Build Veil.app bundle
chmod +x scripts/build-app.sh scripts/build-release.sh
./scripts/build-app.sh

# Launch Veil
open dist/Veil.app
```

## One-Click Updates from a Private GitHub Repo

1. Generate a Sparkle EdDSA keypair once:
   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle_private.key
   ```
2. Add `SPARKLE_ED_PRIVATE_KEY` and `SPARKLE_ED_PUBLIC_KEY` to your private GitHub repo's Actions secrets.
3. Tag and push a release (`git tag v1.0.1 && git push --tags`). GitHub Actions builds `Veil-1.0.1.zip`, `Veil-1.0.1.dmg`, and a signed `appcast.xml`.
4. In Veil → **Settings → Updates**, paste a fine-grained read-only GitHub Personal Access Token (`Contents: Read`) for `raihankhan-rk/veil`. Click **Update** in the menu bar anytime to upgrade in place with one click.
