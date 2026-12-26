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
      case _TransitionSelection<S, E>(:final transitions):
        return _executeTransitions(transitions, eventData, generation);
      case _UnhandledSelection<S, E>():
        hsm.observer.onEventUnhandled(this, eventData.event, eventData.data);
        return (.unhandled, null);
    }
  }

  @override
  _SelectionResult<S, E> _selectTransitions(EventData<E> eventData) {
    if (!isActive || !hsm.isRunning) return const _UnhandledSelection();
    final generation = _entryGeneration;
    List<State<S, E>>? deferringStates;
    List<_SelectedTransition<S, E>>? selected;
    var hasEscaping = false;

    // Scan every region in declaration order so PSSM Deferred 004-A/B holds
    // regardless of region ordering and guard side-effects (e.g. stop()) run.
    for (final child in _children) {
      if (!child.isActive) continue;
      final result = child._selectTransitions(eventData);
      if (_isEntryInterrupted(generation)) {
        return const _UnhandledSelection();
      }
      switch (result) {
        case _DeferredSelection<S, E>(deferringStates: final states):
          (deferringStates ??= []).addAll(states);
        case _TransitionSelection<S, E>(:final transitions):
          hasEscaping = _mergeRegionTransitions(
            transitions,
            selected ??= [],
            hasEscaping,
          );
        case _UnhandledSelection<S, E>():
          break;
      }
    }

    if (deferringStates != null) {
      return _DeferredSelection(deferringStates);
    }
    if (selected != null && selected.isNotEmpty) {
      return _TransitionSelection(selected);
    }

    // No region handled or deferred; fall through to this parallel state's
    // own handlers and deferrals.
    return _selectOwnTransition(eventData);
  }

  bool _mergeRegionTransitions(
    List<_SelectedTransition<S, E>> transitions,
    List<_SelectedTransition<S, E>> selected,
    bool hasEscaping,
  ) {
    if (hasEscaping) return true;
    final escapes = transitions.any(_conflictsWithSiblings);
    if (escapes && selected.isNotEmpty) return false;
    selected.addAll(transitions);
    return escapes;
  }

  bool _conflictsWithSiblings(_SelectedTransition<S, E> selected) {
    final target = selected.effectiveTarget;
    if (target == null) return false;
    if (_targetEscapesParallel(
      target,
      selected.effectiveGeometry(),
      selected.effectiveHistory,
    )) {
      return true;
    }
    for (final MapEntry(key: junction, value: chain)
        in selected.resolution.initialChains.entries) {
      final finalHandler = chain.last;
      final source = junction.parent ?? junction;
      if (_targetEscapesParallel(
        finalHandler.target!,
        junction._compoundJunctionGeometry(source, chain, .local),
        finalHandler.history,
      )) {
        return true;
      }
    }
    return false;
  }

  bool _targetEscapesParallel(
    BaseState<S, E> target,
    (TransitionKind, BaseState<S, E>?) geometry,
    HistoryType history,
  ) {
    if (target is ForkState<S, E>) {
      final forkLca = target.lca;
      if (forkLca == null || forkLca.path.length < path.length) return true;
    }
    final (kind, lca) = geometry;
    // Upward local transition to this ParallelState without history
    // completes only the source region and leaves sibling regions untouched.
    if (identical(target, this) && kind == .local && history == .none) {
      return false;
    }
    if (lca == null || lca.path.length < path.length) return true;
    return identical(lca, this) && target.path.length <= path.length;
  }

  /// Removes recorded join arrivals belonging to [region].
  void _pruneJoinsForRegion(State<S, E> region) {
    for (final join in _joins) {
      if (join._arrived.isEmpty) continue;
      join._arrived.removeWhere(
        (source) => identical(source, region) || source.isDescendantOf(region),
      );
    }
  }

  /// Clears all recorded join arrivals across every join fed by this parallel
  /// state.
  void _clearJoins() {
    for (final join in _joins) {
      join._arrived.clear();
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
  ) {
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
    _clearJoins();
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
  /// inactive sibling regions that are not parked at a [JoinState] barrier.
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
      } else if (!child.isActive && !_isArrivedAtJoin(child)) {
        child._enter(child.path, child.path.length - 1, eventData: eventData);
      }
    }
  }

  bool _isArrivedAtJoin(State<S, E> region) =>
      _joins.any((join) => join._arrived.contains(region));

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
