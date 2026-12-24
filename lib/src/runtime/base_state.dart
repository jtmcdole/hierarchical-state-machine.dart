part of '../machine.dart';

/// The base unit of the state machine, capturing identity and tree structure.
sealed class BaseState<S, E> implements HsmState<S, E> {
  /// A unique identifier for this state.
  @override
  final S id;

  /// Human-readable debug label for border pseudostates, or `null` for
  /// standard user-declared states.
  @override
  final String? debugLabel;

  /// The enum port identifier for a border pseudostate, or `null` for standard
  /// states and non-border pseudostates.
  @override
  Enum? get port => null;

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
  BaseState(this.id, this.hsm, {this.parent, this.debugLabel}) {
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

    // PSSM Transition 011-C: an upward local transition targeting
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
    _enterBelowLca(
      lca,
      nextState,
      nextPath,
      lcaIndex,
      eventData: eventData,
      history: history,
    );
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

  /// Handles completion arrival at a [JoinState] (PSSM `Join 001–003`).
  ///
  /// When [outgoing] is `null` (non-final arrival), exits [this] and any
  /// intermediate composites up to the owning direct region of
  /// `join.sourceParallel` while leaving sibling regions active. When
  /// [outgoing] is non-null (final arrival), exits remaining active regions
  /// and `sourceParallel` up to the outgoing LCA, runs incoming and outgoing
  /// actions, and enters the outgoing target.
  void _transitionToJoin(
    JoinState<S, E> join, {
    ActionFunction<E?, Object?>? action,
    CompletionHandler<S, E>? outgoing,
    _JunctionResolution<S, E>? outgoingResolution,
  }) {
    if (outgoing == null) {
      hsm._notifyTransition(this, join, null, null, .external);
      final region = path[join.sourceParallel.path.length] as State<S, E>;
      if (identical(this, region)) {
        final released = <EventData<E>>{};
        region._exit(released: released);
        hsm._flushDeferredReplays(released);
      } else {
        _exitToLca(region, region.path);
      }
      if (!hsm.isRunning) return;
      action?.call(null, null);
      if (!hsm.isRunning) return;
      join._arrived.add(this);
      return;
    }

    final sourceParallel = join.sourceParallel;
    final outgoingAction = outgoing.action;
    void combinedAction(E? event, Object? data) {
      action?.call(event, data);
      if (!hsm.isRunning) return;
      join._arrived.clear();
      outgoingAction?.call();
    }

    sourceParallel._executeResolvedTransition(
      outgoing.target!,
      outgoingResolution!,
      kind: outgoing.kind,
      history: outgoing.history,
      lca: outgoing.lca,
      action: combinedAction,
    );
  }

  void _runWithJunctionResolution(
    _JunctionResolution<S, E> resolution,
    void Function() body,
  ) {
    if (resolution.initialChains.isEmpty) {
      body();
      return;
    }
    final previous = hsm._pendingJunctionChains;
    hsm._pendingJunctionChains = Map.of(resolution.initialChains);
    try {
      body();
    } finally {
      hsm._pendingJunctionChains = previous;
    }
  }

  void _executeResolvedTransition(
    BaseState<S, E> target,
    _JunctionResolution<S, E> resolution, {
    required TransitionKind kind,
    required HistoryType history,
    required BaseState<S, E>? lca,
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
  }) {
    _runWithJunctionResolution(resolution, () {
      if (resolution.directChain case final chain?) {
        _executeJunctionChain(
          this,
          chain,
          kind: kind,
          eventData: eventData,
          action: action,
        );
      } else {
        _transition(
          target,
          kind: kind,
          eventData: eventData,
          action: action,
          history: history,
          lca: lca,
        );
      }
    });
  }

  (TransitionKind, BaseState<S, E>?) _compoundJunctionGeometry(
    BaseState<S, E> source,
    List<EventHandler<S, E>> chain,
    TransitionKind incomingKind,
  ) {
    final finalTarget = chain.last.target!;
    final TransitionKind compoundKind;
    if (identical(source, finalTarget) || !finalTarget.hasLineage(source)) {
      compoundKind = .external;
    } else if (source.isAncestorOf(finalTarget)) {
      compoundKind = incomingKind;
    } else {
      compoundKind = chain.last.kind;
    }
    var compoundLca = compoundKind == .local
        ? (source.isAncestorOf(finalTarget) ? source : finalTarget)
        : lowestCommonAncestor(source, finalTarget);
    // An external fan-in junction outside a ParallelState can connect sibling
    // regions (R1 -> J -> R2); step above any enclosing ParallelState LCA so
    // the entire ParallelState exits and re-enters cleanly (and orthogonal
    // conflict detection sees the escape).
    while (compoundLca is ParallelState<S, E> &&
        !source.hasLineage(finalTarget)) {
      compoundLca = compoundLca.parent;
    }
    return (compoundKind, compoundLca);
  }

  /// Executes a pre-resolved static junction [chain] originating from [source]
  /// as a single UML compound transition (UML 2.5.1 §14.2.3.9.6).
  void _executeJunctionChain(
    BaseState<S, E> source,
    List<EventHandler<S, E>> chain, {
    TransitionKind kind = .local,
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
  }) {
    final finalHandler = chain.last;
    final finalTarget = finalHandler.target!;
    final (compoundKind, compoundLca) = _compoundJunctionGeometry(
      source,
      chain,
      kind,
    );

    hsm._notifyTransition(
      source,
      finalTarget,
      eventData?.event,
      eventData?.data,
      compoundKind,
    );

    void runCompoundActions(E? event, Object? data) {
      action?.call(event, data);
      if (!hsm.isRunning) return;
      for (final segment in chain) {
        segment.action?.call(event, data);
        if (!hsm.isRunning) return;
      }
    }

    // Upward local transition through a junction (e.g. s12 -> J -> s1).
    if (compoundKind == .local &&
        finalHandler.history == .none &&
        finalTarget is State<S, E> &&
        finalTarget.isAncestorOf(source)) {
      source._transitionUpwardLocal(
        finalTarget,
        eventData: eventData,
        action: runCompoundActions,
      );
      return;
    }

    final nextPath = finalTarget.path;
    final lcaIndex = compoundLca == null ? 0 : compoundLca.path.length;

    source._exitToLca(compoundLca, nextPath);
    if (!hsm.isRunning) return;

    runCompoundActions(eventData?.event, eventData?.data);
    if (!hsm.isRunning) return;

    _enterBelowLca(
      compoundLca,
      finalTarget,
      nextPath,
      lcaIndex,
      eventData: eventData,
      history: finalHandler.history,
    );
  }

  void _enterBelowLca(
    BaseState<S, E>? lca,
    BaseState<S, E> target,
    List<BaseState<S, E>> nextPath,
    int lcaIndex, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    if (lcaIndex >= nextPath.length) {
      // Target is the LCA itself (for example, a local transition to an
      // ancestor or self). Run _enter with an out-of-bounds index so it skips
      // re-running onEnter and falls through to history or initialState entry.
      target._enter(nextPath, lcaIndex, eventData: eventData, history: history);
      return;
    }
    if (lca is ParallelState<S, E>) {
      lca._enterRegionAndInactiveSiblings(
        nextPath,
        lcaIndex,
        eventData: eventData,
        history: history,
      );
      return;
    }
    nextPath[lcaIndex]._enter(
      nextPath,
      lcaIndex,
      eventData: eventData,
      history: history,
    );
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
        _exitParallelLca(lca, nextPath, released);
      case State<S, E>():
        // Composite LCA: exit its single active child subtree bottom-up while
        // keeping the LCA itself active.
        lca._regionCompleted = false;
        lca._completionDispatched = false;
        try {
          lca.active?._exit(released: released);
        } finally {
          _resetEnclosingAncestors(lca);
        }
      case ChoiceState<S, E>() ||
          JunctionState<S, E>() ||
          ForkState<S, E>() ||
          JoinState<S, E>() ||
          EntryPointState<S, E>() ||
          TerminateState<S, E>():
        break;
    }
    hsm._flushDeferredReplays(released);
  }

