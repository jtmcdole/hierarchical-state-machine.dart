part of '../machine.dart';

/// A state in which all direct descendants are active at the same time.
///
/// Regions process events in declaration order. When two regions have
/// conflicting transitions, such as an explicit exit or a [TerminateState], the
/// earlier region wins. Later regions do not run after the parallel state exits
/// or the machine stops.
///
/// States can handle events by registering an [EventHandler] via [addHandler].
/// See [EventHandler] for more information.
base class ParallelState<S, E> extends State<S, E> {
  /// A state in which all direct descendants are active at the same time.
  ///
  /// States can handle events by registering an [EventHandler] via [addHandler].
  /// See [EventHandler] for more information.
  ParallelState(
    super.id,
    super.hsm, {
    super.parent,
    super.onEnter,
    super.onExit,
  });

  /// The orthogonal regions of this parallel state.
  List<State<S, E>> get regions => UnmodifiableListView(_children);

  /// All children are always active.
  @override
  State<S, E>? get active => null;

  /// Returns true if all children are completed.
  @override
  bool get isCompleted {
    for (final child in _children) {
      if (!child.isCompleted) return false;
    }
    return true;
  }

  @override
  String get stateString {
    return '$this/(${[for (final e in _children) e.stateString].join(',')})';
  }

  @override
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    // As an optimization - track deferrals to remove if any child handles it.
    List<Set<EventData<E>>>? allDeferrals;

    for (final child in _children) {
      if (!isActive || !hsm.isRunning) break;
      if (child._handle(eventData) case (
        HandledStatus.deferred,
        final childDeferrals?,
      )) {
        (allDeferrals ??= []).add(childDeferrals);
      }
    }

    if (eventData.handled) {
      _dropDeferrals(allDeferrals, eventData);
      return (HandledStatus.handled, null);
    }

    if (!isActive || !hsm.isRunning) {
      return (HandledStatus.unhandled, null);
    }

    if (allDeferrals case [final first, ...]) {
      return (HandledStatus.deferred, first);
    }

    // This lets the parallel state have its own deferrals/handlers.
    return super._handle(eventData);
  }

  void _dropDeferrals(
    List<Set<EventData<E>>>? allDeferrals,
    EventData<E> eventData,
  ) {
    if (allDeferrals == null) return;
    for (final deferrals in allDeferrals) {
      deferrals.remove(eventData);
      hsm.observer.onEventDropped(this, eventData.event, eventData.data);
    }
  }

  @override
  void _exit() {
    for (final child in _children) {
      child._exit();
    }

    if (parent?.active == this) {
      parent?._active = null;
    }
    isActive = false;
    hsm.observer.onStateExit(this);
    onExit?.call();
  }

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = HistoryType.none,
  }) {
    if (!isActive) {
      isActive = true;
      if (!isRoot) {
        parent?._active = this;
        parent?._history = this;
      }
      hsm.observer.onStateEnter(this);
      onEnter?.call();
    }

    final activeChild = this == path.last ? null : path[index + 1];
    final HistoryType deepOrNone = activeChild == null && history == .deep
        ? .deep
        : .none;

    for (final child in _children) {
      // The child is being entered either as part of the target path
      // or as a default entry (index 0 of its own path).
      if (child == activeChild) {
        child._enter(path, index + 1, eventData: eventData, history: history);
      } else {
        child._enter([child], 0, eventData: eventData, history: deepOrNone);
      }
    }
  }

  /// Enters this parallel state with explicit target states for its regions.
  ///
  /// Used by [ForkState] to transition into specific descendants in different
  /// orthogonal regions.
  void enterWith(
    List<ForkTransition<S, E>> transitions, {
    EventData<E>? eventData,
  }) {
    if (!isActive) {
      isActive = true;
      if (!isRoot) {
        parent?._active = this;
        parent?._history = this;
      }
      hsm.observer.onStateEnter(this);
      onEnter?.call();
    }

    hsm.observer.onInternalTransition(this, eventData?.event, eventData?.data);

    for (var child in _children) {
      // Find which transition belongs to this child (region)
      ForkTransition<S, E>? transitionForRegion;
      for (final t in transitions) {
        if (t.target == child || t.target.isDescendantOf(child)) {
          transitionForRegion = t;
          break;
        }
      }

      if (transitionForRegion != null) {
        // Optimization: calculate entry index for the target path
        // Since child is an ancestor of target (or is target), child is in target.path
        // We know child is a direct child of this (ParallelState), so its index
        // in target.path is child.path.length - 1.
        final targetPath = transitionForRegion.target.path;
        final entryIndex = child.path.length - 1;

        child._enter(
          targetPath,
          entryIndex,
          eventData: eventData,
          history: transitionForRegion.history,
        );
      } else {
        // Default entry
        child._enter(
          [child],
          0,
          eventData: eventData,
          history: HistoryType.none,
        );
      }
    }
  }

  @override
  String toString() => 'ParallelState($id)';
}
