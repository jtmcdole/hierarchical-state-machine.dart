# Case 02: Dynamic Choice Pseudostate and Declarative `after:` Timers

Implement `buildFetchBlueprint` in `lib/solution.dart` matching `lib/contract.dart`
(do not modify `lib/contract.dart`).

## Requirements

- Root composite state `FetchState.root` starts in `FetchState.idle`.
- `FetchEvent.start` transitions `idle` to `fetching`.
- `fetching`:
  - Calls `hooks.onAttemptStarted()` on `entry:`.
  - Transitions to `evaluate` on `FetchEvent.response`.
  - Uses a declarative `after:` timer of `Duration(seconds: 5)` to transition
    to `evaluate` while calling `hooks.onTimedOut()` as the timer `action:`.
    Do NOT use `dart:async` `Timer`.
- `evaluate` is a `.choice` pseudostate with pure guards and a mandatory
  `defaultTransition:`:
  - If `hooks.isResponseOk` is `true`, transition to `succeeded`.
  - Else if `hooks.canRetry` is `true`, transition to `retrying`.
  - Default fallback (`defaultTransition:`): transition to `failed`.
- `retrying` uses a declarative `after:` timer of `Duration(seconds: 2)` to
  transition back to `fetching`.
- `succeeded` and `failed` both transition back to `idle` on `FetchEvent.reset`.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthands and keep all
  guards pure.