  void _exitParallelLca(
    ParallelState<S, E> lca,
    List<BaseState<S, E>> nextPath,
    Set<EventData<E>> released,
  ) {
    // ParallelState.active is always null because all regions are active
    // concurrently. For a local transition into one region, exit only that
    // region so sibling regions stay active; when targeting the parallel
    // state itself, exit every region.
    final regionIndex = lca.path.length;
    if (regionIndex < nextPath.length) {
      if (nextPath[regionIndex] case final State<S, E> region) {
        try {
          region._exit(released: released);
        } finally {
          lca._pruneJoinsForRegion(region);
          _resetEnclosingAncestors(lca);
        }
      }
      return;
    }
    try {
      for (final region in lca._children) {
        // Stop exiting further regions if an onExit callback stopped the
        // machine.
        if (!hsm.isRunning) return;
        region._exit(released: released);
      }
    } finally {
      lca._clearJoins();
      _resetEnclosingAncestors(lca);
    }
  }

  void _resetEnclosingAncestors(State<S, E> state) {
    State<S, E> child = state;
    for (var anc = state.parent; anc != null; child = anc, anc = anc.parent) {
      if (anc is ParallelState<S, E>) {
        anc._pruneJoinsForRegion(child);
      }
      anc._regionCompleted = false;
      anc._completionDispatched = false;
    }
  }

  @override
  String toString() {
    final type = '$runtimeType'.split('<').first;
    return '$type($id)';
  }
}
