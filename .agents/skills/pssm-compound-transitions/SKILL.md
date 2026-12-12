---
name: pssm-compound-transitions
description: >-
  Audits UML 2.5.1 and PSSM v1.0 compound transitions, orthogonal region
  synchronization, static lookahead, and completion propagation in
  hierarchical_state_machine. Use when implementing, modifying, debugging, or
  reviewing Junction, Join, Fork, Choice, ParallelState, upward local
  transitions, history defaults, or completion queues in this repository. Don't
  use for general Dart style or unrelated packages.
---

# PSSM Compound Transitions and Orthogonal State Machines

This repository-local checklist captures high-signal cross-feature failure modes for UML 2.5.1 and PSSM v1.0 compound transitions in `hierarchical_state_machine`. Check every applicable mode whenever changing runtime transition geometry, pseudostate lookahead, orthogonal dispatch, or completion state, and cross-reference `docs/specs/pssm.md`, `docs/specs/uml_2.5.1.md`, and the documented deviations table in `docs/concepts.md`.

## Cues

- Static compound-transition lookahead (`JunctionState`, `_resolveStaticTransition`, `_JunctionResolution`).
- Orthogonal synchronization barriers (`JoinState`, `_transitionToJoin`) or explicit region entry (`ForkState`).
- Two-phase orthogonal dispatch (`ParallelState._selectTransitions`, `_conflictsWithSiblings`, `_mergeRegionTransitions`).
- Pooled completion queues, upward `.local` region completion (`_transitionUpwardLocal`, PSSM `Transition 011-C`), or history default entry.

## Failure Modes

1. **Compound LCA mismatch:** Exit LCA is computed to an intermediate pseudostate (`JunctionState`, `ForkState`, `ChoiceState`) instead of `(originSource, finalTarget)` or `(sourceParallel, finalTarget)`, running transition actions before enclosing exits or skipping ancestor exits.
   - **Look at:** `lib/src/runtime/base_state.dart` (`_compoundJunctionGeometry`, `_executeJunctionChain`, `_transitionToJoin`) and `lib/src/blueprints/machine.dart` (`_effectiveKind` on junction endpoints).
   - **Settles it:** Write a test logging container `exit`, transition `action`, and target `entry` across `s0 -> Junction -> Fork -> P` and external fan-in `s11 -> Junction -> s1 (.local)` (`Executed`).
2. **Incomplete static lookahead on cross-pseudostate or explicit parallel entry:** Lookahead inspects only the leaf target, skipping newly entered `ParallelState` sibling regions along `lca..target` or `ForkState` branch targets and untargeted sibling regions.
   - **Look at:** `lib/src/runtime/junction_state.dart` (`_resolveStaticTransition`, `_resolveStaticTarget`, `_enter`) and `lib/src/runtime/choice_state.dart` (`_enter` on `defaultChoice`).
   - **Settles it:** Run a test targeting a parallel descendant (`wait -> p/r1/r1a`) or `ForkState` when an untargeted sibling region has a failing initial `JunctionState`, asserting the source stays active (`Executed`).
3. **Orthogonal conflict blindness:** Sibling conflict detection checks intermediate pseudostate geometry instead of unwrapping `JunctionState` or `ForkState` target LCAs, letting a lower-priority region escape and clobber an earlier sibling.
   - **Look at:** `lib/src/runtime/parallel_state.dart` (`_conflictsWithSiblings`, `_mergeRegionTransitions`) and `lib/src/runtime/state.dart` (`_SelectedTransition.effectiveGeometry`).
   - **Settles it:** Run a test racing an earlier intra-region transition (`R1`) against a later region transitioning through a local `ForkState` or `JunctionState` to an external target (`Executed`).
4. **Parent completion or barrier state desynchronization:** A child reopening via an intra-region or local transition resets only its immediate parent, leaving enclosing `ParallelState._completionDispatched` stuck `true` or `JoinState._arrived` stale.
   - **Look at:** `lib/src/runtime/state.dart` (`_activateOnEnter`), `lib/src/runtime/base_state.dart` (`_exitToLca`, `_transitionUpwardLocal`), and `lib/src/runtime/parallel_state.dart` (`_exit`, `onChildFinal`).
   - **Settles it:** Run two tests: (a) reopen a region locally after a failed `ParallelState` completion guard and re-complete; (b) arrive at a `JoinState`, reset that region locally or via region event, then complete the sibling (`Executed`).

## Hypothesis Templates

- "Transition `<src> -> <pseudoA> -> <pseudoB> -> <dst>` skips static lookahead or computes the wrong exit LCA."
- "Entering `<parallel_substate>` directly skips static lookahead on sibling region `<sibling>`'s initial junction."
- "In `<parallel_state>`, a region transition through `<fork_or_junction>` to an escaping target bypasses `_conflictsWithSiblings`."
- "Reopening `<region>` via a local or intra-region transition leaves `<enclosing_parallel>`'s `_completionDispatched` or `<join>`'s `_arrived` stale."
- "External fan-in `<junction>` normalizes `.local` to `.external` at compile time before seeing runtime `(originSource, finalTarget)` lineage."
