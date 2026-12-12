part of '../machine.dart';

/// A state in which all direct descendants are active at the same time.
///
/// Regions enter and process events in declaration order. If an earlier region
/// exits, resets, or stops the parallel state, later regions do not run for
/// that event or entry pass.
///
/// States can handle events by registering [EventHandler] via the [addHandler]
/// and [addHandlers] methods. See [EventHandler] for more information.
base class ParallelState<S, E> extends State<S, E> {
  // Monotonic counter incremented on every exit and entry of this parallel
  // state. Checking isActive alone cannot detect when an earlier region exits
  // and re-enters (resets or forks back into) this same parallel state, since
  // isActive ends up true again under a new generation.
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

  // Returns true if this parallel state exited, reset or re-entered under a
  // new generation, or stopped while iterating over its regions.
  bool _isEntryInterrupted(int generation) =>
      !isActive || !hsm.isRunning || _entryGeneration != generation;

  /// Returns true if this parallel state is active and all regions are
  /// completed.
  @override
  bool get isCompleted {
    if (!isActive || _children.isEmpty) return false;
    for (final child in _children) {
      if (!child.isCompleted) return false;
    }
    return true;
  }

  @override
  String get stateString {
    return '$this/(${[for (final child in _children) child.stateString].join(',')})';
  }

  @override
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    // Track deferred queues from earlier regions so we can remove eventData if
    // a later region handles the event.
    List<Set<EventData<E>>>? allDeferrals;
    final generation = _entryGeneration;

    // Dispatch greedily across regions in declaration order. Stop immediately
    // if an earlier region exits, resets, or stops this parallel state so
    // later regions do not run against stale state.
    for (final child in _children) {
      if (_isEntryInterrupted(generation)) break;
      final (status, childDeferrals) = child._handle(eventData);
      if (status == HandledStatus.deferred && childDeferrals != null) {
        (allDeferrals ??= []).add(childDeferrals);
      }
    }

    if (eventData.handled) {
      // A later region handled the event, so drop deferrals collected from
      // earlier regions to prevent duplicate replay when they exit.
      if (allDeferrals != null) {
        for (final deferrals in allDeferrals) {
          deferrals.remove(eventData);
          hsm.observer.onEventDropped(this, eventData.event, eventData.data);
        }
      }

      return (HandledStatus.handled, null);
    }

    // Skip deferrals and this parallel state's own handlers if a region
    // callback exited, reset, or stopped the machine without handling the
    // event.
    if (_isEntryInterrupted(generation)) {
      return (HandledStatus.unhandled, null);
    }

    if (allDeferrals?.isNotEmpty ?? false) {
      return (HandledStatus.deferred, allDeferrals!.first);
    }

    // No region handled or deferred the event; fall through to this parallel
    // state's own handlers and deferrals.
    return super._handle(eventData);
  }

  @override
  void _exit(List<BaseState<S, E>> to) {
    if (!isActive) return;
    // Increment generation before exiting regions so any in-flight entry or
    // dispatch loop on the call stack sees the interruption immediately.
    _entryGeneration++;
    for (final child in _children) {
      if (child.isActive) {
        child._exit(to);
      }
    }
    // Re-check isActive in case a region's onExit called stop() and already
    // exited and cleared this parallel state.
    if (!isActive) return;

    if (parent?.active == this) {
      parent?._active = null;
    }
    isActive = false;
    hsm._notifyStateExit(this);
    onExit?.call();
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
    HistoryType history = HistoryType.none,
  }) {
    // Capture a fresh generation so we can halt if onEnter or any region
    // exits, resets, or stops this parallel state mid-entry.
    final generation = ++_entryGeneration;
    _activateOnEnter();
    if (_isEntryInterrupted(generation)) return;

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
    if (_isEntryInterrupted(generation)) return;
    if (activeChild == null && initialState != null) {
      hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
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
