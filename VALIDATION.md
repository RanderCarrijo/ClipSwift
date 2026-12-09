# Acceptance checklist

## Automated
- make test: pure Swift recognition checks, one-shot firing, direction, diagonal/spread, finger count, cancellation, timing, contact identity order.
- make app: native release compilation, plist lint, code signing verification on macOS.
- GitHub Actions should produce an app archive after successful compilation.

## Physical Mac (required before public release)
1. Install the app at a stable path; grant only Accessibility and Input Monitoring. Restart if prompted. Verify each menu toggle and pause.
2. Select text by drag and double-click in TextEdit, Notes, Chrome, Zed and Terminal; test Shift+Arrow. Paste into TextEdit with the normal keyboard to verify the clipboard. Record unsupported apps separately.
3. Click without selecting, drag non-text content, change foreground app immediately, test password fields and password managers. The conservative mode must not overwrite the previous clipboard on these actions.
4. Disable App Exposé four-finger swipe down. Paste into TextEdit via four fingers down; verify a single insertion. Try three fingers, five fingers, diagonal, up, horizontal, pinch, long swipe, physical click, finger replacement and repeated swipe without full lift.
5. Test sleep/wake, screen lock/unlock, permission revocation, login item enable/disable, app quit and reconnect. Test built-in and external trackpad independently. No input injection after pause or quit.
6. Observe idle and active resource usage on real hardware with Activity Monitor or:
   - `ps -o pid,rss,%cpu,command -p "$(pgrep -x ClipSwift)"` (RSS in KiB)
   - `footprint -p "$(pgrep -x ClipSwift)"` (physical footprint)
   Compare after two minutes idle and after 100 interactions. Target: physical footprint under 15 MiB if achievable, idle CPU near zero, no growth or repeated clipboard/paste actions. Report actual measurements, macOS build and device. RSS and physical footprint are different metrics.
7. Review Developer ID signing/notarization and privacy behavior before changing repo visibility.

CI cannot prove hardware gesture recognition, clipboard behavior, permission prompts, or real memory footprint on a MacBook.
