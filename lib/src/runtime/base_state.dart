part of '../machine.dart';

/// The base unit of the state machine, capturing identity and tree structure.
sealed class BaseState<S, E> implements HsmState<S, E> {
  /// A unique identifier for this state.
  @override
  final S id;

  /// The machine this state is attached to.
  final Machine<S, E> hsm;

  /// The parent of this state if we are not the root of the machine.
  ///
  /// Only [State] (and subclasses like [ParallelState]) can be parents.
  @override
  final State<S, E>? parent;

  /// The state path from root to this state.
  @override
  final List<BaseState<S, E>> path = <BaseState<S, E>>[];

  /// Creates a new [BaseState] with the specified identity and hierarchy.
  BaseState(this.id, this.hsm, {this.parent}) {
    path.addAll(parent?.path ?? []);
    path.add(this);
  }

  /// Returns true if we are a descendant of [ancestor].
  bool isDescendantOf(BaseState<S, E> ancestor) {
    if (path.length <= ancestor.path.length) return false;
    // Since ancestor is in our path, it must be at its own depth index
    // if the ancestry holds true.
    return path[ancestor.path.length - 1] == ancestor;
  }

  /// Returns true if we are an ancestor of [descendant].
  bool isAncestorOf(BaseState<S, E> descendant) =>
      descendant.isDescendantOf(this);

  /// Returns true if we share a lineage with [relative].
  bool hasLineage(BaseState<S, E> relative) =>
      identical(this, relative) ||
      isDescendantOf(relative) ||
      relative.isDescendantOf(this);

  /// Whether this state is the root of the machine.
  bool get isRoot => hsm.root == this;

  /// Whether this state is currently active.
  @override
  bool get isActive;

  /// Performs entrance logic for this state and any active child, recursively.
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    // ignore: unused_element_parameter
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = HistoryType.none,
  });

  /// Transitions from this state, and any active substates, to [nextState].
  ///
  /// The [local] parameter only applies to ancestor <-> descendant
  /// transitions. It avoids extra exit/re-entry of the main source / target
  /// state.
  ///     local:           non-local:
  ///     ┌──────|s1|──┐    ┌─────|s1|────┐
  ///     │   ┌──|s11|┐│    │  ┌──|s11|┐  │
  ///     │<--│       ││  /-┼--│       │<-┼-
  ///     │-->│       ││  \>│  │       │  │ |
  ///     │   └───────┘│    │  └───────┘  │-/
  ///     └────────────┘    └─────────────┘
  ///
  /// The triggering [event] and [data] are passed to the optional [action].
  void _transition(
    BaseState<S, E> nextState, {
    required BaseState<S, E>? lca,
    TransitionKind kind = .local,
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
    HistoryType history = HistoryType.none,
  }) {
    hsm._notifyTransition(
      this,
      nextState,
      eventData?.event,
      eventData?.data,
      kind,
    );

    var nextPath = nextState.path;
    // Optimization: we can calculate the LCA index from the path length
    // because we know LCA is an ancestor of nextState (or null).
    var lcaIndex = lca == null ? -1 : lca.path.length - 1;

    // LCA is common to both and if they share lineage (thus local), we want
    // to skip forward to the first state being entered.
    lcaIndex++;

    // Transition pipeline:
    // 1. Exit active states below the LCA bottom-up.
    // 2. Run the transition action.
    // 3. Enter nextPath top-down starting below the LCA.
    _exitToLca(lca, nextPath);
    // An onExit callback can stop the machine; abort before running the action
    // or entering the target.
    if (!hsm.isRunning) return;

    action?.call(eventData?.event, eventData?.data);
    // An action callback can stop the machine; abort before entering target.
    if (!hsm.isRunning) return;

    // Enter along nextPath starting at the first state below the LCA.
    if (lcaIndex < nextPath.length) {
      nextPath[lcaIndex]._enter(
        nextPath,
        lcaIndex,
        eventData: eventData,
        history: history,
      );
    } else {
      // Target is the LCA itself (for example, a local transition to an
      // ancestor or self). Run _enter with an out-of-bounds index so it skips
      // re-running onEnter and falls through to history or initialState entry.
      nextState._enter(
        nextPath,
        lcaIndex,
        eventData: eventData,
        history: history,
      );
    }
  }

  void _exitToLca(BaseState<S, E>? lca, List<BaseState<S, E>> nextPath) {
    switch (lca) {
      case null:
        // External transition on root: no ancestor stays active, so exit the
        // entire active tree bottom-up including root.
        hsm._root._exit(nextPath);
      case ParallelState<S, E>():
        // ParallelState.active is always null because all regions are active
        // concurrently. For a local transition into one region, exit only that
        // region so sibling regions stay active; when targeting the parallel
        // state itself, exit every region.
        final regionIndex = lca.path.length;
        if (regionIndex < nextPath.length) {
          if (nextPath[regionIndex] case final State<S, E> region) {
            region._exit(nextPath);
          }
        } else {
          for (final region in lca._children) {
            // Stop exiting further regions if an onExit callback stopped the
            // machine.
            if (!hsm.isRunning) return;
            region._exit(nextPath);
          }
        }
      case State<S, E>():
        // Composite LCA: exit its single active child subtree bottom-up while
        // keeping the LCA itself active.
        lca.active?._exit(nextPath);
      default:
        break;
    }
  }

  @override
  String toString() {
    final type = '$runtimeType'.split('<').first;
    return '$type($id)';
  }
}

/// Provides a helper method to create [ForkTransition]s.
extension ForkTargetExtension<S, E> on BaseState<S, E> {
  /// Returns a [ForkTransition] targeting this state.
  ///
  /// This is a convenience helper for building [ForkState] children.
  /// You can optionally specify an [action] to run when this branch is entered,
  /// and a [history] restoration strategy.
  ForkTransition<S, E> forkTarget({
    ActionFunction<E?, Object?>? action,
    HistoryType history = HistoryType.none,
  }) => ForkTransition(target: this, action: action, history: history);
}
