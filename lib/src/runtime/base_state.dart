part of '../machine.dart';

/// The base unit of the state machine, capturing identity and tree structure.
sealed class BaseState<S, E> implements HsmState<S, E> {
  /// A unique identifier for this state.
  @override
  final S id;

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

  /// Handles arrival at a user [JoinState] (PSSM `Join 001–003`).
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
    _JoinOutgoingMatch<S, E>? outgoing,
  }) {
    if (outgoing == null) {
      hsm._notifyTransition(this, join, null, null, .external);
      _exitRegionForParallel(join.sourceParallel);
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
      outgoingAction?.call(event, data);
    }

    sourceParallel._executeResolvedTransition(
      outgoing.target,
      outgoing.resolution,
      kind: outgoing.kind,
      history: outgoing.history,
      lca: outgoing.lca,
      action: combinedAction,
    );
  }

  /// Handles arrival at a first-class [ExitPointState] (PSSM §8.5.7.2 /
  /// `Exiting 004`, `Exit 001–003`).
  ///
  /// Exits the internal source up to `exitPoint.owner` (leaving sibling
  /// regions of a [ParallelState] intact during the incoming segment), runs
  /// the incoming [action], then either parks the region at a synchronizing
  /// barrier or exits `exitPoint.owner` and fires the selected outgoing branch.
  void _transitionToExitPoint(
    ExitPointState<S, E> exitPoint, {
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
    BaseState<S, E>? transitionSource,
    BaseState<S, E>? arrivingVertex,
    TransitionKind transitionKind = .local,
  }) {
    hsm._notifyTransition(
      transitionSource ?? this,
      exitPoint,
      eventData?.event,
      eventData?.data,
      transitionKind,
    );

    final owner = exitPoint.owner;
    final arrivalNode = arrivingVertex ?? this;
    final isOwnerLocal = identical(this, owner);
    if (!isOwnerLocal) {
      if (owner is ParallelState<S, E>) {
        _exitRegionForParallel(owner);
      } else {
        _exitToLca(owner, owner.path);
      }
      if (!hsm.isRunning) return;
    }

    action?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning) return;

    if (exitPoint.isSynchronizing &&
        _parkAtSyncExitPoint(exitPoint, owner, arrivalNode, isOwnerLocal)) {
      return;
    }

    final branch = exitPoint._selectOutgoingNow(eventData);
    if (!hsm.isRunning) return;
    if (branch == null) {
      throw StateError(
        '$exitPoint had no passing outgoing guard after the source state '
        'already exited.',
      );
    }

    owner._fireExitPointOutgoing(exitPoint, branch, eventData: eventData);
  }

  /// Records a non-final arrival at a synchronizing [exitPoint] barrier and
  /// returns `true` when execution should pause (either parked or halted).
  /// Clears [_arrivedRegions] and returns `false` on the final arrival.
  bool _parkAtSyncExitPoint(
    ExitPointState<S, E> exitPoint,
    State<S, E> owner,
    BaseState<S, E> arrivalNode,
    bool isOwnerLocal,
  ) {
    final region = exitPoint._regionOf(arrivalNode);
    if (exitPoint._isFinalRegionArrival(region)) {
      exitPoint._arrivedRegions.clear();
      return false;
    }
    if (owner is ParallelState<S, E>) {
      if (isOwnerLocal) {
        arrivalNode._exitRegionForParallel(owner);
        if (!hsm.isRunning) return true;
      }
      owner._pruneBarriersForRegion(region);
    }
    exitPoint._arrivedRegions.add(region);
    return true;
  }

  void _fireExitPointOutgoing(
    ExitPointState<S, E> exitPoint,
    EventHandler<S, E> branch, {
    EventData<E>? eventData,
  }) {
    final target = branch.target!;
    if (target is ExitPointState<S, E>) {
      _transitionToExitPoint(
        target,
        eventData: eventData,
        action: branch.action,
        transitionSource: exitPoint,
        transitionKind: branch.kind,
      );
      return;
    }

    if (target is JunctionState<S, E>) {
      target._enterFromBorder(
        this,
        branch.kind,
        eventData,
        incomingAction: branch.action,
        transitionSource: exitPoint,
        overrideExitKind: branch.kind,
      );
      return;
    }

    hsm._notifyTransition(
      exitPoint,
      target,
      eventData?.event,
      eventData?.data,
      branch.kind,
    );

    if (branch.kind == .local &&
        branch.history == .none &&
        target is State<S, E> &&
        target.isAncestorOf(this)) {
      _transitionUpwardLocal(
        target,
        eventData: eventData,
        action: branch.action,
      );
      return;
    }

    final nextPath = target.path;
    final lca = branch.lca;
    final lcaIndex = lca == null ? 0 : lca.path.length;
    _exitToLca(lca, nextPath);
    if (!hsm.isRunning) return;

    branch.action?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning) return;

    _enterBelowLca(
      lca,
      target,
      nextPath,
      lcaIndex,
      eventData: eventData,
      history: branch.history,
    );
  }

  void _exitRegionForParallel(ParallelState<S, E> parallel) {
    final region = path[parallel.path.length] as State<S, E>;
    if (identical(this, region)) {
      region._exit(released: hsm._pendingDeferredReleases);
    } else {
      _exitToLca(region, region.path);
    }
  }

  void _runWithResolution(
    _JunctionResolution<S, E> resolution,
    void Function() body,
  ) {
    final prevInResolved = hsm._inResolvedTransition;
    final prevChains = hsm._pendingJunctionChains;
    final prevEntries = hsm._pendingEntryBranches;
    final prevExits = hsm._pendingExitBranches;
    hsm._inResolvedTransition = true;
    if (resolution.initialChains.isNotEmpty) {
      hsm._pendingJunctionChains = {
        ...?prevChains,
        ...resolution.initialChains,
      };
    }
    if (resolution.entryBranches.isNotEmpty) {
      hsm._pendingEntryBranches = {
        ...?prevEntries,
        ...resolution.entryBranches,
      };
    }
    if (resolution.exitBranches.isNotEmpty) {
      hsm._pendingExitBranches = {...?prevExits, ...resolution.exitBranches};
    }
    try {
      body();
    } finally {
      hsm._pendingJunctionChains = prevChains;
      hsm._pendingEntryBranches = prevEntries;
      hsm._pendingExitBranches = prevExits;
      hsm._inResolvedTransition = prevInResolved;
    }
  }

  void _installNestedPending(_JunctionResolution<S, E> res) {
    if (res.initialChains.isNotEmpty) {
      hsm._pendingJunctionChains = {
        ...?hsm._pendingJunctionChains,
        ...res.initialChains,
      };
    }
    if (res.entryBranches.isNotEmpty) {
      hsm._pendingEntryBranches = {
        ...?hsm._pendingEntryBranches,
        ...res.entryBranches,
      };
    }
    if (res.exitBranches.isNotEmpty) {
      hsm._pendingExitBranches = {
        ...?hsm._pendingExitBranches,
        ...res.exitBranches,
      };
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
    if (!hsm._hasStaticPseudostates ||
        (resolution._isEmpty &&
            target is State<S, E> &&
            target.isSimple &&
            lca is! ParallelState<S, E> &&
            (lca == null ? 0 : lca.path.length) == target.path.length - 1)) {
      _transition(
        target,
        kind: kind,
        eventData: eventData,
        action: action,
        history: history,
        lca: lca,
      );
      return;
    }
    _runWithResolution(resolution, () {
      if (target is ExitPointState<S, E>) {
        _transitionToExitPoint(
          target,
          eventData: eventData,
          action: action,
          transitionKind: kind,
        );
        return;
      }
      if (resolution.directChain case final chain?) {
        final lastJunction = chain.length >= 2
            ? chain[chain.length - 2].target
            : target;
        _executeJunctionChain(
          this,
          chain,
          kind: kind,
          eventData: eventData,
          action: action,
          arrivingVertex: lastJunction,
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
    final geometryTarget = finalTarget is EntryPointState<S, E>
        ? finalTarget.owner
        : finalTarget;
    final TransitionKind compoundKind;
    if (identical(source, geometryTarget) ||
        !geometryTarget.hasLineage(source)) {
      compoundKind = .external;
    } else if (source.isAncestorOf(geometryTarget)) {
      compoundKind = incomingKind;
    } else {
      compoundKind = chain.last.kind;
    }
    var compoundLca = compoundKind == .local
        ? (source.isAncestorOf(geometryTarget) ? source : geometryTarget)
        : lowestCommonAncestor(source, geometryTarget);
    // An external fan-in junction outside a ParallelState can connect sibling
    // regions (R1 -> J -> R2); step above any enclosing ParallelState LCA so
    // the entire ParallelState exits and re-enters cleanly (and orthogonal
    // conflict detection sees the escape).
    while (compoundLca is ParallelState<S, E> &&
        !source.hasLineage(geometryTarget)) {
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
    BaseState<S, E>? transitionSource,
    BaseState<S, E>? arrivingVertex,
    TransitionKind? overrideExitKind,
  }) {
    final finalHandler = chain.last;
    final finalTarget = finalHandler.target!;

    void runCompoundActions(E? event, Object? data) {
      action?.call(event, data);
      if (!hsm.isRunning) return;
      for (final segment in chain) {
        segment.action?.call(event, data);
        if (!hsm.isRunning) return;
      }
    }

    if (finalTarget is ExitPointState<S, E>) {
      source._transitionToExitPoint(
        finalTarget,
        eventData: eventData,
        action: runCompoundActions,
        transitionSource: transitionSource ?? source,
        arrivingVertex: identical(source, finalTarget.owner)
            ? (arrivingVertex ?? this)
            : null,
        transitionKind: overrideExitKind ?? finalHandler.kind,
      );
      return;
    }

    final (compoundKind, compoundLca) = _compoundJunctionGeometry(
      source,
      chain,
      kind,
    );

    hsm._notifyTransition(
      transitionSource ?? source,
      finalTarget,
      eventData?.event,
      eventData?.data,
      compoundKind,
    );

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
    if (lca is ParallelState<S, E> &&
        nextPath[lcaIndex] is! EntryPointState<S, E>) {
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

  /// Enters or completes [region] locally after an entered [JunctionState] or
  /// parallel [EntryPointState] branch resolves to [finalTarget] with
  /// [TransitionKind.local]. Handles direct nested [ParallelState] regions
  /// recursively to arbitrary depth.
  void _enterEnteredRegionLocal(
    State<S, E> region,
    BaseState<S, E> arrivingVertex,
    State<S, E> finalTarget,
    HistoryType history, {
    EventData<E>? eventData,
  }) {
    if (history != .none) {
      _enterEnteredRegionHistory(
        region,
        finalTarget,
        history,
        eventData: eventData,
      );
      return;
    }
    _enterEnteredRegionComplete(
      region,
      arrivingVertex,
      finalTarget,
      eventData: eventData,
    );
  }

  void _enterEnteredRegionHistory(
    State<S, E> region,
    State<S, E> finalTarget,
    HistoryType history, {
    EventData<E>? eventData,
  }) {
    final HistoryType regionHistory = region is ParallelState<S, E>
        ? (history == .deep ? .deep : .none)
        : (identical(region, finalTarget)
              ? history
              : (history == .deep ? .deep : .none));
    if (region is ParallelState<S, E>) {
      region._enter(
        region.path,
        region.path.length,
        eventData: eventData,
        history: regionHistory,
      );
      return;
    }
    if (!region.isActive) {
      region._activateOnEnter();
      if (!hsm.isRunning || !region.isActive) return;
    }
    region._enterTargetLeaf(eventData: eventData, history: regionHistory);
  }

  void _enterEnteredRegionComplete(
    State<S, E> region,
    BaseState<S, E> arrivingVertex,
    State<S, E> finalTarget, {
    EventData<E>? eventData,
  }) {
    if (region is ParallelState<S, E> &&
        (identical(region, finalTarget) || region.isAncestorOf(finalTarget))) {
      _completeNestedParallelRegion(
        region,
        arrivingVertex,
        finalTarget,
        eventData: eventData,
      );
      return;
    }
    if (!region.isActive) {
      region._activateOnEnter();
      if (!hsm.isRunning || !region.isActive) return;
    }
    region._regionCompleted = true;
    region._completionDispatched = false;
    hsm._enqueueCompletion(region);
  }

  void _completeNestedParallelRegion(
    ParallelState<S, E> region,
    BaseState<S, E> arrivingVertex,
    State<S, E> finalTarget, {
    EventData<E>? eventData,
  }) {
    final gen = ++region._entryGeneration;
    region._activateOnEnter();
    if (region._isEntryInterrupted(gen)) return;
    final targetSub = arrivingVertex.path[region.path.length] as State<S, E>;
    for (final child in region._children) {
      if (region._isEntryInterrupted(gen)) break;
      if (identical(child, targetSub)) {
        _enterEnteredRegionComplete(
          child,
          arrivingVertex,
          finalTarget,
          eventData: eventData,
        );
      } else if (!child.isActive) {
        child._enter(child.path, child.path.length - 1, eventData: eventData);
      }
    }
  }

  void _exitToLca(BaseState<S, E>? lca, List<BaseState<S, E>> nextPath) {
    final released = hsm._pendingDeferredReleases;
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
          ExitPointState<S, E>() ||
          TerminateState<S, E>():
        break;
    }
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
    if (regionIndex < nextPath.length &&
        nextPath[regionIndex] is! EntryPointState<S, E>) {
      if (nextPath[regionIndex] case final State<S, E> region) {
        try {
          region._exit(released: released);
        } finally {
          lca._pruneBarriersForRegion(region);
          _resetEnclosingAncestors(lca);
        }
      }
      return;
    }
    lca._entryGeneration++;
    try {
      for (final region in lca._children) {
        // Stop exiting further regions if an onExit callback stopped the
        // machine.
        if (!hsm.isRunning) return;
        region._exit(released: released);
      }
    } finally {
      lca._clearBarriers();
      _resetEnclosingAncestors(lca);
    }
  }

  void _resetEnclosingAncestors(State<S, E> state) {
    State<S, E> child = state;
    for (var anc = state.parent; anc != null; child = anc, anc = anc.parent) {
      if (anc is ParallelState<S, E>) {
        anc._pruneBarriersForRegion(child);
      }
      anc._regionCompleted = false;
      anc._completionDispatched = false;
    }
  }

  @override
  String toString() {
    if (debugLabel case final label?) return label;
    final type = '$runtimeType'.split('<').first;
    return '$type($id)';
  }
}
