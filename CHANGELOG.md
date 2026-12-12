# Change Log

All notable changes to this project will be documented in this file.
See [Conventional Commits](https://conventionalcommits.org) for commit guidelines.

## 3.0.0

### Breaking changes

- Added `InvalidRegionError` to the sealed `ValidationError` hierarchy. Exhaustive switches on `ValidationError` must handle `InvalidRegionError`.
- `MachineBlueprint.compile()` now rejects non-region direct children of `ParallelBlueprint` with `InvalidRegionError`. It also rejects cross-region transitions (event, choice, completion, and fork) and targetless choice options with `TransitionError`.
- `Machine.stop()` and entering a `TerminateBlueprint` are now one-shot and terminal. A stopped or terminated machine clears its queues, active flags, history, and `onSettled` stream, and rejects further `start()` and `Serializer.decode()` calls. Compile a new `Machine` to run again or restore from a snapshot.
- `StateTypeExtension` is now parameterized as `StateTypeExtension<S, E>` on `HsmState<S, E>`.

### New features

- Exported `TransitionError` and `InvalidRegionError` from the package barrel.
- Added `TransitionBlueprint.transitions` to recursively expand `TransitionBlueprint.any` branches in declaration order.
- Added guides under `docs/` covering core concepts, advanced states, serialization, and PlantUML export.

### Bug fixes

- Queued re-entrant `handle()` calls during `Machine.start()` and `Serializer.decode()` wake-up, and waited for active event handling before completing `Machine.settled`.
- Fixed `Machine.settled` so reading it inside `onTerminated`, `onMachineStopped`, or right after `stop()` during startup or actions completes without throwing.
- Prevented throwing `MachineObserver.onEventHandling` and `MachineObserver.onEventError` callbacks from wedging event dispatch.
- Made `Serializer.decode()` validate snapshot links (`activeId`, `historyId`, `deferrals`, `nextEventId`) upfront and roll back on failure. It now runs synchronously to prevent concurrent decode and `stop()` races.
- Copied input lists in `TransitionBlueprint.any` so caller mutations and cycles cannot change transition branches.
- Fixed `ParallelState` lifecycle ordering, shallow history on explicit region paths, declaration-order dispatch after exit, reset, or re-entry, and mid-entry exit and termination guards.
- Fixed internal completion handlers on parallel regions so they still notify the enclosing `ParallelState` when finishing last.
- Fixed deep history fallback to `initialState` when history is empty.
- Fixed recursive exits for `null` and `ParallelState` LCAs, completion action ordering, and direct-final scoping.
- Fixed `ForkState` ancestor activation, outer parallel sibling entry, and nested `TransitionBlueprint.any` expansion in composite and choice states.
- Guarded transition, exit, guard, and entry callbacks against mid-transition `Machine.stop()`.
- Fixed `PlantUmlEncoder` support for `TransitionBlueprint.any` and `CompletionBlueprint` transitions, and removed mutable state and `dynamic` parameters.
- Enabled strict analyzer checks (`strict-casts`, `strict-inference`, `strict-raw-types`) and fixed CI and tooling exit code propagation.

## 2026-07-01

### Changes

---

Packages with breaking changes:

 - There are no breaking changes in this release.

Packages with other changes:

 - [`hierarchical_state_machine` - `v2.4.0`](#hierarchical_state_machine---v240)

---

#### `hierarchical_state_machine` - `v2.4.0`

 - **FIX**: allow duplicate events with guards in blueprint (#15).
 - **FIX**: flutter's pinning of meta... (#12).
 - **FEAT**(machine): provide Serializer<S,E> from machine.
 - **FEAT**: add copyWith() functionality to blueprints (#16).
 - **FEAT**: serialization and deserialization of machines (#11).
 - **FEAT**: Export blueprints for rendering with PlantUML (#9).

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
