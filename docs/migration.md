# Migrating from 2.x

Version 3.0.0 locks down the blueprint type hierarchy and aligns orthogonal dispatch, completion, and history with PSSM v1.0.

## Compile-time API changes

- `BasicBlueprint` is now `sealed`, and concrete blueprint, runtime, error, and serializer classes are `final`. Exhaustive switches over `BasicBlueprint` must handle `JunctionBlueprint` and `JoinBlueprint`.
- `ParallelBlueprint` extends `BasicBlueprint` directly instead of `CompositeBlueprint`, removing the unused `initial` and `initialAction` fields.
- `ChoiceBlueprint.options` (along with the matching `BasicBlueprint.choice` and `ChoiceBlueprintX.copyWith` parameters) was renamed to `transitions`.
- `JoinBlueprint` uses `DefaultCompletionBlueprint` (guardless, required `target`) for `defaultTransition`.
- `AfterBlueprint.to` takes a named `required Duration duration`, and `AfterDurationExtension` adds `Duration.to(...)` for concise timer entries.
- `MachineObserver.onAsyncError` reports uncaught errors from `doActivity`, `whenCancelled`, async completions, and `after` timers. `MachineObserver.onEventDropped` and `UnknownDefinitionTypeError` were removed.
- `ValidationError` adds `InvalidRegionError` and `JoinValidationError`.
- `StateType` adds `junction` and `join`, and `StateTypeExtension<S, E>` is parameterized on `HsmState<S, E>`.
- `Machine.stop()` and entering a `TerminateBlueprint` are one-shot and terminal. Compile a fresh `Machine` instead of calling `start()` or `Serializer.decode()` again.

## Runtime behavior changes

- When the root composite or parallel state finishes without taking a completion transition, the machine halts without running `root.exit`, clears runtime state, and calls `observer.onMachineStopped`.
- Simple leaf states that declare a `completion` list evaluate those handlers right after `entry` (and any `doActivity`) finishes.
- Inside a `ParallelBlueprint`, if any active region defers an event, deferral beats sibling transitions in other regions (PSSM `Deferred 004`).
- An upward `TransitionKind.local` transition without history completes the enclosing region without restarting `initial`. Self-transitions and non-lineage transitions always normalize to `TransitionKind.external`.
- `Serializer.decode()` accepts legacy `v2.4.0` fingerprints under default verification (`ignoreFingerPrint: false`) and backfills omitted `ParallelState` active flags. Calling `Serializer.encode()` upgrades snapshots to the parent-aware 3.0.0 fingerprint.

## Next steps

Read [Core concepts](concepts.md) for the full execution model and UML/PSSM deviations table, or [Advanced states](advanced-states.md) for `doActivity`, `after` timers, `Junction`, `Join`, and default history transitions.
