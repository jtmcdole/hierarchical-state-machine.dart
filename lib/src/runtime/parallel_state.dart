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

  bool _isEntryInterrupted(int generation) =>
      !isActive || !hsm.isRunning || _entryGeneration != generation;

  void _activateOnEnter() {
    if (isActive) return;
    isActive = true;
    if (!isRoot) {
      parent?._active = this;
      parent?._history = this;
    }
    hsm.observer.onStateEnter(this);
    onEnter?.call();
  }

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
      if (_isEntryInterrupted(generation)) break;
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

    if (_isEntryInterrupted(generation)) {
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
    if (!isActive) return;
    _entryGeneration++;
    for (final child in _children) {
      if (child.isActive) {
        child._exit(to);
      }
    }
    if (!isActive) return;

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
    final generation = ++_entryGeneration;
    _activateOnEnter();
    if (_isEntryInterrupted(generation)) return;

    final activeChild = this == path.last ? null : path[index + 1];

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
    if (_isEntryInterrupted(generation)) return;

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

  void _enterRegion(
    State<S, E> child,
    BaseState<S, E>? activeChild,
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = HistoryType.none,
  }) {
    // The child is being entered either as part of the target path
    // or as a default entry (index 0 of its own path).
    if (child == activeChild) {
      child._enter(path, index + 1, eventData: eventData, history: history);
      return;
    }

    final defaultHistory = activeChild == null && history == .deep
        ? HistoryType.deep
        : HistoryType.none;
    child._enter([child], 0, eventData: eventData, history: defaultHistory);
  }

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

    hsm.observer.onInternalTransition(this, eventData?.event, eventData?.data);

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
