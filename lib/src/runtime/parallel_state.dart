part of '../machine.dart';

/// A state in which all direct descendants are active at the same time.
///
/// Regions process events in declaration order. When two regions have
/// conflicting transitions, such as an explicit exit, a reset, or a
/// [TerminateState], the earlier region wins. Later regions do not run after
/// the parallel state exits or resets, or after the machine stops.
///
/// States can handle events by registering [EventHandler] via the [addHandler]
/// and [addHandlers] methods. See [EventHandler] for more information.
base class ParallelState<S, E> extends State<S, E> {
  int _entryGeneration = 0;

  /// A state in which all direct descendants are active at the same time.
  ///
  /// States can handle events by registering [EventHandler] via the [addHandler]
  /// and [addHandlers] methods. See EventHandler for more information.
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
    return '$this/(${_children.map((e) => e.stateString).join(',')})';
  }

  @override
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    // As an optimization - track deferrals to remove if any child handles it.
    List<Set<EventData<E>>>? allDeferrals;
    final generation = _entryGeneration;

    for (final child in _children) {
      if (!isActive || !hsm.isRunning || _entryGeneration != generation) break;
      final (status, childDeferrals) = child._handle(eventData);
      if (status == HandledStatus.deferred && childDeferrals != null) {
        (allDeferrals ??= []).add(childDeferrals);
      }
    }

    if (eventData.handled) {
      // Drop all deferrals since the event was handled.
      for (final deferrals in allDeferrals ?? const []) {
        deferrals.remove(eventData);
        hsm.observer.onEventDropped(this, eventData.event, eventData.data);
      }

      return (HandledStatus.handled, null);
    }

    if (!isActive || !hsm.isRunning || _entryGeneration != generation) {
      return (HandledStatus.unhandled, null);
    }

    if (allDeferrals?.isNotEmpty ?? false) {
      return (HandledStatus.deferred, allDeferrals!.first);
    }

    // This lets the parallel state have its own deferrals/handlers.
    return super._handle(eventData);
  }

  @override
  void _exit(List<BaseState<S, E>> to) {
    _entryGeneration++;
    for (var child in _children) {
      child._exit(to);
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
    _entryGeneration++;
    if (!isActive) {
      isActive = true;
      if (!isRoot) {
        parent?._active = this;
        parent?._history = this;
      }
      hsm.observer.onStateEnter(this);
      onEnter?.call();
    }

    var activeChild = this == path.last ? null : path[index + 1];

    for (var child in _children) {
      // The child is being entered either as part of the target path
      // or as a default entry (index 0 of its own path).
      if (child == activeChild) {
        child._enter(path, index + 1, eventData: eventData, history: history);
      } else {
        child._enter(
          [child],
          0,
          eventData: eventData,
          history: activeChild == null
              ? switch (history) {
                  .deep => .deep,
                  _ => .none,
                }
              : .none,
        );
      }
    }
    if (activeChild == null && initialState != null) {
      hsm.observer.onInternalTransition(
        this,
        eventData?.event,
        eventData?.data,
      );
      _transition(
        initialState!,
        eventData: eventData,
        action: _handleInitialAction,
        lca: this,
      );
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
    _entryGeneration++;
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
