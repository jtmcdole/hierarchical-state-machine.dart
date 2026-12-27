# Case 06: Cancelable `doActivity:` via `CancellationToken`

Implement `buildWorkerBlueprint` in `lib/solution.dart` matching
`lib/contract.dart` (do not modify `lib/contract.dart`).

## Requirements

- Root composite state `WorkerState.root` starts in `WorkerState.idle`.
- `WorkerEvent.start` transitions `idle` to `running`.
- `running`:
  - Uses `doActivity:` (`Future<void> Function(CancellationToken token)`) to:
    1. Register `token.whenCancelled(hooks.onAborted)` so abort cleanup fires
       synchronously when exiting `running`.
    2. Run `await hooks.runStep(0)`, `await hooks.runStep(1)`, and
       `await hooks.runStep(2)` sequentially, stopping immediately (without
       starting subsequent steps) if `token.isCancelled` becomes `true` before
       or after any step.
  - Transitions to `cancelled` on `WorkerEvent.cancel`.
  - Has a `completion:` transition targeting `finished` with action calling
    `hooks.onFinished()` when `doActivity:` completes normally.
- `cancelled` and `finished` are leaf states.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthand syntax.
