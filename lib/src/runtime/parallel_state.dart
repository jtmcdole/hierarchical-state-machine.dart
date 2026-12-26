part of '../machine.dart';

/// A state in which all direct descendants are active at the same time.
///
/// Regions enter and process events in declaration order. If an earlier region
/// exits, resets, or stops the parallel state, later regions do not run for
/// that event or entry pass.
///
/// States can handle events by registering [EventHandler] via [addHandler].
/// See [EventHandler] for more information.
final class ParallelState<S, E> extends State<S, E> {
  // Monotonic counter incremented on every exit and entry of this parallel
  // state. Checking isActive alone cannot detect when an earlier region exits
  // and re-enters (resets or forks back into) this same parallel state, since
  // isActive ends up true again under a new generation.
  int _entryGeneration = 0;

  // Join pseudostates fed by orthogonal regions of this parallel state.
  // Cleared whenever this parallel state exits so stale partial arrivals never
  // leak across re-entries.
  final List<JoinState<S, E>> _joins = [];

  /// A state in which all direct descendants are active at the same time.
  ///
  /// States can handle events by registering [EventHandler] via [addHandler].
  /// See [EventHandler] for more information.
  ParallelState(
    super.id,
    super.hsm, {
    super.parent,
    super.onEnter,
    super.onActivity,
    super.onExit,
  });

  /// The orthogonal regions of this parallel state.
  List<State<S, E>> get regions => UnmodifiableListView(_children);

  /// All children are always active.
  @override
  State<S, E>? get active => null;

  // Returns true if this parallel state exited, reset or re-entered under a
  // new generation, or stopped while iterating over its regions.
  bool _isEntryInterrupted(int generation) =>
      !isActive || !hsm.isRunning || _entryGeneration != generation;

  /// Returns true if this parallel state is active and all regions are
  /// completed.
  @override
  bool get isCompleted {
    if (!isActive || !_activityCompleted || _children.isEmpty) return false;
    if (_regionCompleted) return true;
    for (final child in _children) {
      if (!child.isActive) return false;
      final done = child is ParallelState<S, E>
          ? child.isCompleted
          : (child.isRegionCompleted && child._activityCompleted);
      if (!done) return false;
    }
    return true;
  }

  @override
  void onChildFinal() {
    if (isCompleted && !_completionDispatched) {
      hsm._enqueueCompletion(this);
    }
  }

  @override
  String get stateString {
    return '$this/(${[for (final child in _children) child.stateString].join(',')})';
  }

  @override
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    final generation = _entryGeneration;
    // Phase 1: Scan all orthogonal regions in declaration order to collect
    // deferrals and resolve equal-priority transition conflicts without
    // mutating state or notifying observers.
    final selection = _selectTransitions(eventData);
    if (_isEntryInterrupted(generation)) {
      return (.unhandled, null);
    }

