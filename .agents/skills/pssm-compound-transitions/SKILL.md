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

1. **Compound LCA mismatch:** Exit LCA is computed to an intermediate pseudostate (`JunctionState`, `ChoiceState`) instead of `(originSource, finalTarget)` or `(sourceParallel, finalTarget)`, running transition actions before enclosing exits or skipping ancestor exits. Note: a container-local `ForkState` targeting an outside `ParallelState` intentionally follows PSSM §8.5.3/§8.5.7 and UML Fig. 14.2 segment-by-segment exit/action order (do NOT flag as a bug).
   - **Look at:** `lib/src/runtime/base_state.dart` (`_compoundJunctionGeometry`, `_executeJunctionChain`, `_transitionToJoin`) and `lib/src/blueprints/machine.dart` (`_effectiveKind` on junction endpoints).
   - **Settles it:** Write a test logging container `exit`, transition `action`, and target `entry` across `s0 -> Junction -> Fork -> P` and internal vs. external fan-in `s11 -> Junction -> s1 (.local)` (per UML 2.5.1 §14.2.3.8.1 and `docs/advanced-states.md`, an internal junction inside `s1` preserves upward `.local` completion without exiting `s1`, while an external junction outside `s1` exits `s1`) (`Executed`).
2. **Incomplete static lookahead on cross-pseudostate or explicit parallel entry:** Lookahead inspects only the leaf target, skipping newly entered `ParallelState` sibling regions along `lca..target` or `ForkState` branch targets and untargeted sibling regions.
   - **Look at:** `lib/src/runtime/junction_state.dart` (`_resolveStaticTransition`, `_resolveStaticTarget`, `_enter`) and `lib/src/runtime/choice_state.dart` (`_enter` on `defaultChoice`).
   - **Settles it:** Run a test targeting a parallel descendant (`wait -> p/r1/r1a`) or `ForkState` when an untargeted sibling region has a failing initial `JunctionState`, asserting the source stays active (`Executed`).
3. **Orthogonal conflict blindness:** Sibling conflict detection checks intermediate pseudostate geometry instead of unwrapping `JunctionState`, `ForkState`, or `selected.resolution.initialChains` (initial-entry and fork-branch junctions escaping `ParallelState`), letting a lower-priority region escape and clobber an earlier sibling.
   - **Look at:** `lib/src/runtime/parallel_state.dart` (`_conflictsWithSiblings`, `_targetEscapesParallel`, `_mergeRegionTransitions`) and `lib/src/runtime/state.dart` (`_SelectedTransition.effectiveGeometry`).
   - **Settles it:** Run tests racing an earlier intra-region transition (`R1`) against a later region transitioning through a local `ForkState`, a direct `JunctionState`, or a composite whose `initial` `JunctionState` exits to an external target (`Executed`).
4. **Parent completion, barrier state, or emptied-parallel desynchronization:** A child or nested `ParallelState` (`OuterP -> InnerP -> IR1`) reopening via an intra-region or local transition resets only its immediate parent, leaving enclosing `OuterP._completionDispatched` stuck `true`, outer `JoinState._arrived` stale, or emptied `InnerP` sibling regions inactive.
   - **Look at:** `lib/src/runtime/state.dart` (`_activateOnEnter`, `_resetAncestorsOnEnter`), `lib/src/runtime/base_state.dart` (`_enterBelowLca`, `_exitParallelLca`, `_resetEnclosingAncestors`, `_transitionUpwardLocal`), and `lib/src/runtime/parallel_state.dart` (`_enterRegionAndInactiveSiblings`, `_exit`, `onChildFinal`).
   - **Settles it:** Run tests for nested `ParallelState` (`OuterP -> InnerP -> IR1`): (a) reopen a resting region locally after a failed `OuterP` completion guard and re-complete; (b) arrive at an outer `JoinState`, reopen `InnerP` locally to `IR1`, round-trip through `Serializer`, and verify completing `OuterR2` does not spuriously fire the join; (c) reopen an emptied `InnerP` locally to `IR1` (directly and via junction) and verify inactive sibling `IR2` re-enters while already-active siblings do not (`Executed`).

## Hypothesis Templates

- "Transition `<src> -> <pseudoA> -> <pseudoB> -> <dst>` skips static lookahead or computes the wrong exit LCA."
- "Entering `<parallel_substate>` directly skips static lookahead on sibling region `<sibling>`'s initial junction."
- "In `<parallel_state>`, a region transition through `<fork_or_junction>` or a target's `initialChains` to an escaping target bypasses `_conflictsWithSiblings`."
- "Reopening `<region>` (including nested `OuterP -> InnerP -> IR1`) via a local or intra-region transition leaves `<enclosing_parallel>`'s `_completionDispatched` or `<join>`'s `_arrived` stale, or fails to re-enter inactive siblings."
- "Internal junction `<junction>` inside `<composite>` exits `<composite>` on an upward `.local` branch instead of completing it, or an external junction outside `<composite>` skips exiting `<composite>`."
