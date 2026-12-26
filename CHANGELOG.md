## 5.0.0

> Note: This release has breaking changes.

 - **FEAT**(plantuml): render EntryPoint and ExitPoint border pseudostates ([#65](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/65)). ([89df06cc](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/89df06cc064824063fbb675ff0240b8c2740559a))
 - **FEAT**(serializer): persist orthogonal ExitPoint arrivals and fingerprints ([#64](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/64)). ([5b91be9a](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/5b91be9a0b181d62b847883dcd722a44bd8f5567))
 - **FEAT**(runtime): synchronize ExitPoint barriers and Phase 1 conflicts ([#63](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/63)). ([b9ea7a65](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/b9ea7a65a06a6a6c29d589910bd999f1f0954507))
 - **FEAT**(runtime): execute ExitPointState transitions, lookahead, and self-loops ([#62](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/62)). ([616e9f47](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/616e9f4737ed4859fb18968e1032cb15b866fd7c))
 - **FEAT**(blueprints): add ExitPointState model, compiler, and validation ([#61](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/61)). ([da89134d](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/da89134dc81e5d9cba63251a2e07f7f253b4d438))
 - **FEAT**(runtime): execute EntryPointState with static lookahead and parallel fan-out ([#60](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/60)). ([3eedae2b](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/3eedae2b4501491dde4821a4549a3d4f44264e0e))
 - **FEAT**(blueprints): wire EntryPoint targets in pseudostates, timers, and history defaults ([#59](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/59)). ([7d2a750e](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/7d2a750e352e9fa7aa5d6977f733feaa03933d1d))
 - **FEAT**(blueprints): add EntryPointState model, compiler, and validation ([#58](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/58)). ([7477bfd1](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/7477bfd18042e84c0c7bae22f3120f834ead84c3))
 - **BREAKING** **FEAT**(observer): add onTransitionConflict callback for orthogonal conflicts ([#68](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/68)). ([bf030cc5](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/bf030cc5b62ac6b81e4ef9da32761cd9a3cad7c9))
 - **BREAKING** **FEAT**(blueprints): add Port* blueprint types with Enum typedef aliases ([#57](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/57)). ([71576111](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/71576111cc72ff31d05511a49ae0cd5baf772720))

## 4.0.0

Version 4.0.0 adds OMG PSSM v1.0 `EntryPoint` and `ExitPoint` border pseudostates (`§8.5.7.2`). They support typed enum ports, static guard lookahead, orthogonal entry fan-out, and barrier synchronization across orthogonal exits.

> Upgrading from 3.x? Read the [3.x to 4.0 migration guide](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/migration.md#migrating-from-3x-to-40) for breaking API updates.

### New features

- Add first-class `entryPoints` and `exitPoints` declarations on `CompositeBlueprint` and `ParallelBlueprint` using `BorderTransitionBlueprint` (`.to(...)`, `.any([...])`, and `.defaultEntry()`).
- Add `PortMachineBlueprint<S, E, Ent, Ext>` for Dart enum dot-shorthand (`.warm`, `.abort`) and compile-time port checks. Standard `<S, E>` typedefs stay compatible with `MachineBlueprint<S, E>`.
- Support `entry:`, `exit:`, and `owner:` targets across event transitions, completions, `after` timers, `ChoiceBlueprint`, `JunctionBlueprint`, `ForkBlueprint`, `JoinBlueprint`, and history defaults.
- Support static guard lookahead across chained border points and concurrent `ParallelBlueprint` entry fan-out (with default entry for untargeted regions). Also support composite `EntryPoint -> ExitPoint` pass-through and nested orthogonal `ExitPoint` barriers.
- Add `BorderPointValidationError`, `StateType.entryPoint`, `StateType.exitPoint`, `HsmState.debugLabel`, `HsmState.port`, and `MachineObserver.onTransitionConflict` for compile-time validation and observer diagnostics.
- Add a runnable border-point example in `example/border_points.dart` and expand `docs/advanced-states.md`, `docs/concepts.md`, `docs/serialization.md`, and `docs/plantuml.md`.

### Serialization and PlantUML

- Persist partial orthogonal `ExitPoint` arrivals in `Serializer` snapshots (`exitPointArrivals`). Hash synchronizing `ExitPoint` definitions into the SHA-1 fingerprint while keeping borderless 3.0.0 fingerprints unchanged.
- Reject colliding `'<EnumType>.<portName>'` border port keys on the same owning state at compile time, and reject active leaf regions or pseudostate `exitPointArrivals` during `decode()`.
- Render `<<entryPoint>>` and `<<exitPoint>>` nodes, chained border arrows, same-owner pass-throughs, and outer `JoinBlueprint -> ExitPoint` edges in `PlantUmlEncoder`. Omit `--`/`||` separators per `ParallelBlueprint` only when it contains cross-region pseudostates or border points, or when edges cross its region boundaries.

### Breaking changes

- Add `BorderPointValidationError` to the sealed `ValidationError` hierarchy and add `entryPoint` and `exitPoint` to `StateType`, requiring exhaustive switches to handle the new variants.
- Add nullable `String? get debugLabel` and `Enum? get port` to the sealed `HsmState` interface, and add `onTransitionConflict` to `MachineObserver` (affecting classes that use `implements MachineObserver`).
- Make `DefaultTransitionBlueprint.target` and `DefaultCompletionBlueprint.target` nullable (`S?`) so default branches can target `exit:` ports. Update their `copyWith` `target` parameter to `({S? to})? target`.
- Parameterize `BasicBlueprintHelpers` and blueprint `copyWith` extensions over port type parameters (`<S, E, Ent, Ext>`, `<S, Ent, Ext>`, `<S, E, Ent>`, and `<S, Ent>`) to preserve port types when transforming `PortMachineBlueprint` trees.
- Reject `defer` sets on composite and nested-parallel direct children of a `ParallelBlueprint` (`InvalidRegionError`, per UML 2.5.1 §14.2.2 and PSSM §8.5.5).
- Make `Machine.start()` throw `StateError` without entering the root state when an initial `JunctionBlueprint`, `ForkBlueprint`, `EntryPoint`, or `ExitPoint` chain has no passing guard or `defaultTransition`.
- See the [3.x to 4.0 migration guide](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/migration.md#migrating-from-3x-to-40) for upgrade details.

## 3.0.0

Version 3.0.0 aligns `hierarchical_state_machine` with UML 2.5.1 and PSSM v1.0. It seals the blueprint hierarchy, adds static junctions, join barriers, cancelable activities, relative timers, and default history transitions, and upgrades orthogonal dispatch and serialization.

> Upgrading from 2.x? Read the [2.x to 3.0 migration guide](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/migration.md) for API updates, runtime behavior changes, and snapshot rollback notes.

### New features

- Add `JunctionBlueprint` for static conditional routing that checks outgoing guards before exiting the source state.
- Add `JoinBlueprint` to synchronize completion transitions across orthogonal regions of a `ParallelBlueprint`.
- Add cancelable `doActivity` callbacks backed by `CancellationToken` (`isCancelled`, `cancelled`, and `whenCancelled`), cancelled synchronously on exit, stop, or termination.
- Add relative `after` timers (`AfterBlueprint`) on composite and parallel states, grouped per duration, cancelled on exit, and compatible with `fake_async`.
- Add `shallowHistoryDefault` and `deepHistoryDefault` (`HistoryDefaultBlueprint`) for composite states entered with history before any substate was visited.
- Add `ParallelBlueprint.defer` and two-phase orthogonal dispatch so deferrals take precedence over sibling transitions (PSSM `Deferred 004`).
- Add `const` constructors to `TransitionBlueprint`, `CompletionBlueprint`, `DefaultCompletionBlueprint`, `AfterBlueprint`, `ForkTransitionBlueprint`, and `HistoryDefaultBlueprint`.

### Runtime, serialization, and PlantUML

- Dispatch completion transitions before external events, auto-complete simple states with completion handlers, and complete regions via upward `TransitionKind.local` transitions.
- Make `Machine.stop()` and `TerminateBlueprint` one-shot and terminal, drain queued events as unhandled, isolate throwing `onExit` callbacks during stop, and close `onSettled`.
- Upgrade `Serializer` with parent-aware fingerprints, join arrival persistence, strict tree and pseudostate validation with rollback on error, and `v2.4.0` snapshot compatibility.
- Update `PlantUmlEncoder` to render junctions, joins, `doActivity`, `after` timers, and history defaults using collision-safe aliases.
- Add guides for [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md), [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md), [Serialization](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/serialization.md), and [PlantUML export](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/plantuml.md).

### Breaking changes

- Seal `BasicBlueprint`, mark concrete blueprint, runtime, error, and serializer classes `final`, and make `HsmState.path` unmodifiable.
- Make `ParallelBlueprint` extend `BasicBlueprint` directly instead of `CompositeBlueprint`, removing the unused `initial` and `initialAction` fields.
- Rename `ChoiceBlueprint.options` to `transitions`, drop the unused `E` type parameter on `CompletionBlueprint<S>`, and make `TransitionError.targetId` nullable.
- Add `MachineObserver.onAsyncError`, remove `MachineObserver.onEventDropped`, and remove `UnknownDefinitionTypeError`.
- Reject invalid parallel regions (`InvalidRegionError`), forks inside their target parallel state, cross-region transitions, orphaned `initialAction`, and pseudostate cycles during `blueprint.compile()`.
- Stop bubbling nested composite completion to enclosing states, and enter `deepHistoryDefault` or `initial` on unvisited deep history instead of leaving the composite childless.
- See the [2.x to 3.0 migration guide](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/migration.md) for the complete list of compile-time and runtime changes.

## 2.4.0

 - **FIX**: allow duplicate events with guards in blueprint (#15).
 - **FIX**: flutter's pinning of meta... (#12).
 - **FEAT**(machine): provide Serializer<S,E> from machine.
 - **FEAT**: add copyWith() functionality to blueprints (#16).
 - **FEAT**: serialization and deserialization of machines (#11).
 - **FEAT**: Export blueprints for rendering with PlantUML (#9).

# Hierarchial State Machine

## 2.3.0

* feat: copyWith() extensions to blueprints
* feat: find / replace extensions for machine & state blueprints.

## 2.2.2

* fix: allow duplicate events with guards in blueprint.

## 2.2.1

* reduce dependency version for flutter stable

## 2.2.0

* serialization and deserialization of machines
* internal: moved event numbering to each machine instance.

## 2.1.1

* pub.dev points are annoying

## 2.1.0

* Optional library to produce plantuml diagrams.
* `.to()` constructor for all transition blueprints.
* All `dynamic` -> `Object?` (should be non-breaking)
* `StateType` for runtime identification.
* Documentation updates.

## 2.0.0

2.0.0: PSSM Update

* Event Deferrals
* Fork, Choice, Terminate, and Final Psuedo states
* Deep and Shallow history
* Blueprints for cleaner composition
* Validation before starting an invalid machine
* Performance boost by precalculating all LCAs, state chains, and more.

## 1.0.0

Increased version number to 1.0 as the package is fairly stable.

## 0.0.2

* Update deps for dart 3.0

## 0.0.1

* Early release publishing
