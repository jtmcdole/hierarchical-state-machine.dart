part of '../machine.dart';

/// A simple state, which can have at most one active child.
///
/// States can handle events by registering [EventHandler] via [addHandler].
/// See [EventHandler] for more information.
base class State<S, E> extends BaseState<S, E> {
  /// Direct descendants of this state.
  final _children = <State<S, E>>[];

  /// Named PSSM `EntryPoint` border pseudostates owned by this state.
  final _entryPoints = <Enum, EntryPointState<S, E>>{};

  /// Named PSSM `ExitPoint` border pseudostates owned by this state.
  final _exitPoints = <Enum, ExitPointState<S, E>>{};

  /// The map of all event handlers this state recognizes. See [EventHandler] for
  /// a description of configurations.
  final handlers = <E, List<EventHandler<S, E>>>{};

  /// Set of events that this state defers for later processing.
  final deferEvents = <E>{};

  /// Queue of events and their data that have been deferred by this state.
  final deferredQueue = <EventData<E>>{};

  /// List of completion handlers associated with this state.
  final completionHandlers = <CompletionHandler<S, E>>[];

  /// Relative time-triggered handlers grouped by delay duration.
  final afterHandlers = <Duration, List<AfterHandler<S, E>>>{};

  final List<Timer> _activeTimers = [];

  /// The currently active descendent, this state, or null.
  ///
  /// If this state is anywhere in the active path, this field will be set. If
  /// this state is the leaf, then active is set to self. If any ancestor
  /// is focused, then this is set to the next direct descendant.
  State<S, E>? get active => _active;
  State<S, E>? _active;

  /// The most recently active direct child of this state.
  ///
  /// Used for history restoration.
  State<S, E>? _history;

  /// The most recently active direct child of this state.
  @visibleForTesting
  State<S, E>? get history => _history;

  /// Whether this state is currently in the active chain of states from root.
  ///
  /// Note: the direct children of [ParallelState]s are all considered active if
  /// the parallel state is active.
  @override
  bool isActive = false;

  // Re-entrancy guard set immediately before notifying observers and invoking
  // onExit so isActive remains true during onExit while preventing double-exit
  // if onExit calls Machine.stop().
  bool _exiting = false;

  /// Whether this state has no child state definitions (a leaf/simple state).
  final bool isSimple;

  /// Whether this state's region has completed (either via a [FinalState] child
  /// or an upward local transition to this state).
  bool _regionCompleted = false;

  /// Whether completion handlers have already been evaluated for the current
  /// entry/completion cycle.
  bool _completionDispatched = false;

  /// Called when the state is exiting.
  final StateFunction? onExit;

  /// Called when the state is entering.
  final StateFunction? onEnter;

  /// Optional cancelable ongoing activity started upon entering this state.
  final ActivityFunction? onActivity;

  CancellationToken? _activityToken;
  bool _activityCompleted = true;
  int _stateGeneration = 0;

  /// The default state to transition to if we are entered.
  BaseState<S, E>? initialState;

  /// Effect Behavior called when the current state is entered via the default
  /// entry via the [initialState].
  StateFunction? onInitialState;

  /// Optional default transition used when entering via shallow history with
  /// no recorded history.
  (BaseState<S, E>, StateFunction?)? shallowHistoryDefault;

  /// Optional default transition used when entering via deep history with no
  /// recorded history.
  (BaseState<S, E>, StateFunction?)? deepHistoryDefault;

  /// Returns the state path string from root to this state.
  String get stateString =>
      active == null ? '$this' : '$this/${active?.stateString}';

  /// Create a basic state who can have zero or one active sub-states.
  ///
  /// It is considered an error if [id] is not unique to the owning [Machine].
  State(
    super.id,
    super.hsm, {
    super.parent,
    this.onEnter,
    this.onActivity,
    this.onExit,
    this.isSimple = false,
  }) {
    parent?._children.add(this);
  }

  /// Adds a handler for [event] to this state's [handlers].
  ///
  /// Events are handled in the order they are installed. See [EventHandler] for
  /// a deeper explanation of the parameters.
  List<EventHandler<S, E>> addHandler(
    E event, {
    BaseState<S, E>? target,
    GuardFunction<E?, Object?>? guard,
    ActionFunction<E?, Object?>? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) => (handlers[event] ??= [])
    ..add(
      EventHandler(
        target: target,
        guard: guard,
        action: action,
        kind: kind,
        history: history,
      ),
    );

  /// Adds a completion handler to this state.
  ///
  /// Completion handlers are evaluated when this state is "completed".
  /// For a composite state, it is completed when its active child is a [FinalState].
  /// For a parallel state, it is completed when all its children are in a [FinalState].
  void addCompletionHandler({
    BaseState<S, E>? target,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) {
    completionHandlers.add(
      CompletionHandler(
        target: target,
        guard: guard,
        action: action,
        kind: kind,
        history: history,
      ),
    );
  }

  /// Adds an `after` time-triggered handler grouped by [duration].
  AfterHandler<S, E> addAfterHandler({
    required Duration duration,
    BaseState<S, E>? target,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) {
    final handler = AfterHandler<S, E>(
      duration: duration,
      target: target,
      guard: guard,
      action: action,
      kind: kind,
      history: history,
    );
    (afterHandlers[duration] ??= []).add(handler);
    return handler;
  }

  /// Called by a child state when its region reaches completion.
  void onChildFinal() {
    _regionCompleted = true;
    if (!_completionDispatched) {
      hsm._enqueueCompletion(this);
    }
  }

  /// Whether this state's internal region has completed (distinct from simple
  /// leaf auto-completion so leaf parallel regions do not spuriously complete
  /// their enclosing [ParallelState]).
  bool get isRegionCompleted => _regionCompleted || active is FinalState<S, E>;

  /// Whether this state is considered complete for evaluating its own
  /// [completionHandlers].
  bool get isCompleted =>
      isActive && _activityCompleted && (isSimple || isRegionCompleted);

  /// Checks if completion conditions are met and triggers handlers if so.
  void _checkCompletion() {
    if (!hsm.isRunning || !isActive || !isCompleted || _completionDispatched) {
      return;
    }
    _completionDispatched = true;

    if (_findMatchingCompletion() case (
      final handler,
      final resolution,
      final joinDispatch,
    )) {
      final target = handler.target;
      final action = handler.action;
      if (target == null) {
        hsm._notifyInternalTransition(this, null, null);
        action?.call();
      } else if (joinDispatch != null) {
        _transitionToJoin(
          joinDispatch.join,
          action: action == null ? null : (_, _) => action(),
          outgoing: joinDispatch.outgoing,
        );
        return;
      } else {
        _executeResolvedTransition(
          target,
          resolution!,
          kind: handler.kind,
          action: action == null ? null : (_, _) => action(),
          history: handler.history,
          lca: handler.lca,
        );
        return;
      }
    }

    _propagateOrHaltCompletion();
  }

  (CompletionHandler<S, E>, _JunctionResolution<S, E>?, _JoinDispatch<S, E>?)?
  _findMatchingCompletion() {
    for (final handler in completionHandlers) {
      final matched = _matchCompletionHandler(handler);
      if (!hsm.isRunning || !isActive) return null;
      if (matched != null) return matched;
    }
    return null;
  }

  (CompletionHandler<S, E>, _JunctionResolution<S, E>?, _JoinDispatch<S, E>?)?
  _matchCompletionHandler(CompletionHandler<S, E> handler) {
    final guardPassed = handler.guard?.call() ?? true;
    // A completion guard can stop the machine; abort before transitioning.
    if (!hsm.isRunning || !isActive || !guardPassed) return null;

    final target = handler.target;
    if (target == null) return (handler, null, null);
    if (target is JoinState<S, E>) {
      return _matchJoinCompletion(handler, target);
    }

    final resolution = _resolveStaticTransition(
      this,
      target,
      handler.kind,
      handler.history,
      null,
      startIndex: handler.lca?.path.length ?? 0,
    );
    if (!hsm.isRunning || !isActive || resolution == null) return null;
    return (handler, resolution, null);
  }

  (CompletionHandler<S, E>, _JunctionResolution<S, E>?, _JoinDispatch<S, E>)?
  _matchJoinCompletion(CompletionHandler<S, E> handler, JoinState<S, E> join) {
    if (!join._isFinalArrival(this)) {
      return (handler, null, _JoinDispatch(join));
    }
    final selected = join._selectOutgoingOnFinalArrival(this);
    if (selected == null) return null;
    return (
      handler,
      selected.resolution,
      _JoinDispatch(join, outgoing: selected),
    );
  }

  void _propagateOrHaltCompletion() {
    if (!hsm.isRunning || !isActive) return;
    final regionDone = this is ParallelState<S, E>
        ? isCompleted
        : (isRegionCompleted && _activityCompleted);
    if (!regionDone) return;

    if (parent case final ParallelState<S, E> parallel) {
      parallel.onChildFinal();
    } else if (isRoot) {
      hsm._completeMachine();
    }
  }

  /// Registers [event] as deferred by this state.
  ///
  /// When this state is active and an event of type [event] is received, it will
  /// be added to [deferredQueue] and processed after this state is exited.
  void addDeferral(E event) => deferEvents.add(event);

  /// Internal handler for events, to be implemented by subclasses.
  // Event dispatch order:
  // 1. Active child first (deepest active state gets priority).
  // 2. This state's own handlers (first passing guard wins).
  // 3. This state's deferrals.
  // 4. Return unhandled so the event bubbles to the parent.
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    if (active?._handle(eventData) case (final status, final deferrals)) {
      if (status != .unhandled) {
        return (status, deferrals);
      }
    }
    // A descendant's guard or callback may have stopped the machine without
    // handling the event; stop bubbling before checking this state's handlers.
    if (!hsm.isRunning) return (.unhandled, null);

    if (handlers[eventData.event] case final eventHandlers?) {
      if (_dispatchHandlers(eventHandlers, eventData)) {
        return (.handled, null);
      }
      // Stop before checking deferrals if a handler guard stopped the machine.
      if (!hsm.isRunning) return (.unhandled, null);
    }

    // Check for deferral
    if (deferEvents.contains(eventData.event)) {
      hsm.observer.onEventDeferred(this, eventData.event, eventData.data);
      if (!hsm.isRunning) return (.unhandled, null);
      deferredQueue.add(eventData);
      return (.deferred, deferredQueue);
    }

    hsm.observer.onEventUnhandled(this, eventData.event, eventData.data);
    return (.unhandled, null);
  }

  // Phase 1 (read-only) transition selection for orthogonal 2-phase dispatch.
  // Evaluates active descendant first, then own handlers, then own deferrals,
  // without mutating deferredQueue, isActive, or notifying observers.
  _SelectionResult<S, E> _selectTransitions(
    EventData<E> eventData, {
    _TentativeArrivals<S, E>? tentative,
  }) {
    if (!isActive) return const _UnhandledSelection();
    if (active?._selectTransitions(eventData, tentative: tentative)
        case final result? when result is! _UnhandledSelection<S, E>) {
      return result;
    }
    if (!hsm.isRunning) return const _UnhandledSelection();
    return _selectOwnTransition(eventData, tentative: tentative);
  }

  _SelectionResult<S, E> _selectOwnTransition(
    EventData<E> eventData, {
    _TentativeArrivals<S, E>? tentative,
  }) {
    if (handlers[eventData.event] case final eventHandlers?) {
      if (_findMatchingHandler(eventHandlers, eventData, tentative: tentative)
          case (final handler, final resolution)) {
        return _TransitionSelection([
          _SelectedTransition(this, handler, resolution),
        ]);
      }
      if (!hsm.isRunning) return const _UnhandledSelection();
    }

    if (deferEvents.contains(eventData.event)) {
      return _DeferredSelection([this]);
    }
    return const _UnhandledSelection();
  }

  (EventHandler<S, E>, _JunctionResolution<S, E>)? _findMatchingHandler(
    List<EventHandler<S, E>> eventHandlers,
    EventData<E> eventData, {
    _TentativeArrivals<S, E>? tentative,
  }) {
    for (final handler in eventHandlers) {
      final guardPassed =
          handler.guard?.call(eventData.event, eventData.data) ?? true;
      // Abort if the guard stopped or terminated the machine.
      if (!hsm.isRunning) return null;
      if (!guardPassed) continue;

      final target = handler.target;
      if (target == null || handler._isUpwardLocal) {
        return (handler, const _JunctionResolution());
      }
      final resolution = _resolveStaticTransition(
        this,
        target,
        handler.kind,
        handler.history,
        eventData,
        startIndex: handler.lca?.path.length ?? 0,
        tentative: tentative,
      );
      if (!hsm.isRunning) return null;
      if (resolution != null) {
        return (handler, resolution);
      }
    }
    return null;
  }

  bool _dispatchHandlers(
    List<EventHandler<S, E>> eventHandlers,
    EventData<E> eventData,
  ) {
    final match = _findMatchingHandler(eventHandlers, eventData);
    if (match == null) return false;
    final (handler, resolution) = match;
    _fireHandler(handler, eventData, resolution);
    return true;
  }

  void _fireHandler(
    EventHandler<S, E> handler,
    EventData<E> eventData,
    _JunctionResolution<S, E> resolution,
  ) {
    eventData.handled = true;
    hsm._notifyEventHandled(this, eventData.event, eventData.data);

    // Internal transition (target == null) runs action without exiting.
    final target = handler.target;
    if (target == null) {
      hsm._notifyInternalTransition(this, eventData.event, eventData.data);
      handler.action?.call(eventData.event, eventData.data);
      return;
    }

    _executeResolvedTransition(
      target,
      resolution,
      kind: handler.kind,
      eventData: eventData,
      action: handler.action,
      history: handler.history,
      lca: handler.lca,
    );
  }

  /// Performs the exit logic for this state and any active child.
  void _exit({Set<EventData<E>>? released}) {
    // Exit bottom-up: skip if already inactive or already exiting (guards
    // against re-entrant stop() from this state's own onExit).
    if (!isActive || _exiting) return;
    active?._exit(released: released);
    // Re-check after child exit in case a descendant's onExit called stop()
    // and already exited this state.
    if (!isActive || _exiting) return;

    _cancelTimers();
    try {
      _cancelActivity();
      // Re-check in case a whenCancelled callback called stop() and already
      // exited this state bottom-up.
      if (!isActive || _exiting) return;

      _exiting = true;
      hsm._notifyStateExit(this);
      onExit?.call();
    } finally {
      _resetOnExit();
    }

    _collectReleasedDeferrals(released);
  }

  void _resetOnExit() {
    if (parent case final ParallelState<S, E> parallel) {
      parallel._pruneBarriersForRegion(this);
    }
    if (parent?.active == this) {
      parent?._active = null;
    }
    isActive = false;
    _exiting = false;
    _regionCompleted = false;
    _completionDispatched = false;
    _activityCompleted = true;
  }

  void _startActivity() {
    final activity = onActivity;
    if (activity == null) {
      _activityCompleted = true;
      return;
    }
    final token = CancellationToken._();
    final gen = _stateGeneration;
    _activityToken = token;
    _activityCompleted = false;

    Future<void>.sync(() => activity(token)).then(
      (_) => _onActivityDone(token, gen),
      onError: (Object error, StackTrace stackTrace) =>
          _handleActivityError(token, gen, error, stackTrace),
    );
  }

  bool _isCurrentGeneration(int gen) =>
      isActive && _stateGeneration == gen && hsm.isRunning;

  void _onActivityDone(CancellationToken token, int gen) {
    if (token.isCancelled || !_isCurrentGeneration(gen)) {
      return;
    }
    _activityToken = null;
    _activityCompleted = true;
    hsm._scheduleAsyncCompletion(this);
  }

  void _handleActivityError(
    CancellationToken token,
    int gen,
    Object error,
    StackTrace stackTrace,
  ) {
    if (token.isCancelled || _stateGeneration != gen) return;
    hsm.observer.onAsyncError(this, error, stackTrace);
  }

  void _cancelActivity() {
    final token = _activityToken;
    _activityToken = null;
    token?._cancel(
      onError: (error, stackTrace) =>
          hsm.observer.onAsyncError(this, error, stackTrace),
    );
  }

  void _startTimers() {
    if (afterHandlers.isEmpty) return;
    final gen = _stateGeneration;
    for (final MapEntry(key: duration, value: handlers)
        in afterHandlers.entries) {
      late final Timer timer;
      timer = Timer(duration, () {
        _activeTimers.remove(timer);
        if (!_isCurrentGeneration(gen)) return;
        hsm._scheduleTimerWork(this, () => _fireAfterHandlers(handlers, gen));
      });
      _activeTimers.add(timer);
    }
  }

  void _cancelTimers() {
    if (_activeTimers.isEmpty) return;
    for (final timer in _activeTimers) {
      timer.cancel();
    }
    _activeTimers.clear();
  }

  void _fireAfterHandlers(List<AfterHandler<S, E>> handlers, int gen) {
    if (!_isCurrentGeneration(gen)) return;
    for (final handler in handlers) {
      final passed = handler.guard?.call() ?? true;
      if (!_isCurrentGeneration(gen)) return;
      if (!passed) continue;

      final target = handler.target;
      if (target == null) {
        hsm._notifyInternalTransition(this, null, null);
        handler.action?.call();
        return;
      }
      final resolution = _resolveStaticTransition(
        this,
        target,
        handler.kind,
        handler.history,
        null,
        startIndex: handler.lca?.path.length ?? 0,
      );
      if (!_isCurrentGeneration(gen)) return;
      if (resolution == null) continue;

      _fireAfterHandler(handler, target, resolution);
      return;
    }
  }

  void _fireAfterHandler(
    AfterHandler<S, E> handler,
    BaseState<S, E> target,
    _JunctionResolution<S, E> resolution,
  ) {
    final action = handler.action;
    _executeResolvedTransition(
      target,
      resolution,
      kind: handler.kind,
      action: action != null ? (_, _) => action() : null,
      history: handler.history,
      lca: handler.lca,
    );
  }

  void _collectReleasedDeferrals(Set<EventData<E>>? released) {
    // Collect deferred events for FIFO replay once the full exit pass below
    // the LCA finishes. Skip collection if onExit stopped the machine.
    if (hsm.isRunning && released != null && deferredQueue.isNotEmpty) {
      for (final deferral in deferredQueue) {
        if (!deferral.handled) {
          released.add(deferral);
        }
      }
      deferredQueue.clear();
    }
  }

  // Activates this state if not already active (a local transition to an
  // ancestor skips onEnter). Updates parent pointers before notifying the
  // observer and running onEnter so callbacks see the new active path.
  void _activateOnEnter() {
    if (isActive) return;
    isActive = true;
    _stateGeneration++;
    _regionCompleted = false;
    _completionDispatched = false;
    _activityCompleted = onActivity == null;
    _resetAncestorsOnEnter();
    hsm._notifyStateEnter(this);
    onEnter?.call();
    if (isActive && hsm.isRunning) {
      _startActivity();
    }
    if (isActive && hsm.isRunning) {
      _startTimers();
    }
  }

  void _resetAncestorsOnEnter() {
    final parent = this.parent;
    if (parent == null || isRoot) return;
    final clearCompletion = this is! FinalState<S, E>;
    if (parent is! ParallelState<S, E>) {
      parent._active = this;
      if (clearCompletion) {
        parent._history = this;
      }
    }
    State<S, E> child = this;
    for (var anc = this.parent; anc != null; child = anc, anc = anc.parent) {
      if (anc is ParallelState<S, E>) {
        anc._pruneBarriersForRegion(child);
      }
      if (clearCompletion) {
        anc._regionCompleted = false;
        anc._completionDispatched = false;
      }
    }
  }

  // Descends along [path] toward a fork's target ParallelState, activating
  // each ancestor top-down in declaration order.
  void _enterForFork(
    List<BaseState<S, E>> path,
    int index,
    List<ForkTransition<S, E>> transitions, {
    EventData<E>? eventData,
  }) {
    _activateOnEnter();
    if (!isActive || !hsm.isRunning) return;

    if (index < path.length - 1) {
      (path[index + 1] as State<S, E>)._enterForFork(
        path,
        index + 1,
        transitions,
        eventData: eventData,
      );
    }
  }

  /// Performs entrance logic for this state and any active child, recursively.
  ///
  /// When a state is entered, the optional [onEnter] method is called.
  /// If this state is the final target and an [initialState] is defined, that
  /// state will then be transitioned to.
  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    // Step 1: Activate this state if not already active.
    _activateOnEnter();
    // Halt descent if onEnter stopped or terminated the machine.
    if (!hsm.isRunning) return;

    // Step 2: If an explicit target path continues below this state, descend
    // to the next state along path.
    if (index < path.length - 1) {
      path[index + 1]._enter(
        path,
        index + 1,
        eventData: eventData,
        history: history,
      );
      return;
    }

    _enterTargetLeaf(eventData: eventData, history: history);
  }

  void _enterTargetLeaf({
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    // Step 3: At the end of the explicit path, restore shallow or deep
    // history if requested and previously recorded. Shallow history stops at
    // this child (passing HistoryType.none); deep history propagates down.
    if (_history case final target? when history != .none) {
      hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
      _transition(
        target,
        eventData: eventData,
        history: history == .deep ? .deep : .none,
        lca: this,
      );
      return;
    }

    // Step 3b: When history was requested with no recorded history (first
    // visit or cleared by FinalState), follow the matching default history
    // transition if configured (PSSM §8.5.7.4).
    final historyDefault = switch (history) {
      .shallow => shallowHistoryDefault,
      .deep => deepHistoryDefault,
      .none => null,
    };
    if (historyDefault case (final target, final action)) {
      _enterChildTarget(
        target,
        eventData: eventData,
        action: action != null ? (_, _) => action() : null,
      );
      return;
    }

    // Step 4: Fall back to initialState for default entry or when history
    // was requested on a state with no recorded history or matching default.
    if (initialState case final target?) {
      _enterChildTarget(
        target,
        eventData: eventData,
        action: _handleInitialAction,
      );
      return;
    }

    // Step 5: Simple (leaf) states auto-complete upon finishing entry when
    // they declare completion handlers (simple states without handlers never
    // complete their parent per UML §14.2.3.8.3 / PSSM Behavior 003-B).
    if (isSimple && isActive && completionHandlers.isNotEmpty) {
      hsm._enqueueCompletion(this);
    }
  }

  void _enterChildTarget(
    BaseState<S, E> target, {
    EventData<E>? eventData,
    ActionFunction<E?, Object?>? action,
  }) {
    if (target is JunctionState<S, E>) {
      if (hsm._pendingJunctionChains?.remove(target) case final chain?) {
        hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
        target._executeEnteredChain(
          chain,
          eventData,
          source: this,
          incomingAction: action,
        );
        return;
      }
      final resolution = target._resolveStaticChainInternal(
        eventData,
        null,
        this,
        .local,
        null,
        null,
        isEnteredAnchor: true,
      );
      if (!hsm.isRunning) return;
      if (resolution == null) {
        throw StateError(
          'State($id) initial transition to $target could not reach a valid '
          'state because a downstream JunctionBlueprint or border point had '
          'no passing guard or defaultTransition.',
        );
      }
      hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
      _runWithResolution(
        resolution,
        () => target._executeEnteredChain(
          resolution.directChain!,
          eventData,
          source: this,
          incomingAction: action,
        ),
      );
      return;
    }
    if (!hsm._inResolvedTransition &&
        hsm._hasStaticPseudostates &&
        (target is ForkState<S, E> ||
            target is EntryPointState<S, E> ||
            (target is State<S, E> && !target.isSimple))) {
      final resolution = _resolveStaticTransition(
        this,
        target,
        .local,
        .none,
        eventData,
        startIndex: path.length,
      );
      if (!hsm.isRunning) return;
      if (resolution == null) {
        throw StateError(
          'State($id) initial transition to $target could not reach a valid '
          'state because a downstream JunctionBlueprint or border point had '
          'no passing guard or defaultTransition.',
        );
      }
      hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
      _runWithResolution(
        resolution,
        () => _transition(
          target,
          eventData: eventData,
          action: action,
          lca: this,
        ),
      );
      return;
    }
    hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
    _transition(target, eventData: eventData, action: action, lca: this);
  }

  /// Patches [ActionFunction] to [onInitialState].
  void _handleInitialAction(E? event, Object? data) {
    onInitialState?.call();
  }
}

final class _SelectedTransition<S, E> {
  final State<S, E> source;
  final EventHandler<S, E> handler;
  final _JunctionResolution<S, E> resolution;

  const _SelectedTransition(this.source, this.handler, this.resolution);

  BaseState<S, E>? get effectiveTarget =>
      resolution.directChain?.last.target ?? handler.target;

  BaseState<S, E>? get transitionDomain {
    final target = handler.target;
    if (target == null) return source;
    final baseDomain = switch (resolution.directChain) {
      final chain? => _compoundTransitionDomain(source, chain, handler.kind),
      null => _edgeDomain(
        source,
        target,
        handler.kind,
        handler.history,
        handler.lca,
      ),
    };
    if (!resolution.hasDomain) return baseDomain;
    return _shallowestState(baseDomain, resolution.transitionDomain);
  }
}

sealed class _SelectionResult<S, E> {
  const _SelectionResult();
}

final class _UnhandledSelection<S, E> extends _SelectionResult<S, E> {
  const _UnhandledSelection();
}

final class _TransitionConflict<S, E> {
  final ParallelState<S, E> parallelState;
  final State<S, E> suppressedSource;

  const _TransitionConflict(this.parallelState, this.suppressedSource);
}

final class _TransitionSelection<S, E> extends _SelectionResult<S, E> {
  final List<_SelectedTransition<S, E>> transitions;
  final List<_TransitionConflict<S, E>>? conflicts;

  const _TransitionSelection(this.transitions, {this.conflicts});
}

final class _DeferredSelection<S, E> extends _SelectionResult<S, E> {
  final List<State<S, E>> deferringStates;

  const _DeferredSelection(this.deferringStates);
}
