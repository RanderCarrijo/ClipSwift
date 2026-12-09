# ClipSwift

![ClipSwift — Select. Swipe. Done.](docs/assets/clipswift-cover.jpg)

**Select. Swipe. Done.**

A tiny native macOS menu bar utility by Rander Carrijo. Select text to copy it; swipe down with four fingers to paste. No account, network service, telemetry, clipboard history, SwiftUI, or third-party runtime dependencies.

## Requirements and installation

- macOS 13 or later, Apple Silicon or Intel (native build per machine).
- Xcode Command Line Tools for building.
- Accessibility and Input Monitoring permissions for the app.
- In System Settings → Trackpad → More Gestures, turn off App Exposé if it uses the four-finger downward swipe. ClipSwift never changes system settings automatically.

```sh
git clone https://github.com/RanderCarrijo/ClipSwift.git
cd ClipSwift
make test
make app
make install
```

The last command copies the app into /Applications and opens it. Quit an existing instance before replacing it. Use the menu bar icon → Open Accessibility Settings / Open Input Monitoring Settings; enable ClipSwift in Privacy & Security → Accessibility and Input Monitoring. Quit and reopen if macOS requires it, then choose Reconnect / refresh.

The local build is ad-hoc signed. A changed build may require permissions to be granted again. Developer ID signing and notarization are not configured.

## Behavior

![Select to Auto-Copy, Four-Finger Swipe Down to Paste](docs/assets/clipswift-workflow.jpg)

- Mouse/trackpad drag selection, double/triple-click selection, Shift-click and Shift-navigation selection are candidates for copying. The default is conservative: send Cmd+C only when Accessibility reports selected text.
- For apps that do not expose selection metadata, select the target app, then enable its explicit per-app fallback in the menu. The fallback is approximate and can overwrite clipboard contents after non-text drags. It is off by default.
- Swipe down with exactly four fingers on the first available trackpad to send Cmd+V once, with release required before another swipe. Other directions, finger changes, diagonal movement, and excessive duration are rejected.
- Copy and paste can be disabled separately; launch at login is opt-in.
- Sleep, inactive sessions, foreground changes and disabled permissions cancel pending work. Secure Event Input and common password-manager bundle IDs are excluded. Accessibility does not expose every secure field; do not enable fallback in sensitive apps.
- App Exposé and the private gesture service can conflict. External trackpad changes may require Reconnect / refresh. This version selects the first reported device and has not been verified with multiple trackpads.
- Automatic copy on selection intentionally replaces the previous clipboard item. Disable it temporarily if replacing selected text with an earlier copied value.

## Performance design

AppKit NSStatusItem with no windows kept open; one listen-only event tap, a single private trackpad callback and a constant-size recognizer. No polling timers, background process, dependency graph, animation, touch history or keyboard history. Only an eligible selection schedules a one-shot task. Release uses -Osize.

Measured on Mac16,12 (Apple Silicon arm64, macOS 27.3 / 26C60, ClipSwift 0.1.2) after active copy/paste usage across Notes and Safari (~3 min uptime): 15.0 MiB physical footprint (15.2 MiB peak), 32,176 KiB (~31.4 MiB) RSS, 0.0% idle CPU.

## Status and validation

This is an initial 0.1.2 implementation. The gesture ABI is private and undocumented by Apple; macOS updates may break it, and this approach is unsuitable for Mac App Store submission. Actual paste and automatic selection require interactive macOS testing on a physical trackpad. See [VALIDATION.md](VALIDATION.md) for the acceptance checklist.

## License

MIT; see LICENSE.