    // Phase 2: Commit deferrals or execute selected transitions.
    switch (selection) {
      case _DeferredSelection<S, E>(:final deferringStates):
        return _commitDeferrals(deferringStates, eventData);
      case _TransitionSelection<S, E>(:final transitions, :final conflicts):
        return _executeTransitions(
          transitions,
          eventData,
          generation,
          conflicts,
        );
      case _UnhandledSelection<S, E>():
        hsm.observer.onEventUnhandled(this, eventData.event, eventData.data);
        return (.unhandled, null);
    }
  }

  _TentativeArrivals<S, E>? _prepareTentative(
    _TentativeArrivals<S, E>? tentative,
  ) {
    if (tentative != null) return _cloneTentative(tentative);
    return hsm._hasSynchronizingExitPoints ? {} : null;
  }

  @override
  _SelectionResult<S, E> _selectTransitions(
    EventData<E> eventData, {
    _TentativeArrivals<S, E>? tentative,
  }) {
    if (!isActive || !hsm.isRunning) return const _UnhandledSelection();
    final generation = _entryGeneration;
    final activeTentative = _prepareTentative(tentative);
    List<State<S, E>>? deferringStates;
    List<_SelectedTransition<S, E>>? selected;
    List<_TransitionConflict<S, E>>? conflicts;
    var hasEscaping = false;

    // Scan every region in declaration order so PSSM Deferred 004-A/B holds
    // regardless of region ordering and guard side-effects (e.g. stop()) run.
    for (final child in _children) {
      if (!child.isActive) continue;
      final result = child._selectTransitions(
        eventData,
        tentative: activeTentative,
      );
      if (_isEntryInterrupted(generation)) {
        return const _UnhandledSelection();
      }
      switch (result) {
        case _DeferredSelection<S, E>(deferringStates: final states):
          (deferringStates ??= []).addAll(states);
        case _TransitionSelection<S, E>():
          (hasEscaping, conflicts) = _mergeRegionTransitions(
            child,
            result,
            selected ??= [],
            hasEscaping,
            activeTentative,
            conflicts,
          );
        case _UnhandledSelection<S, E>():
          break;
      }
    }

    if (deferringStates != null) {
      return _DeferredSelection(deferringStates);
    }
    if (selected != null && selected.isNotEmpty) {
      return _TransitionSelection(selected, conflicts: conflicts);
    }

    // No region handled or deferred; fall through to this parallel state's
    // own handlers and deferrals.
    return _selectOwnTransition(eventData, tentative: activeTentative);
  }

  (bool, List<_TransitionConflict<S, E>>?) _mergeRegionTransitions(
    State<S, E> region,
    _TransitionSelection<S, E> selection,
    List<_SelectedTransition<S, E>> selected,
    bool hasEscaping,
    _TentativeArrivals<S, E>? tentative,
    List<_TransitionConflict<S, E>>? conflicts,
  ) {
    final transitions = selection.transitions;
    final escapes = !hasEscaping && transitions.any(_conflictsWithSiblings);
    if (hasEscaping ||
        (escapes && _conflictsWithSelected(transitions, selected))) {
      final list = conflicts ?? [];
      for (final transition in transitions) {
        list.add(_TransitionConflict(this, transition.source));
      }
      return (hasEscaping, list);
    }
    selected.addAll(transitions);
    if (tentative != null) {
      _recordTentativeArrivals(region, transitions, tentative);
    }
    if (selection.conflicts case final inner?) {
      (conflicts ??= []).addAll(inner);
    }
    return (escapes, conflicts);
  }

  bool _conflictsWithSelected(
    List<_SelectedTransition<S, E>> incoming,
    List<_SelectedTransition<S, E>> selected,
  ) {
    if (selected.isEmpty) return false;
    final completingExit = _completingExitPoint(incoming);
    if (completingExit == null) return true;
    final completedInner = _completedInnerBarriers(selected);
    for (final s in selected) {
      if (!_isCompatibleWithBarrier(s, completingExit, completedInner)) {
        return true;
      }
    }
    return false;
  }

  Set<ExitPointState<S, E>> _completedInnerBarriers(
    List<_SelectedTransition<S, E>> selected,
  ) {
    final completed = Set<ExitPointState<S, E>>.identity();
    for (final s in selected) {
      for (
        var cur = s.resolution.exitPointArrival;
        cur != null;
        cur = cur.next
      ) {
        if (cur.isFinal && cur.exitPoint.owner.isDescendantOf(this)) {
          completed.add(cur.exitPoint);
        }
      }
    }
    return completed;
  }

  bool _isCompatibleWithBarrier(
    _SelectedTransition<S, E> selected,
    ExitPointState<S, E> completingExit,
    Set<ExitPointState<S, E>> completedInner,
  ) {
    final arrival = selected.resolution.exitPointArrival;
    if (arrival == null) return false;
    final own = arrival.forOwner(this);
    if (own != null && identical(own.exitPoint, completingExit)) return true;
    var hasPark = false;
    for (_ExitPointArrival<S, E>? cur = arrival; cur != null; cur = cur.next) {
      if (!cur.isFinal) {
        hasPark = true;
        if (!completedInner.contains(cur.exitPoint)) return false;
      }
    }
    return hasPark;
  }

  ExitPointState<S, E>? _completingExitPoint(
    List<_SelectedTransition<S, E>> transitions,
  ) {
    ExitPointState<S, E>? found;
    for (final selected in transitions) {
      final node = selected.resolution.exitPointArrival?.forOwner(this);
      if (node == null) continue;
      if (!node.isFinal) return null;
      if (found != null && !identical(found, node.exitPoint)) return null;
      found = node.exitPoint;
    }
    return found;
  }

  void _recordTentativeArrivals(
    State<S, E> region,
    List<_SelectedTransition<S, E>> transitions,
    _TentativeArrivals<S, E> tentative,
  ) {
    var hasOwnArrival = false;
    var hasNonInternal = false;
    for (final selected in transitions) {
      if (selected.effectiveTarget != null) {
        hasNonInternal = true;
      }
      for (
        var cur = selected.resolution.exitPointArrival;
        cur != null;
        cur = cur.next
      ) {
        if (identical(cur.exitPoint.owner, this)) {
          hasOwnArrival = true;
        }
        if (!cur.isFinal) {
          _recordTentativeParkOnMap(tentative, cur.exitPoint, cur.region);
        } else {
          _clearTentativeBarrierOnMap(tentative, cur.exitPoint);
        }
      }
    }
    if (hasNonInternal && !hasOwnArrival) {
      _pruneEnclosingBarriersOnMap(tentative, region);
    }
  }

  void _pruneEnclosingBarriersOnMap(
    _TentativeArrivals<S, E> tentative,
    State<S, E> region,
  ) {
    _pruneRegionFromParallelBarriersOnMap(tentative, this, region);
    State<S, E> child = this;
    for (var anc = parent; anc != null; child = anc, anc = anc.parent) {
      if (anc is ParallelState<S, E>) {
        _pruneRegionFromParallelBarriersOnMap(tentative, anc, child);
      }
    }
  }

  bool _conflictsWithSiblings(_SelectedTransition<S, E> selected) {
    if (selected.effectiveTarget == null) return false;
    final domain = selected.transitionDomain;
    return domain == null || domain.path.length < path.length;
  }

  /// Resolves a concurrent multi-region entry vector (shared by default
  /// parallel entry, explicit descendant entry, [EntryPointState], and
  /// [ForkState]).
  ///
  /// Uses a zero-allocation linear pass when the machine has no synchronizing
  /// exit points and no outer continuation, and unified CPS backtracking with
  /// isolated tentative arrivals otherwise.
  _JunctionResolution<S, E>? _resolveConcurrentEntry(
    List<_RegionEntrySpec<S, E>> specs,
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E>? tentative, [
    _ResolutionAccept<S, E>? accept,
    bool isFreshEntry = true,
  ]) {
    if (!hsm._hasSynchronizingExitPoints && accept == null) {
      return _resolveConcurrentEntryLinear(specs, eventData, visiting);
    }
    final working = tentative != null
        ? _cloneTentative(tentative)
        : <ExitPointState<S, E>, Set<State<S, E>>>{};
    if (isFreshEntry) {
      for (final ep in _exitPoints.values) {
        if (ep.isSynchronizing) _clearTentativeBarrierOnMap(working, ep);
      }
    }
    return _resolveConcurrentEntryStep(
      specs,
      0,
      const _JunctionResolution(),
      eventData,
      visiting,
      working,
      accept,
    );
  }

  _JunctionResolution<S, E>? _resolveConcurrentEntryLinear(
    List<_RegionEntrySpec<S, E>> specs,
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
  ) {
    _JunctionResolution<S, E> merged = const _JunctionResolution();
    for (final spec in specs) {
      final sub = _resolveSingleRegionEntry(spec, eventData, visiting, null);
      if (!hsm.isRunning || sub == null) return null;
      if (!sub._isEmpty) {
        merged = merged._isEmpty ? sub : merged._mergeNested(sub);
      }
    }
    return merged;
  }

  _JunctionResolution<S, E>? _resolveConcurrentEntryStep(
    List<_RegionEntrySpec<S, E>> specs,
    int index,
    _JunctionResolution<S, E> acc,
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E> working,
    _ResolutionAccept<S, E>? outerAccept,
  ) {
    if (index == specs.length) {
      return _emitResolution(acc, working, outerAccept);
    }
    List<_TentativeArrivals<S, E>>? failedStates;
    final regionVisiting = visiting == null ? null : {...visiting};
    return _resolveSingleRegionEntry(
      specs[index],
      eventData,
      regionVisiting,
      working,
      (cand, nextTentative) {
        final effective = nextTentative ?? working;
        if (failedStates case final failed?
            when failed.any((s) => _tentativeEquals(s, effective))) {
          return null;
        }
        final resolved = _resolveConcurrentEntryStep(
          specs,
          index + 1,
          acc._mergeNested(cand),
          eventData,
          visiting,
          effective,
          outerAccept,
        );
        if (resolved == null && hsm.isRunning) {
          (failedStates ??= []).add(effective);
        }
        return resolved;
      },
    );
  }

  _JunctionResolution<S, E>? _resolveSingleRegionEntry(
    _RegionEntrySpec<S, E> spec,
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E>? tentative, [
    _ResolutionAccept<S, E>? accept,
  ]) {
    if (!spec.isExplicit) {
      return _resolveStaticTarget(
        spec.target,
        eventData,
        history: spec.history,
        visiting: visiting,
        tentative: tentative,
        accept: accept,
      );
    }
    return _resolveTargetFromIndex(
      spec.target,
      spec.startIndex,
      spec.history,
      eventData,
      visiting,
      tentative,
      accept: accept,
      wrapJunction: true,
      junctionAnchor: spec.originSource,
    );
  }

  /// Removes recorded join and exit-point barrier arrivals belonging to
  /// [region].
  void _pruneBarriersForRegion(State<S, E> region) {
    for (final join in _joins) {
      if (join._arrived.isEmpty) continue;
      join._arrived.removeWhere(
        (source) => identical(source, region) || source.isDescendantOf(region),
      );
    }
    for (final exitPoint in _exitPoints.values) {
      exitPoint._arrivedRegions.remove(region);
    }
  }

  /// Clears all recorded join and exit-point barrier arrivals on this parallel
  /// state.
  void _clearBarriers() {
    for (final join in _joins) {
      join._arrived.clear();
    }
    for (final exitPoint in _exitPoints.values) {
      exitPoint._arrivedRegions.clear();
    }
  }

  (HandledStatus, Set<EventData<E>>?) _commitDeferrals(
    List<State<S, E>> deferringStates,
    EventData<E> eventData,
  ) {
    for (final state in deferringStates) {
      hsm.observer.onEventDeferred(state, eventData.event, eventData.data);
      if (!hsm.isRunning) return (.unhandled, null);
      state.deferredQueue.add(eventData);
    }
    return (.deferred, deferringStates.first.deferredQueue);
  }

  (HandledStatus, Set<EventData<E>>?) _executeTransitions(
    List<_SelectedTransition<S, E>> transitions,
    EventData<E> eventData,
    int generation,
    List<_TransitionConflict<S, E>>? conflicts,
  ) {
    if (conflicts != null) {
      for (final conflict in conflicts) {
        hsm.observer.onTransitionConflict(
          conflict.parallelState,
          conflict.suppressedSource,
          eventData.event,
          eventData.data,
        );
        if (_isEntryInterrupted(generation)) return (.unhandled, null);
      }
    }
    for (final selected in transitions) {
      if (_isEntryInterrupted(generation)) break;
      if (!selected.source.isActive) continue;
      selected.source._fireHandler(
        selected.handler,
        eventData,
        selected.resolution,
      );
    }
    return (.handled, null);
  }

  @override
  void _exit({Set<EventData<E>>? released}) {
    if (!isActive || _exiting) return;
    // Increment generation before exiting regions so any in-flight entry or
    // dispatch loop on the call stack sees the interruption immediately.
    _entryGeneration++;
    for (final child in _children) {
      if (child.isActive) {
        child._exit(released: released);
      }
    }
    // Re-check in case a region's onExit called stop() and already exited and
    // cleared this parallel state.
    if (!isActive || _exiting) return;

    _cancelTimers();
    try {
      _cancelActivity();
      // Re-check in case a whenCancelled callback called stop() and already
      // exited this parallel state bottom-up.
      if (!isActive || _exiting) return;

      _exiting = true;
      hsm._notifyStateExit(this);
      onExit?.call();
    } finally {
      _resetOnExit();
    }

    _collectReleasedDeferrals(released);
  }

  @override
  void _resetOnExit() {
    super._resetOnExit();
    _clearBarriers();
  }

  @override
  void _enterForFork(
    List<BaseState<S, E>> path,
    int index,
    List<ForkTransition<S, E>> transitions, {
    EventData<E>? eventData,
  }) {
    // Reached the fork's target ParallelState: enter it with explicit fork
    // branch targets.
    if (index == path.length - 1) {
      enterWith(transitions, eventData: eventData);
      return;
    }

    // Outer ParallelState on the way down to a nested target ParallelState:
    // enter regions in declaration order, descending toward the fork target
    // when hitting targetRegion and default-entering all sibling regions.
    final generation = ++_entryGeneration;
    _activateOnEnter();
    if (_isEntryInterrupted(generation)) return;

    final targetRegion = path[index + 1];
    for (final child in _children) {
      if (_isEntryInterrupted(generation)) break;
      if (child == targetRegion) {
        child._enterForFork(path, index + 1, transitions, eventData: eventData);
      } else {
        child._enter(child.path, child.path.length - 1, eventData: eventData);
      }
    }
  }

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    // Capture a fresh generation so we can halt if onEnter or any region
    // exits, resets, or stops this parallel state mid-entry.
    final generation = ++_entryGeneration;
    _activateOnEnter();
    if (_isEntryInterrupted(generation)) return;

    // When entering via an EntryPointState on this parallel state, delegate
    // directly to the EntryPointState (which runs branch actions and enters
    // targeted and untargeted regions cleanly).
    if (index < path.length - 1 && path[index + 1] is EntryPointState<S, E>) {
      path[index + 1]._enter(
        path,
        index + 1,
        eventData: eventData,
        history: history,
      );
      return;
    }

    // Non-null when targeting a descendant inside one region; null when
    // entering this parallel state directly.
    final activeChild = this == path.last ? null : path[index + 1];

    // Enter all regions in declaration order, stopping immediately if an
    // earlier region exits, resets, or stops the machine.
    for (final child in _children) {
      if (_isEntryInterrupted(generation)) break;
      _enterRegion(
        child,
        activeChild,
        path,
        index,
        eventData: eventData,
        history: history,
      );
    }
  }

  void _enterRegion(
    State<S, E> child,
    BaseState<S, E>? activeChild,
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    // Follow the explicit target path and preserve its history mode for the
    // targeted region.
    if (child == activeChild) {
      child._enter(path, index + 1, eventData: eventData, history: history);
      return;
    }

    // Sibling regions default-enter, except when entering this parallel state
    // directly with deep history, which propagates deep history to all regions.
    child._enter(
      child.path,
      child.path.length - 1,
      eventData: eventData,
      history: activeChild == null && history == .deep ? .deep : .none,
    );
  }

  /// Enters the targeted region along [path] at [index] and default-enters any
  /// inactive sibling regions that are not parked at a synchronization barrier.
  void _enterRegionAndInactiveSiblings(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    final generation = _entryGeneration;
    final targetRegion = path[index];
    for (final child in _children) {
      if (_isEntryInterrupted(generation)) break;
      if (identical(child, targetRegion)) {
        child._enter(path, index, eventData: eventData, history: history);
      } else if (!child.isActive && !_isArrivedAtBarrier(child)) {
        child._enter(child.path, child.path.length - 1, eventData: eventData);
      }
    }
  }

  bool _isArrivedAtBarrier(State<S, E> region) =>
      _joins.any(
        (join) => join._arrived.any(
          (source) => identical(source.path[path.length], region),
        ),
      ) ||
      _exitPoints.values.any(
        (exitPoint) => exitPoint._arrivedRegions.contains(region),
      );

  /// Enters this parallel state with explicit target states for its regions.
  ///
  /// Used by [ForkState] to transition into specific descendants in different
  /// orthogonal regions.
  void enterWith(
    List<ForkTransition<S, E>> transitions, {
    EventData<E>? eventData,
  }) {
    final generation = ++_entryGeneration;
    _activateOnEnter();
    if (_isEntryInterrupted(generation)) return;

    hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);

    // Enter each region in declaration order: targeted regions descend to
    // their fork target with that branch's history mode, while untargeted
    // regions default-enter. Stop immediately if an earlier region exits,
    // resets, or stops the machine.
    for (final child in _children) {
      if (_isEntryInterrupted(generation)) break;
      final transition = _findTransitionForRegion(child, transitions);
      if (transition != null) {
        // Since child is an ancestor of target (or is target), child is in
        // target.path at index child.path.length - 1.
        child._enter(
          transition.target.path,
          child.path.length - 1,
          eventData: eventData,
          history: transition.history,
        );
      } else {
        // Default entry for regions without an explicit fork target.
        child._enter(
          child.path,
          child.path.length - 1,
          eventData: eventData,
          history: .none,
        );
      }
    }
  }

  ForkTransition<S, E>? _findTransitionForRegion(
    State<S, E> region,
    List<ForkTransition<S, E>> transitions,
  ) {
    for (final t in transitions) {
      if (t.target == region || t.target.isDescendantOf(region)) {
        return t;
      }
    }
    return null;
  }

  @override
  String toString() => 'ParallelState($id)';
}

typedef _RegionEntrySpec<S, E> = ({
  BaseState<S, E> target,
  HistoryType history,
  bool isExplicit,
  int startIndex,
  BaseState<S, E>? originSource,
});

_TentativeArrivals<S, E> _cloneTentative<S, E>(
  _TentativeArrivals<S, E> source,
) => {
  for (final MapEntry(:key, :value) in source.entries) key: {...value},
};

bool _tentativeEquals<S, E>(
  _TentativeArrivals<S, E> a,
  _TentativeArrivals<S, E> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in a.entries) {
    final other = b[key];
    if (other == null || other.length != value.length) return false;
    if (!other.containsAll(value)) return false;
  }
  return true;
}
