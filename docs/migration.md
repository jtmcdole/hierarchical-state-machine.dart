# Migrating from 2.x

Version 3.0.0 locks down the blueprint type hierarchy and aligns orthogonal dispatch, completion, and history with PSSM v1.0.

## Compile-time API changes

- `BasicBlueprint` is now `sealed`, and concrete blueprint, runtime, error, and serializer classes are `final`. Exhaustive switches over `BasicBlueprint` must handle `JunctionBlueprint` and `JoinBlueprint`.
- `ParallelBlueprint` extends `BasicBlueprint` directly instead of `CompositeBlueprint`, removing the unused `initial` and `initialAction` fields.
- `ChoiceBlueprint.options` (along with the matching `BasicBlueprint.choice` and `ChoiceBlueprintX.copyWith` parameters) was renamed to `transitions`.
- `CompletionBlueprint<S>` and `CompletionBlueprintX<S>` dropped their unused `E` type parameter.
- `TransitionError.targetId` is now nullable (`S?`).
- `blueprint.compile()` now rejects empty or non-region `ParallelBlueprint` children (`InvalidRegionError`) and forks inside their target parallel state (`ForkValidationError`). It also rejects direct cross-region transitions and orphaned `CompositeBlueprint.initialAction` without `initial` (`TransitionError`), plus pseudostate cycles (`TransitionError`, `ForkValidationError`, or `JoinValidationError`).
- `MachineObserver` adds `onAsyncError` (which affects classes using `implements MachineObserver`) and removes `onEventDropped`. `UnknownDefinitionTypeError` was removed.
- `ValidationError` adds `InvalidRegionError` and `JoinValidationError`.
- `StateType` adds `junction` and `join`, and `StateTypeExtension<S, E>` is parameterized on `HsmState<S, E>`.

## Runtime behavior changes

- `Machine.stop()` and entering a `TerminateBlueprint` are one-shot and terminal. Compile a fresh `Machine` instead of calling `start()` or `Serializer.decode()` again.
- `Serializer.encode()` throws `StateError` before `start()` or after `stop()` or termination.
- `HsmState.path` is now unmodifiable.
- `TransitionBlueprint.any(...).copyWith()` throws `UnsupportedError`.
- When the root composite or parallel state finishes without taking a completion transition, the machine halts without running `root.exit`, clears runtime state, and calls `observer.onMachineStopped`.
- Simple leaf states that declare a `completion` list evaluate those handlers right after `entry` (and any `doActivity`) finishes.
- Nested composite completion no longer bubbles up to enclosing composites or parallel regions. A composite completes only on entering its own `FinalBlueprint` child or taking an upward `TransitionKind.local` transition without history. Add a completion transition to a parent `FinalBlueprint` (or upward `.local`) to propagate completion.
- Entering a composite via `HistoryType.deep` when no history is recorded now enters `deepHistoryDefault` (or `initial`) instead of leaving the composite childless.
- Inside a `ParallelBlueprint`, if any active region defers an event, deferral takes precedence over sibling transitions in other regions (PSSM `Deferred 004`).
- An upward `TransitionKind.local` transition without history completes the enclosing region without restarting `initial`. Self-transitions and non-lineage transitions always normalize to `TransitionKind.external`.
- `Serializer.decode()` accepts legacy `v2.4.0` fingerprints under default verification (`ignoreFingerPrint: false`) and backfills omitted `ParallelState` active flags. Calling `Serializer.encode()` upgrades snapshots to the parent-aware 3.0.0 fingerprint.
- Rollback note: 3.0.0-encoded snapshots use the parent-aware fingerprint and fail `2.4.0` `Serializer.decode()` unless you pass `ignoreFingerPrint: true`.

## Next steps

Read [Core concepts](concepts.md) for the execution model and UML/PSSM deviations table. Read [Advanced states](advanced-states.md) for `doActivity`, `after` timers, `Junction`, `Join`, and default history transitions.
