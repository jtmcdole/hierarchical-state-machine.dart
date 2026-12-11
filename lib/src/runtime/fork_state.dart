part of '../machine.dart';

/// Defines an explicit target for one region of a [ForkState].
///
/// A [ForkTransition] specifies a [target] state within an orthogonal region
/// of a [ParallelState], along with an optional [action] to execute during
/// the transition and a [history] type for entry.
class ForkTransition<S, E> {
  /// The destination state for this branch of the fork.
  final BaseState<S, E> target;

  /// The lowest common ancestor between the source state and the target state.
  /// Pre-calculated during compilation for performance.
  BaseState<S, E>? lca;

  /// An optional effect behavior executed when this branch is taken.
  final ActionFunction<E?, Object?>? action;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// A [ForkTransition] specifies a [target] state within an orthogonal region
  /// of a [ParallelState], along with an optional [action] to execute during
  /// the transition and a [history] type for entry.
  ForkTransition({
    required this.target,
    this.action,
    this.history = HistoryType.none,
  });

  @override
  String toString() => 'ForkTransition(target: $target, history: $history)';
}

/// A pseudo-state that splits a transition into multiple simultaneous paths
/// targeting different regions of a [ParallelState].
///
/// Forks serve to enter a [ParallelState] at specific, non-default states
/// in its orthogonal regions.
///
/// Validation is performed during compilation. A valid fork must:
/// 1. Have at least two target transitions.
/// 2. Have a [ParallelState] as the Lowest Common Ancestor (LCA) of all targets.
/// 3. Have no more targets than there are regions in that [ParallelState].
/// 4. Target each orthogonal region at most once.
base class ForkState<S, E> extends BaseState<S, E> {
  /// The set of simultaneous transitions outgoing from this fork.
  final List<ForkTransition<S, E>> children;
  ParallelState<S, E>? _targetsLca;

  /// The lowest common ancestor between this fork state and its target
  /// parallel state. Pre-calculated during compilation.
  late final BaseState<S, E>? lca;

  /// Fork states are transient and never "active" in a resting sense.
  @override
  bool get isActive => false;

  /// The parallel state that is the lowest common ancestor of all fork targets.
  @visibleForTesting
  ParallelState<S, E>? get targetsLca => _targetsLca;
  set targetsLca(ParallelState<S, E>? value) => _targetsLca = value;

  /// Forks serve to enter a [ParallelState] at specific, non-default states
  /// in its orthogonal regions.
  ///
  /// Validation is performed during compilation. A valid fork must:
  /// 1. Have at least two target transitions.
  /// 2. Have a [ParallelState] as the Lowest Common Ancestor (LCA) of all targets.
  /// 3. Have no more targets than there are regions in that [ParallelState].
  /// 4. Target each orthogonal region at most once.
  ForkState(super.id, super.hsm, {required this.children, super.parent});

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = HistoryType.none,
  }) {
    hsm.observer.onStateEnter(this);

    final p = _targetsLca;
    if (p == null) {
      throw StateError('ForkState $id was not compiled correctly.');
    }

    final nextPath = p.path;
    final exitLca = lca;
    // Optimization: we can calculate the LCA index from the path length
    // because we know LCA is an ancestor of P (or null).
    final lcaIndex = exitLca == null ? -1 : exitLca.path.length - 1;

    // 4-phase fork flow:
    // 1. Exit active states below exitLca (between this fork and target p).
    // 2. Run all fork branch actions before entering any target-side states.
    // 3. Activate intermediate ancestors between exitLca and p (excluding p),
    //    default-entering sibling regions of any outer ParallelState along the
    //    path.
    // 4. Enter target parallel state p via enterWith().
    _exitToLca(exitLca, nextPath, lcaIndex + 1);
    if (!hsm.isRunning) return;

    for (final child in children) {
      child.action?.call(eventData?.event, eventData?.data);
      // Abort before entering target states if a branch action stopped the
      // machine.
      if (!hsm.isRunning) return;
    }

    if (!_enterAncestors(nextPath, lcaIndex, eventData)) return;

    p.enterWith(children, eventData: eventData);
  }

  // Walks nextPath from just below exitLca down to p's parent, activating each
  // inactive ancestor top-down. Returns false if an onEnter or sibling region
  // entry exits, resets, or stops the machine.
  bool _enterAncestors(
    List<BaseState<S, E>> nextPath,
    int lcaIndex,
    EventData<E>? eventData,
  ) {
    for (var i = lcaIndex + 1; i < nextPath.length - 1; i++) {
      final s = nextPath[i];
      if (s is! State<S, E> || s.isActive) continue;
      if (!_enterAncestor(s, nextPath[i + 1], eventData)) return false;
    }
    return true;
  }

  bool _enterAncestor(
    State<S, E> state,
    BaseState<S, E> nextState,
    EventData<E>? eventData,
  ) {
    if (state is ParallelState<S, E>) {
      // Entering an outer parallel ancestor must also default-enter its other
      // regions; nextState is the region on the path toward p, which the outer
      // loop enters next.
      final generation = ++state._entryGeneration;
      state._activateOnEnter();
      if (state._isEntryInterrupted(generation)) return false;
      _enterParallelSiblings(state, nextState, eventData, generation);
      return !state._isEntryInterrupted(generation);
    }

    state.isActive = true;
    if (!state.isRoot) {
      state.parent?._active = state;
      state.parent?._history = state;
    }
    hsm.observer.onStateEnter(state);
    state.onEnter?.call();
    // Stop if onEnter exited this ancestor or stopped the machine.
    return state.isActive && hsm.isRunning;
  }

  void _enterParallelSiblings(
    ParallelState<S, E> parallel,
    BaseState<S, E> targetRegion,
    EventData<E>? eventData,
    int generation,
  ) {
    for (final region in parallel.regions) {
      if (parallel._isEntryInterrupted(generation)) break;
      if (region != targetRegion) {
        region._enter([region], 0, eventData: eventData);
      }
    }
  }
}
