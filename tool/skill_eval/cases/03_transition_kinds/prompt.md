# Case 03: Targetless Internal vs. External Container Reset

Implement `buildSessionBlueprint` in `lib/solution.dart` matching
`lib/contract.dart` (do not modify `lib/contract.dart`).

## Requirements

- Root composite state `SessionState.root` starts in `SessionState.active`.
- `active` is a composite container with:
  - `initial: .working`,
  - `entry: hooks.onEnterActive`,
  - `exit: hooks.onExitActive`,
  - `doActivity: hooks.runKeepAlive`,
  - `SessionEvent.heartbeat`: a targetless **internal** transition (`target`
    omitted) that calls `hooks.onHeartbeat(data)` without exiting or
    re-entering `active`, without resetting its active child, and without
    cancelling `runKeepAlive`.
  - `SessionEvent.resetSession`: an explicit **`kind: .external`** transition
    targeting `.active` that exits `active` (cancelling `runKeepAlive` and
    calling `onExitActive`) and re-enters `active` into `working` (calling
    `onEnterActive` and starting a fresh `runKeepAlive`).
- Inside `active`:
  - `working` transitions to `idle` on `SessionEvent.finishWork`.
  - `idle` is a leaf state.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthand syntax.
