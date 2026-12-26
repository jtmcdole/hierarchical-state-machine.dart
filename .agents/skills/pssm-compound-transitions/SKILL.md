---
name: pssm-compound-transitions
description: >-
  Audits UML 2.5.1 and PSSM v1.0 compound transitions, orthogonal region
  synchronization, static lookahead, and completion propagation in
  hierarchical_state_machine. Use when implementing, modifying, debugging, or
  reviewing EntryPoint, ExitPoint, border pseudostates, Junction, Join, Fork,
  Choice, ParallelState, upward local transitions, history defaults, or
  completion queues in this repository. Don't use for general Dart style or
  unrelated packages.
---

# PSSM Compound Transitions and Orthogonal State Machines

This repository-local checklist captures high-signal cross-feature failure modes for UML 2.5.1 and PSSM v1.0 compound transitions in `hierarchical_state_machine`. Check every applicable mode whenever changing runtime transition geometry, pseudostate lookahead, orthogonal dispatch, or completion state, and cross-reference `docs/specs/pssm.md`, `docs/specs/uml_2.5.1.md`, and the documented deviations table in `docs/concepts.md`.

## Cues

- Static compound-transition lookahead (`JunctionState`, `EntryPointState`, `ExitPointState`, `_resolveStaticTransition`, `_ResolutionAccept`, `_JunctionResolution`).
- Orthogonal synchronization barriers (`JoinState`, `ExitPointState.isSynchronizing`, `_transitionToJoin`, `_transitionToExitPoint`) or explicit region entry (`ForkState`, `ParallelState._resolveConcurrentEntry`).
- Two-phase orthogonal dispatch (`ParallelState._selectTransitions`, `_conflictsWithSiblings`, `transitionDomain`, `_mergeRegionTransitions`).
- Pooled completion queues, RTC-scoped deferred-event release buffering (`Machine._pendingDeferredReleases`), upward `.local` region completion (`_transitionUpwardLocal`, PSSM `Transition 011-C`), or history default entry.

## Failure Modes

1. **Compound LCA mismatch:** Exit LCA is computed to an intermediate pseudostate (`JunctionState`, `ChoiceState`) instead of `(originSource, finalTarget)` or `(sourceParallel, finalTarget)`, running transition actions before enclosing exits or skipping ancestor exits. Note: a container-local `ForkState` targeting an outside `ParallelState` intentionally follows PSSM §8.5.3/§8.5.7 and UML Fig. 14.2 segment-by-segment exit/action order (do NOT flag as a bug).
   - **Look at:** `lib/src/runtime/base_state.dart` (`_compoundJunctionGeometry`, `_executeJunctionChain`, `_transitionToJoin`) and `lib/src/blueprints/machine.dart` (`_effectiveKind` on junction endpoints).
   - **Settles it:** Write a test logging container `exit`, transition `action`, and target `entry` across `s0 -> Junction -> Fork -> P` and internal vs. external fan-in `s11 -> Junction -> s1 (.local)` (per UML 2.5.1 §14.2.3.8.1 and `docs/advanced-states.md`, an internal junction inside `s1` preserves upward `.local` completion without exiting `s1`, while an external junction outside `s1` exits `s1`) (`Executed`).
2. **Incomplete static lookahead or CPS backtracking on cross-pseudostate, border-point, or explicit parallel entry:** Lookahead inspects only the leaf target, drops tentative arrivals across nested parallels, or skips backtracking when an earlier region's parking arrival dead-ends a later region's synchronizing `ExitPointState`.
   - **Look at:** `lib/src/runtime/junction_state.dart` (`_resolveStaticTransition`, `_resolveTargetWithAncestors`, `_resolveTargetFromIndex`, `_mergeExitPointArrivals`), `lib/src/runtime/parallel_state.dart` (`_resolveConcurrentEntry`, `_resolveConcurrentEntryStep`), `lib/src/runtime/entry_point_state.dart`, `lib/src/runtime/exit_point_state.dart`, and `lib/src/runtime/choice_state.dart` (`_enter` on `defaultChoice`).
   - **Settles it:** Run tests targeting a parallel descendant (`wait -> p/r1/r1a`), `ForkState`, `EntryPointState`, deep history, or `Machine.start()` with coupled synchronizing `ExitPointState`s and nested parallels, asserting backtracking picks the jointly acceptable configuration or disables the transition before exiting (`Executed`).
