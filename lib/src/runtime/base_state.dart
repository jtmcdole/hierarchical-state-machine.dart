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
  late final List<BaseState<S, E>> path;

  /// Creates a new [BaseState] with the specified identity and hierarchy.
  BaseState(this.id, this.hsm, {this.parent}) {
    path = List.unmodifiable([...?parent?.path, this]);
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
    HistoryType history = .none,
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
    HistoryType history = .none,
  }) {
    hsm._notifyTransition(
      this,
      nextState,
      eventData?.event,
      eventData?.data,
      kind,
    );

    // Hybrid A3 (PSSM Transition 011-C): an upward local transition targeting
    // an enclosing composite or parallel state without history exits the active
    // substate below the owning region, runs the action, skips re-entering
    // initial, and marks that region completed.
    if (kind == .local &&
        history == .none &&
        nextState is State<S, E> &&
        nextState.isAncestorOf(this)) {
      _transitionUpwardLocal(nextState, eventData: eventData, action: action);
      return;
    }

    final nextPath = nextState.path;
    // Optimization: we can calculate the first entry index below LCA directly
    // from the path length because LCA is an ancestor of nextState (or null).
    final lcaIndex = lca == null ? 0 : lca.path.length;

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

  void _transitionUpwardLocal(
    State<S, E> target, {
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
  }) {
    final completingState = target is ParallelState<S, E>
        ? path[target.path.length] as State<S, E>
        : target;

    _exitToLca(completingState, target.path);
    if (!hsm.isRunning) return;

    action?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning || !completingState.isActive) return;

    completingState._regionCompleted = true;
    completingState._completionDispatched = false;
    hsm._enqueueCompletion(completingState);
  }

  void _exitToLca(BaseState<S, E>? lca, List<BaseState<S, E>> nextPath) {
    final released = <EventData<E>>{};
    switch (lca) {
      case null:
        // External transition on root: no ancestor stays active, so exit the
        // entire active tree bottom-up including root.
        hsm._root._exit(released: released);
      case ParallelState<S, E>():
        lca._regionCompleted = false;
        lca._completionDispatched = false;
        // ParallelState.active is always null because all regions are active
        // concurrently. For a local transition into one region, exit only that
        // region so sibling regions stay active; when targeting the parallel
        // state itself, exit every region.
        final regionIndex = lca.path.length;
        if (regionIndex < nextPath.length) {
          if (nextPath[regionIndex] case final State<S, E> region) {
            region._exit(released: released);
          }
        } else {
          for (final region in lca._children) {
            // Stop exiting further regions if an onExit callback stopped the
            // machine.
            if (!hsm.isRunning) return;
            region._exit(released: released);
          }
        }
      case State<S, E>():
        // Composite LCA: exit its single active child subtree bottom-up while
        // keeping the LCA itself active.
        lca._regionCompleted = false;
        lca._completionDispatched = false;
        lca.active?._exit(released: released);
      case ChoiceState<S, E>() || ForkState<S, E>() || TerminateState<S, E>():
        break;
    }
    hsm._flushDeferredReplays(released);
  }

  @override
  String toString() {
    final type = '$runtimeType'.split('<').first;
    return '$type($id)';
  }
}
