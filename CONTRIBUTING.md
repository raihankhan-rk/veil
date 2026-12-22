# Contributing to Veil

Thank you for helping make Veil a safer, cleaner tool for protecting sensitive corporate and personal workspaces on macOS.

## Development Setup

- **macOS 14.0+** (Apple Silicon or Intel)
- **Xcode 16+** (Swift 6 toolchain)

```bash
git clone https://github.com/raihankhan-rk/veil.git
cd veil
swift test
swift build
```

To test the packaged `.app` bundle (required for Sparkle updater and `LSUIElement` menu bar behavior):

```bash
./scripts/build-app.sh
open dist/Veil.app
```

## Guidelines

- **Keep it lightweight and native**: Avoid adding external runtime dependencies. Veil is intentionally pure Swift + SwiftUI + macOS system frameworks (plus Sparkle 2 for updates).
- **Never compromise data safety**: Any change touching `SparsebundleEngine` or `VaultManager` must preserve atomic/verified file movement and lossless rollback on error.
- **Test real macOS behavior**: Run `swift test` before opening a PR. Integration tests in `Tests/VeilCoreTests` exercise real `hdiutil` sparsebundles, Keychain storage, and Spotlight exclusion.
- **Keep PRs focused**: One logical change per PR, with a concise summary and verification notes.

## Reporting Issues

- For bugs or feature requests, open a GitHub Issue with your macOS version, Veil version, and reproduction steps.
- For security vulnerabilities, please follow [SECURITY.md](SECURITY.md) instead of opening a public issue.