3. **Orthogonal conflict blindness:** Sibling conflict detection checks intermediate pseudostate geometry instead of folding `transitionDomain` across every `JunctionState`, `ForkState`, `EntryPointState`, `ExitPointState`, and initial-entry chain, letting a lower-priority region escape and clobber an earlier sibling.
   - **Look at:** `lib/src/runtime/parallel_state.dart` (`_conflictsWithSiblings`, `_mergeRegionTransitions`, `_conflictsWithSelected`) and `lib/src/runtime/state.dart` (`_SelectedTransition.transitionDomain`).
   - **Settles it:** Run tests racing an earlier intra-region transition (`R1`) against a later region transitioning through a local `ForkState`, a direct `JunctionState`, `Junction -> ExitPoint`, nested `ExitPoint -> outer ExitPoint`, `EntryPoint -> Junction -> outside`, or a composite whose `initial` `JunctionState` exits to an external target (`Executed`).
4. **Parent completion, barrier state, or emptied-parallel desynchronization:** A child or nested `ParallelState` (`OuterP -> InnerP -> IR1`) reopening via an intra-region or local transition resets only its immediate parent, leaving enclosing `OuterP._completionDispatched` stuck `true`, outer `JoinState._arrived` or `ExitPointState._arrivedRegions` stale, or emptied `InnerP` sibling regions inactive.
   - **Look at:** `lib/src/runtime/state.dart` (`_activateOnEnter`, `_resetAncestorsOnEnter`), `lib/src/runtime/base_state.dart` (`_enterBelowLca`, `_exitParallelLca`, `_resetEnclosingAncestors`, `_transitionUpwardLocal`, `_transitionToExitPoint`), and `lib/src/runtime/parallel_state.dart` (`_enterRegionAndInactiveSiblings`, `_pruneBarriersForRegion`, `_clearBarriers`, `_exit`, `onChildFinal`).
   - **Settles it:** Run tests for nested `ParallelState` (`OuterP -> InnerP -> IR1`): (a) reopen a resting region locally after a failed `OuterP` completion guard and re-complete; (b) arrive at an outer `JoinState` or synchronizing `ExitPointState`, reopen `InnerP` locally to `IR1`, round-trip through `Serializer`, and verify completing `OuterR2` does not spuriously fire the barrier; (c) reopen an emptied `InnerP` locally to `IR1` (directly and via junction) and verify inactive sibling `IR2` re-enters while already-active siblings do not (`Executed`).
5. **External-to-interior junction exit or deferral replay inversion:** An external transition (or `owner --(.external)-->`) reaches an interior `JunctionState -> owner::exit` without entering `owner`, or multi-segment exits flush deferred events eagerly per segment instead of once per RTC step.
   - **Look at:** `lib/src/blueprints/border_points.dart` (`_validateJunctionExitSources`), `lib/src/runtime/base_state.dart` (`_transitionToExitPoint`, `_exitToLca`), and `lib/src/machine.dart` (`_pendingDeferredReleases`, `_flushPendingDeferredReplays`).
   - **Settles it:** Verify `compile()` rejects external and `owner --(.external)-->` paths into exit-reaching junctions while runtime executes `owner --(.local)--> j -> owner::exit` (PSSM `Transition 011-D`) and replays multi-segment deferred events in strict FIFO arrival order (`Executed`).

## Hypothesis Templates

- "Transition `<src> -> <pseudoA> -> <pseudoB> -> <dst>` skips static lookahead, loses tentative barrier arrivals, or computes the wrong exit LCA / `transitionDomain`."
- "Entering `<parallel_substate>` directly or via `Machine.start()` skips static lookahead or CPS backtracking on sibling region `<sibling>`."
- "In `<parallel_state>`, a region transition through `<fork_junction_or_border>` to an escaping target bypasses `_conflictsWithSiblings`."
- "Reopening `<region>` (including nested `OuterP -> InnerP -> IR1`) via a local or intra-region transition leaves `<enclosing_parallel>`'s `_completionDispatched`, `<join>`'s `_arrived`, or `<exitPoint>`'s `_arrivedRegions` stale, or fails to re-enter inactive siblings."
- "Internal junction `<junction>` inside `<composite>` exits `<composite>` on an upward `.local` branch instead of completing it (or restoring history), or an external junction outside `<composite>` skips exiting `<composite>`."
