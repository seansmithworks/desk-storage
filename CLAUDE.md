# DeskStorage

Sandboxed macOS menu bar app (Swift, SwiftUI + AppKit, XcodeGen). Shows disk fullness and per-project growth. It never deletes anything: cleanup is an agent running the external `disk-cleanup.sh`, and the person runs the delete step.

## Every change

1. Tests: `xcodegen generate && xcodebuild -project DeskStorage.xcodeproj -scheme DeskStorage test`.
2. Verify skill: `.claude/skills/verify/run.sh up`, then `popover` and `perf`, then `down`. Quit the installed copy first and reopen it after.
3. A separate reviewer approves before merge.

## Budgets (checked by `run.sh perf`)

- Idle CPU 0% (rounded). Memory: no growth across repeated popover opens, under 60 MB. Measured: 17 MB at launch, 37 MB after the first open (SwiftUI and Charts load once).
- No timers faster than the 15-minute sample. Build folders are measured hourly; full scans every 6 hours or on Scan Now. Both run at `.utility` QoS.
- No network code, no network or write entitlements.

## Rules

- Least privilege: the only file read outside user-picked folders is `~/.local/state/desk-storage/reclaimable.json`. Treat it as untrusted input (size cap, version gate, no negative bytes).
- Writes never fail silently: log them. History stays append-only.
- Every control is a real `Button` with an accessibility label. Text meets contrast in light and dark.
- Simple over clever: no wrapper functions, no unused parameters, no guards for cases that can't happen.

## Before a release

Run the four audits as separate reviewers: code simplicity and correctness, security and privacy, UI/UX and accessibility, speed and efficiency. Then run `scripts/privacy-check.sh --repo`.
