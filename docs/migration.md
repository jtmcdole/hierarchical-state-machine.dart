# Migration guide

## Migrating from 3.x to 4.0

Version 4.0.0 adds PSSM `EntryPoint` and `ExitPoint` border pseudostates (`§8.5.7.2`). It also updates several sealed types and `copyWith` signatures to support exit-only default transitions and typed enum ports.

### Compile-time API changes

- `ValidationError` adds `BorderPointValidationError`. Exhaustive switches over `ValidationError` must handle `BorderPointValidationError`.
- `StateType` adds `entryPoint` and `exitPoint`. Exhaustive switches over `StateType` must handle both new values.
- `HsmState` adds nullable `String? get debugLabel` and `Enum? get port` getters. Standard states return `null` for both; border pseudostates return their formatted border label and declared enum port. Border pseudostates return the owning state's `id` from `HsmState.id`. Check `state.type` or `state.port` inside `MachineObserver.onTransition` to distinguish border hops from owner transitions.
- `MachineObserver` adds `onTransitionConflict` (which affects classes using `implements MachineObserver`). It fires during Phase 2 before winning transitions execute whenever an orthogonal region's enabled transition is suppressed by a higher-priority sibling transition.
- `DefaultTransitionBlueprint.target` and `DefaultCompletionBlueprint.target` are now nullable (`S?`) so default transitions on `ChoiceBlueprint`, `JunctionBlueprint`, and `JoinBlueprint` can target an `exit:` border point without specifying `target:`.
- `DefaultTransitionBlueprint.copyWith` and `DefaultCompletionBlueprint.copyWith` now accept `({S? to})? target` instead of `S? target` so callers can clear `target` with `target: (to: null)` when switching a default branch to `exit:`. Replace `copyWith(target: nextState)` with `copyWith(target: (to: nextState))`.
- `BasicBlueprintHelpers` and the blueprint `copyWith` extensions now take generic parameters for ports on `Port*Blueprint` classes. Standard `<S, E>` typedefs still work on `MachineBlueprint<S, E>` without extra type arguments. Their arities are `<S, E, Ent, Ext>` (`MachineBlueprintX`, `BasicBlueprintHelpers`, state `copyWith`, `TransitionBlueprintX`, `BorderTransitionBlueprintX`, `DefaultTransitionBlueprintX`), `<S, Ent, Ext>` (`CompletionBlueprintX`, `DefaultCompletionBlueprintX`, `AfterBlueprintX`), `<S, E, Ent>` (`ForkTransitionBlueprintX`), and `<S, Ent>` (`HistoryDefaultBlueprintX`).
- `blueprint.compile()` rejects `defer` sets on composite and nested-parallel direct children of a `ParallelBlueprint` (`InvalidRegionError`). This follows UML 2.5.1 §14.2.2 and PSSM §8.5.5. Move those deferrals onto a substate inside the region or onto the enclosing `ParallelBlueprint`.
- `blueprint.compile()` rejects colliding `'<EnumType>.<portName>'` border port keys declared on the same owning state (`BorderPointValidationError`).

### Runtime behavior changes

- `Machine.start()` now runs static lookahead before entering the root state and throws `StateError` if an initial `JunctionBlueprint`, `ForkBlueprint`, `EntryPoint`, or `ExitPoint` chain has no passing guard or `defaultTransition`. In 3.x, a dead-end initial junction left the root state active without throwing. Ensure initial static chains either pass a guard or declare a `defaultTransition`.

### Serialization compatibility

- Machines without synchronizing orthogonal `ExitPoint` ports produce the exact same SHA-1 fingerprint as 3.0.0. Existing 3.0.0 snapshots decode without changes.
- Machines with synchronizing orthogonal `ExitPoint` ports include those barrier definitions in the fingerprint and store partial region arrivals under `exitPointArrivals`.
- Rollback note: 4.0.0 snapshots without synchronizing `ExitPoint` ports decode on 3.0.0 unchanged. Snapshots with synchronizing `ExitPoint` ports fail 3.0.0 fingerprint checks. Decoding them on 3.0.0 with `ignoreFingerPrint: true` either drops `exitPointArrivals` or rejects parked inactive regions.
- Port key stability: synchronizing `ExitPoint` keys use `'${port.runtimeType}.${port.name}'`. Do not minify or obfuscate persisted port enum types in JavaScript or WebAssembly builds if snapshots must survive across deployments.

## Migrating from 2.x to 3.0

Version 3.0.0 locks down the blueprint type hierarchy and aligns orthogonal dispatch, completion, and history with PSSM v1.0.

### Compile-time API changes

- `BasicBlueprint` is now `sealed`, and concrete blueprint, runtime, error, and serializer classes are `final`. Exhaustive switches over `BasicBlueprint` must handle `JunctionBlueprint` and `JoinBlueprint`.
- `ParallelBlueprint` extends `BasicBlueprint` directly instead of `CompositeBlueprint`, removing the unused `initial` and `initialAction` fields.
- `ChoiceBlueprint.options` (along with the matching `BasicBlueprint.choice` and `ChoiceBlueprintX.copyWith` parameters) was renamed to `transitions`.
- `CompletionBlueprint<S>` and `CompletionBlueprintX<S>` dropped their unused `E` type parameter.
- `TransitionError.targetId` is now nullable (`S?`).
- `blueprint.compile()` now rejects empty or non-region `ParallelBlueprint` children (`InvalidRegionError`) and forks inside their target parallel state (`ForkValidationError`). It also rejects direct cross-region transitions and orphaned `CompositeBlueprint.initialAction` without `initial` (`TransitionError`), plus pseudostate cycles (`TransitionError`, `ForkValidationError`, or `JoinValidationError`).
- `MachineObserver` adds `onAsyncError` (which affects classes using `implements MachineObserver`) and removes `onEventDropped`. `UnknownDefinitionTypeError` was removed.
- `ValidationError` adds `InvalidRegionError` and `JoinValidationError`.
- `StateType` adds `junction` and `join`, and `StateTypeExtension<S, E>` is parameterized on `HsmState<S, E>`.

### Runtime behavior changes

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
