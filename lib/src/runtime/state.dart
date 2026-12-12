part of '../machine.dart';

/// A simple state, which can have at most one active child.
///
/// States can handle events by registering [EventHandler] via the [addHandler]
/// and [addHandlers] methods. See EventHandler for more information.
base class State<S, E> extends BaseState<S, E> {
  /// Direct descendants of this state.
  final _children = <State<S, E>>[];

  /// The map of all event handlers this state recognizes. See [EventHandler] for
  /// a description of configurations.
  final handlers = <E, List<EventHandler<S, E>>>{};

  /// Set of events that this state defers for later processing.
  final deferEvents = <E>{};

  /// Queue of events and their data that have been deferred by this state.
  final deferredQueue = <EventData<E>>{};

  /// List of completion handlers associated with this state.
  final completionHandlers = <CompletionHandler<S, E>>[];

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

  /// Recursively clears history for this state and all its descendants.
  void _clearHistory() {
    _history = null;
    for (final child in _children) {
      child._clearHistory();
    }
  }

  /// Whether this state is currently in the active chain of states from root.
  ///
  /// Note: the direct children of [ParallelState]s are all considered active if
  /// the parallel state is active.
  @override
  bool isActive = false;

  /// Called when the state is exiting.
  final StateFunction? onExit;

  /// Called when the state is entering.
  final StateFunction? onEnter;

  /// The default state to transition to if we are entered.
  BaseState<S, E>? initialState;

  /// Effect Behavior called when the current state is entered via the default
  /// entry via the [initialState].
  StateFunction? onInitialState;

  /// Returns the state path string from root to this state.
  String get stateString =>
      active == null ? '$this' : '$this/${active?.stateString}';

  /// Create a basic state who can have zero or one active sub-states.
  ///
  /// It is considered an error if [id] is not unique to the owning [Machine].
  State(super.id, super.hsm, {super.parent, this.onEnter, this.onExit}) {
    parent?._children.add(this);
  }

  /// Create a new child state for this state.
  State<S, E> newChild(S id, {bool historyEnabled = false}) =>
      State(id, hsm, parent: this);

  /// Adds a handler for [event] to this state's [handlers].
  ///
  /// Events are handled in the order they are installed. See [EventHandler] for
  /// a deeper explanation of the parameters.
  List<EventHandler<S, E>> addHandler<D extends Object?>(
    E event, {
    BaseState<S, E>? target,
    GuardFunction<E?, D>? guard,
    ActionFunction<E?, D>? action,
    TransitionKind kind = .local,
    HistoryType history = HistoryType.none,
  }) => (handlers[event] ??= [])
    ..add(
      EventHandler(
        target: target,
        guard: guard == null ? null : (event, data) => guard(event, data as D),
        action: action == null
            ? null
            : (event, data) => action(event, data as D),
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
    HistoryType history = HistoryType.none,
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

  /// Called by a child state when it has reached a FinalState.
  void onChildFinal(BaseState<S, E> child) {
    _checkCompletion();
  }

  /// Whether this state is considered complete.
  ///
  /// For a composite state, it is complete when its active child is a
  /// [FinalState].
  bool get isCompleted => active is FinalState<S, E>;

  /// Checks if completion conditions are met and triggers handlers if so.
  void _checkCompletion() {
    // Only evaluate completion handlers while running and complete (for a
    // composite state, its direct active child must be a FinalState).
    if (!hsm.isRunning || !isCompleted) return;

    for (final handler in completionHandlers) {
      final guardPassed = handler.guard?.call() ?? true;
      // A completion guard can stop the machine; abort before transitioning.
      if (!hsm.isRunning) return;
      if (!guardPassed) {
        continue;
      }

      final target = handler.target;
      final action = handler.action;
      if (target == null) {
        hsm._notifyInternalTransition(this, null, null);
        action?.call();
        // First matching completion handler wins, but this state stays
        // completed and must still notify an enclosing ParallelState below.
        break;
      }
      _transition(
        target,
        kind: handler.kind,
        action: action == null ? null : (_, _) => action(),
        history: handler.history,
        lca: handler.lca,
      );
      // First matching completion handler wins.
      return;
    }

    // Propagate completion only to a ParallelState parent, which completes
    // once all of its regions are complete. A composite parent completes only
    // when its own direct active child is a FinalState.
    if (hsm.isRunning && isCompleted) {
      if (parent case final ParallelState<S, E> parallel) {
        parallel.onChildFinal(this);
      }
    }
  }

  /// Adds multiple handlers for [event] to this state's [handlers].
  List<EventHandler<S, E>> addHandlers(
    E event,
    List<EventHandler<S, E>> handlers,
  ) => this.handlers.putIfAbsent(event, () => [])..addAll(handlers);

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
    if (active?._handle(eventData) case (var status, var deferrals)) {
      if (status != HandledStatus.unhandled) {
        return (status, deferrals);
      }
    }
    // A descendant's guard or callback may have stopped the machine without
    // handling the event; stop bubbling before checking this state's handlers.
    if (!hsm.isRunning) return (HandledStatus.unhandled, null);

    if (handlers[eventData.event] case final eventHandlers?) {
      if (_dispatchHandlers(eventHandlers, eventData)) {
        return (HandledStatus.handled, null);
      }
      // Stop before checking deferrals if a handler guard stopped the machine.
      if (!hsm.isRunning) return (HandledStatus.unhandled, null);
    }

    // Check for deferral
    if (deferEvents.contains(eventData.event)) {
      hsm.observer.onEventDeferred(this, eventData.event, eventData.data);
      deferredQueue.add(eventData);
      return (HandledStatus.deferred, deferredQueue);
    }

    hsm.observer.onEventUnhandled(this, eventData.event, eventData.data);
    return (HandledStatus.unhandled, null);
  }

  bool _dispatchHandlers(
    List<EventHandler<S, E>> eventHandlers,
    EventData<E> eventData,
  ) {
    for (final handler in eventHandlers) {
      // 1. Evaluate the guard condition (if one exists).
      final guardPassed =
          handler.guard?.call(eventData.event, eventData.data) ?? true;
      // Abort if the guard stopped or terminated the machine.
      if (!hsm.isRunning) return false;
      if (!guardPassed) {
        continue;
      }

      eventData.handled = true;
      hsm._notifyEventHandled(this, eventData.event, eventData.data);

      // 2. Internal transition (target == null) runs action without exiting.
      final target = handler.target;
      if (target == null) {
        hsm._notifyInternalTransition(this, eventData.event, eventData.data);
        handler.action?.call(eventData.event, eventData.data);
        return true;
      }

      _transition(
        target,
        kind: handler.kind,
        eventData: eventData,
        action: handler.action,
        history: handler.history,
        lca: handler.lca,
      );

      return true;
    }
    return false;
  }

  /// Performs the exit logic for this state and any active child.
  void _exit(List<BaseState<S, E>> to) {
    // Exit bottom-up: skip if already inactive, then exit active child first.
    if (!isActive) return;
    active?._exit(to);
    // Re-check isActive after child exit to avoid double-exiting if a
    // descendant's onExit called stop() and already exited this state.
    if (!isActive) return;

    if (parent?.active == this) {
      parent?._active = null;
    }
    isActive = false;
    hsm._notifyStateExit(this);
    onExit?.call();

    // Replay deferred events to the front of the queue in original order
    // (prepending in reverse). Skip replay if onExit stopped the machine.
    if (hsm.isRunning && deferredQueue.isNotEmpty) {
      for (var deferral in [...deferredQueue].reversed) {
        // Skip events already handled during an earlier replay (for example,
        // when deferred in multiple regions of a parallel state).
        if (!deferral.handled) {
          hsm._prependWork(deferral);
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
    if (!isRoot) {
      parent?._active = this;
      parent?._history = this;
    }
    hsm._notifyStateEnter(this);
    onEnter?.call();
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
    HistoryType history = HistoryType.none,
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
    } else {
      // Step 3: At the end of the explicit path, restore shallow or deep
      // history if requested and previously recorded. Shallow history stops at
      // this child (passing HistoryType.none); deep history propagates down.
      if (history != HistoryType.none && _history != null) {
        hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
        _transition(
          _history!,
          eventData: eventData,
          history: switch (history) {
            HistoryType.deep => HistoryType.deep,
            _ => HistoryType.none,
          },
          lca: this,
        );
        return;
      }

      // Step 4: Fall back to initialState for default entry or when history
      // was requested on a state with no recorded history yet.
      if (initialState != null) {
        hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
        _transition(
          initialState!,
          eventData: eventData,
          action: _handleInitialAction,
          lca: this,
        );
      }
    }
  }

  /// Patches [ActionFunction] to [onInitialState].
  void _handleInitialAction(E? event, Object? data) {
    onInitialState?.call();
  }
}
