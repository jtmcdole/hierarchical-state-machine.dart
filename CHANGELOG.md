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
