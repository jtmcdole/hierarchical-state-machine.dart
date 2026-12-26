library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:meta/meta.dart';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';

// Event-related classes
part 'event_handler.dart';

// State-related classes
part 'runtime/cancellation_token.dart';
part 'runtime/hsm_state.dart';
part 'runtime/base_state.dart';
part 'runtime/state.dart';
part 'runtime/parallel_state.dart';
part 'runtime/choice_state.dart';
part 'runtime/junction_state.dart';
part 'runtime/fork_state.dart';
part 'runtime/join_state.dart';
part 'runtime/entry_point_state.dart';
part 'runtime/exit_point_state.dart';
part 'runtime/final_state.dart';
part 'runtime/terminate_state.dart';

// Blueprints
part 'blueprints/errors.dart';
part 'blueprints/machine.dart';
part 'blueprints/border_points.dart';
part 'blueprints/transitions.dart';
part 'blueprints/states.dart';
part 'blueprints/lca.dart';

part 'runtime/observer.dart';

part 'serializer.dart';

// One-shot lifecycle: unstarted -> starting -> running -> stopped.
// Once stopped or terminated, a machine cannot restart; compile a fresh
// Machine from the blueprint instead.
enum _MachineLifecycle { unstarted, starting, running, stopped }

/// A hierarchical state machine (HSM) container of [S] states that accepts
/// [E] events.
///
/// Events are processed by recursively passing the event through [root] and to
/// any active states for handling. If a state is handled by a descendant, it
/// does not bubble up. [State]s can be simple (leaf), composite
/// (having children), or [ParallelState] (all children active at once).
final class Machine<S, E> {
  /// The observer that receives notifications about machine events and transitions.
  final MachineObserver<S, E> observer;

  /// Counter to keep ID's unique in all deferral and work queues.
  int _nextEventDataId = 0;

  /// The name of this state machine.
  final String name;

  /// Returns whether the state machine is currently running.
  bool get isRunning => _lifecycle == .running;
  _MachineLifecycle _lifecycle = .unstarted;

  // Debug-only counter tracking active mid-transition observer callbacks so
  // stop() fails fast with the caller's stack trace during development.
  int _observerDepth = 0;

  /// The root state of the machine.
  HsmState<S, E> get root => _root;
  late final State<S, E> _root;

  /// Called when a [TerminateState] is entered.
  final void Function()? onTerminated;

  /// The map of all states in this machine, by their [State.id].
  final _states = <S, BaseState<S, E>>{};

  Machine._uninitialized({
    this.name = '',
    MachineObserver<S, E>? observer,
    this.onTerminated,
  }) : observer = observer ?? NoOpObserver<S, E>();

  void _setRoot(State<S, E> rootState, Map<S, BaseState<S, E>> states) {
    _root = rootState;
    _states.addAll(states);
  }

  /// Returns the state with the given [id], if it exists in this machine.
  HsmState<S, E>? getState(S id) => _states[id];

  /// Starts the state machine and enters the root state.
  ///
  /// Returns `false` if the machine is already running or has been stopped or
  /// terminated. Stopped machines cannot be restarted; compile a new [Machine]
  /// from the blueprint instead.
  bool start() {
    if (_lifecycle != .unstarted) return false;
    _lifecycle = .starting;
    try {
      observer.onMachineStarting(this);
    } catch (_) {
      _lifecycle = .unstarted;
      rethrow;
    }
    _lifecycle = .running;
    // Hold the event lock during startup so re-entrant handle() calls from
    // onEnter or initial actions queue until the initial tree finishes
    // entering and completion events drain, then drain user events in FIFO order.
    _runWithEventLock(() {
      if (_hasStaticPseudostates) {
        final resolution = _resolveStaticTarget(_root, null);
        if (!isRunning) return;
        if (resolution == null) {
          throw StateError(
            'Machine($name) could not start because an initial static '
            'pseudostate or border point on ${_root.id} had no valid path.',
          );
        }
        _root._runWithResolution(resolution, () {
          _root._enter([_root], 0);
        });
      } else {
        _root._enter([_root], 0);
      }
      _drainCompletionQueue();
      // Skip onMachineStarted if an entry or completion callback stopped,
      // terminated, or completed the machine during startup.
      if (isRunning) {
        observer.onMachineStarted(this);
      }
    });
    return true;
  }

  /// Halts a running machine permanently, running exit callbacks across all
  /// active states and releasing runtime state.
  ///
  /// Pending events in the queue complete with `false`, all active flags,
  /// history pointers, and deferred queues are cleared, and [onSettled] closes
  /// once any active handler finishes. Returns `false` if the machine is not
  /// running.
  ///
  /// Stopped machines cannot be restarted or rehydrated with
  /// [Serializer.decode]; compile a new [Machine] from the blueprint instead.
  bool stop() {
    assert(
      _observerDepth == 0,
      'Machine.stop() cannot be called from a MachineObserver state or '
      'transition callback.',
    );
    return _halt(
      beforeClear: () => _exitAllForStop(_root),
      notify: () => observer.onMachineStopped(this),
    );
  }

  /// Best-effort bottom-up exit for [stop], isolating errors per child,
  /// activity cancellation, observer exit, and [State.onExit] so sibling
  /// regions and ancestors still tear down cleanly before rethrowing the first
  /// error.
  void _exitAllForStop(State<S, E> root) {
    (Object, StackTrace)? firstError;
    void runIsolated(void Function() step) {
      try {
        step();
      } catch (error, stackTrace) {
        firstError ??= (error, stackTrace);
      }
    }

    _exitStateForStop(root, runIsolated);
    if (firstError case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  void _exitStateForStop(
    State<S, E> state,
    void Function(void Function()) runIsolated,
  ) {
    if (!state.isActive || state._exiting) return;
    if (state is ParallelState<S, E>) {
      state._entryGeneration++;
      for (final child in state._children) {
        _exitStateForStop(child, runIsolated);
      }
    } else if (state.active case final child?) {
      _exitStateForStop(child, runIsolated);
    }
    if (!state.isActive || state._exiting) return;

    state._cancelTimers();
    runIsolated(state._cancelActivity);
    if (!state.isActive || state._exiting) return;

    state._exiting = true;
    try {
      runIsolated(() => _notifyStateExit(state));
      if (state.onExit case final onExit?) {
        runIsolated(onExit);
      }
    } finally {
      state._resetOnExit();
    }
  }

  /// Immediately halts the machine permanently, clearing runtime state.
  void _terminate() {
    _halt(
      notify: () {
        try {
          observer.onMachineTerminated(this);
        } finally {
          onTerminated?.call();
        }
      },
    );
  }

  /// Halts the machine when the root state completes with no firing completion
  /// transition (PSSM Final 001), without running `root.onExit`.
  void _completeMachine() {
    _halt(notify: () => observer.onMachineStopped(this));
  }

  /// Shared permanent teardown used by [stop], [_terminate], and
  /// [_completeMachine]. Isolates teardown errors so queues drain, lifecycle
  /// hooks fire, and [onSettled] closes even if an exit or observer throws.
  bool _halt({void Function()? beforeClear, required void Function() notify}) {
    if (!isRunning) return false;
    // Mark stopped before running exit callbacks so re-entrant handle() calls,
    // transitions, and deferred-event replays halt immediately.
    _lifecycle = .stopped;
    try {
      beforeClear?.call();
    } finally {
      try {
        _clearRuntimeState();
      } finally {
        _drainQueueAsUnhandled();
        try {
          notify();
        } finally {
          // Emit onSettled and close _settling now when called outside an event
          // loop; otherwise _finishEventLoop() does it once dispatch unwinds.
          if (!_handlingEvent) {
            _notifySettled();
          }
        }
      }
    }
    return true;
  }

  /// Clears active flags, pointers, history, completion state, activities, and
  /// deferred queues.
  void _clearRuntimeState() {
    _completionQueue.clear();
    _queuedCompletions.clear();
    _pendingDeferredReleases.clear();
    _pendingJunctionChains = null;
    _pendingEntryBranches = null;
    _pendingExitBranches = null;
    _inResolvedTransition = false;
    final activitiesToCancel = <State<S, E>>[];
    for (final state in _states.values) {
      if (state is JoinState<S, E>) {
        state._arrived.clear();
      } else if (state is State<S, E>) {
        if (state is ParallelState<S, E>) {
          state._clearBarriers();
        }
        state._cancelTimers();
        if (state._activityToken != null) {
          activitiesToCancel.add(state);
        }
        state._stateGeneration++;
        state._activityCompleted = true;
        state.isActive = false;
        state._exiting = false;
        state._regionCompleted = false;
        state._completionDispatched = false;
        state._active = null;
        state._history = null;
        state.deferredQueue.clear();
      }
    }
    _cancelPendingActivities(activitiesToCancel);
  }

  void _cancelPendingActivities(List<State<S, E>> states) {
    Object? firstError;
    StackTrace? firstStackTrace;
    for (final state in states) {
      try {
        state._cancelActivity();
      } catch (error, stackTrace) {
        if (firstError == null) {
          firstError = error;
          firstStackTrace = stackTrace;
        }
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  /// Notifies settled waiters and closes the stream controller once stopped.
  void _notifySettled() {
    final controller = _settling;
    if (controller == null || controller.isClosed) return;
    controller.add(this);
    // Close the stream once stopped so listeners and `await settled` do not
    // stay open on a permanently halted machine.
    if (_lifecycle == .stopped && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  /// Removes all queued work and completes any pending futures with `false`.
  void _drainQueueAsUnhandled() {
    _completionQueue.clear();
    _queuedCompletions.clear();
    while (_eventQueue.isNotEmpty) {
      final work = _eventQueue.removeFirst();
      if (work case _EventWork<S, E>(
        completer: final completer?,
      ) when !completer.isCompleted) {
        completer.complete(false);
      }
    }
  }

  /// Returns if the machine is currently processing events.
  ///
  /// Since events are processed asynchronously, this informs the external
  /// caller that events have been queued and are being processed.
  bool get isHandlingEvent => _handlingEvent;
  bool _handlingEvent = false;

  /// Queued work represents events and relative timers received while the
  /// machine is processing events - i.e. generated via [EventHandler.action],
  /// [EventHandler.guard], or expired [AfterBlueprint] timers.
  final Queue<_QueuedWork<S, E>> _eventQueue = Queue<_QueuedWork<S, E>>();
  final Queue<State<S, E>> _completionQueue = Queue<State<S, E>>();
  final Set<State<S, E>> _queuedCompletions = {};
  final Set<EventData<E>> _pendingDeferredReleases = {};
  Map<JunctionState<S, E>, List<EventHandler<S, E>>>? _pendingJunctionChains;
  Map<EntryPointState<S, E>, EventHandler<S, E>>? _pendingEntryBranches;
  Map<ExitPointState<S, E>, EventHandler<S, E>>? _pendingExitBranches;
  StreamController<Machine<S, E>>? _settling;
  bool _hasStaticPseudostates = false;
  bool _inResolvedTransition = false;
  bool _hasSynchronizingExitPoints = false;

  /// Enqueues [state] for completion evaluation at the end of the current RTC
  /// step with deduplication.
  void _enqueueCompletion(State<S, E> state) {
    if (!isRunning) return;
    if (_queuedCompletions.add(state)) {
      _completionQueue.add(state);
    }
  }

  /// Enqueues an asynchronous completion (e.g. from `doActivity`) and starts
  /// the event loop if the machine is currently idle.
  void _scheduleAsyncCompletion(State<S, E> state) {
    if (!isRunning) return;
    _enqueueCompletion(state);
    if (_handlingEvent) return;
    _handlingEvent = true;
    Future.doWhile(_processEventLoop);
  }

  /// Enqueues a relative timer (`after`) firing onto the FIFO event queue and
  /// starts the event loop if the machine is currently idle.
  void _scheduleTimerWork(State<S, E> state, void Function() callback) {
    if (!isRunning) return;
    _eventQueue.add(_TimerWork<S, E>(state, callback));
    if (_handlingEvent) return;
    _handlingEvent = true;
    Future.doWhile(_processEventLoop);
  }

  /// Drains pending completion events iteratively ahead of external events.
  void _drainCompletionQueue() {
    while (isRunning && _completionQueue.isNotEmpty) {
      final state = _completionQueue.removeFirst();
      _queuedCompletions.remove(state);
      state._checkCompletion();
    }
  }

  /// Drains pending async completion events, routing errors to
  /// [MachineObserver.onAsyncError] without escaping `Future.doWhile`.
  void _drainAsyncCompletions() {
    try {
      while (isRunning && _completionQueue.isNotEmpty) {
        final state = _completionQueue.removeFirst();
        _queuedCompletions.remove(state);
        try {
          state._checkCompletion();
        } catch (error, stackTrace) {
          observer.onAsyncError(state, error, stackTrace);
        }
      }
    } finally {
      _flushPendingDeferredReplays();
    }
  }

  /// A broadcast stream that emits this machine whenever startup, wake-up, or
  /// the event queue finishes processing and the machine settles.
  ///
  /// The stream closes once the machine is stopped or terminated and any active
  /// handler finishes.
  Stream<Machine<S, E>> get onSettled {
    // Only return an empty stream after a stopped machine has finished
    // unwinding; while _handlingEvent is true, allocate _settling so callbacks
    // like onTerminated or onMachineStopped can await settled cleanly.
    if (_settling == null && _lifecycle == .stopped && !_handlingEvent) {
      return const Stream.empty();
    }
    return (_settling ??= StreamController<Machine<S, E>>.broadcast()).stream;
  }

  /// A future that completes when all queued events are processed.
  ///
  /// Resolves immediately when no handler is active and the machine is idle or
  /// has been stopped or terminated.
  Future<void> get settled =>
      (!_handlingEvent &&
          ((_eventQueue.isEmpty && _completionQueue.isEmpty) ||
              _lifecycle == .stopped))
      ? Future.value()
      : onSettled.first;

  /// Returns a serializer for this machine.
  Serializer<S, E> get serializer => Serializer<S, E>();

  /// Deduplicates and sorts deferred events released during the current RTC
  /// step by arrival ID, then prepends them once to the front of
  /// [_eventQueue] in FIFO order.
  void _flushPendingDeferredReplays() {
    if (_pendingDeferredReleases.isEmpty) return;
    if (!isRunning) {
      _pendingDeferredReleases.clear();
      return;
    }
    final ordered = [
      for (final deferral in _pendingDeferredReleases)
        if (!deferral.handled) deferral,
    ]..sort((a, b) => a.id.compareTo(b.id));
    _pendingDeferredReleases.clear();
    for (final deferral in ordered.reversed) {
      _eventQueue.addFirst(_EventWork<S, E>.retry(deferral));
    }
  }

  /// Passes the event to the machine to handle, with optional [data].
  ///
  /// Events are recursively passed to the tree of active states for handling.
  /// If any child handles an event, the message processing for that event is
  /// done. If any guard or action functions trigger further events, they will
  /// wait in a queue until the processing of the current event and any
  /// corresponding transition is completed.
  ///
  /// This method returns `true` iff there was a suitable event handler for the
  /// event (which was not guarded or the guard returned true). This method
  /// returns after the transition happened (if any). Asynchronous action
  /// functions are NOT awaited before this function returns.
  ///
  /// See [TransitionBlueprint] for more detail.
  Future<bool> handle(E event, [Object? data]) {
    if (!isRunning) {
      return Future.value(false);
    }
    observer.onEventQueued(this, event, data);
    if (!isRunning) {
      return Future.value(false);
    }

    final completer = Completer<bool>();
    _eventQueue.add(
      _EventWork<S, E>(event, data, _nextEventDataId++, completer),
    );
    if (_handlingEvent) {
      return completer.future;
    }

    _handlingEvent = true;
    Future.doWhile(_processEventLoop);
    return completer.future;
  }

  /// Runs [body] with the event lock held so re-entrant events wait until
  /// [body] finishes before being processed.
  void _runWithEventLock(void Function() body) {
    // Keep _handlingEvent true across start() and decode() so re-entrant
    // handle() calls append to _eventQueue instead of starting a nested loop.
    _handlingEvent = true;
    var threw = false;
    try {
      body();
    } catch (_) {
      threw = true;
      rethrow;
    } finally {
      if (!threw) {
        _flushPendingDeferredReplays();
      } else {
        _pendingDeferredReleases.clear();
      }
      if (!threw &&
          isRunning &&
          (_eventQueue.isNotEmpty || _completionQueue.isNotEmpty)) {
        // Hand the lock to the async loop to drain queued events and
        // completions in FIFO order.
        Future.doWhile(_processEventLoop);
      } else {
        // Halt the machine if startup or wake-up threw so it cannot limp on in
        // a half-entered state configuration.
        try {
          if (threw && isRunning) {
            _lifecycle = .stopped;
            _clearRuntimeState();
          }
        } finally {
          // Release leftover work if body() stopped the machine or threw, then
          // clear the lock and notify settled waiters.
          _drainQueueAsUnhandled();
          _handlingEvent = false;
          _notifySettled();
        }
      }
    }
  }

  Future<bool> _processEventLoop() {
    if (!isRunning || (_eventQueue.isEmpty && _completionQueue.isEmpty)) {
      return _finishEventLoop();
    }

    // Drain completion events ahead of queued external events (PSSM §8.5.9
    // completion priority), popping one external event per turn so transitions,
    // deferred replays, and re-entrant events run sequentially.
    try {
      if (_completionQueue.isNotEmpty) {
        _drainAsyncCompletions();
      } else {
        _dispatchWork(_eventQueue.removeFirst());
      }
    } catch (_) {
      // Release the event lock and drain queued futures if an observer
      // callback throws while reporting an error.
      _finishEventLoop();
      rethrow;
    }

    if (!isRunning || (_eventQueue.isEmpty && _completionQueue.isEmpty)) {
      return _finishEventLoop();
    }
    return Future.value(true);
  }

  Future<bool> _finishEventLoop() {
    // Complete remaining queued futures with false if the machine stopped
    // mid-dispatch, release the lock, then emit onSettled and close _settling
    // if stopped.
    _drainQueueAsUnhandled();
    _handlingEvent = false;
    _notifySettled();
    return Future.value(false);
  }

  void _dispatchWork(_QueuedWork<S, E> work) {
    switch (work) {
      case _EventWork<S, E>():
        _dispatchEventWork(work);
      case _TimerWork<S, E>(:final state, :final callback):
        _dispatchTimerWork(state, callback);
    }
  }

  void _dispatchTimerWork(State<S, E> state, void Function() callback) {
    try {
      callback();
      _drainCompletionQueue();
    } catch (error, stackTrace) {
      observer.onAsyncError(state, error, stackTrace);
    } finally {
      _flushPendingDeferredReplays();
    }
  }

  void _dispatchEventWork(_EventWork<S, E> work) {
    final _EventWork(:eventData, :completer) = work;

    // An event could already be handled if it was deferred by multiple
    // regions and replayed later. We can only "handle" the event once.
    if (eventData.handled) return;

    try {
      observer.onEventHandling(this, eventData.event, eventData.data);
      if (!isRunning) {
        completer?.complete(false);
        return;
      }
      final (status, deferrals) = _root._handle(eventData);
      _drainCompletionQueue();
      if (completer != null) {
        completer.complete(
          status == .handled || (status == .deferred && deferrals != null),
        );
      }
    } catch (error, stackTrace) {
      try {
        observer.onEventError(
          this,
          eventData.event,
          eventData.data,
          error,
          stackTrace,
        );
      } finally {
        if (completer != null && !completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      }
    } finally {
      _flushPendingDeferredReplays();
    }
  }

  /// Returns a string that represents all of the active states of the machine.
  String get stateString => _root.stateString;

  void _runObserved(void Function() notify) {
    _observerDepth++;
    try {
      notify();
    } finally {
      _observerDepth--;
    }
  }

  // Zero-release-cost debug guards around mid-transition observer callbacks:
  // in release builds Dart strips assert(), proves tracked == false, and
  // eliminates the _runObserved closure branch.
  void _notifyStateEnter(HsmState<S, E> state) {
    var tracked = false;
    assert(() {
      tracked = true;
      return true;
    }());
    if (!tracked) {
      observer.onStateEnter(state);
      return;
    }
    _runObserved(() => observer.onStateEnter(state));
  }

  void _notifyStateExit(HsmState<S, E> state) {
    var tracked = false;
    assert(() {
      tracked = true;
      return true;
    }());
    if (!tracked) {
      observer.onStateExit(state);
      return;
    }
    _runObserved(() => observer.onStateExit(state));
  }

  void _notifyTransition(
    HsmState<S, E> source,
    HsmState<S, E> target,
    E? event,
    Object? data,
    TransitionKind kind,
  ) {
    var tracked = false;
    assert(() {
      tracked = true;
      return true;
    }());
    if (!tracked) {
      observer.onTransition(source, target, event, data, kind);
      return;
    }
    _runObserved(
      () => observer.onTransition(source, target, event, data, kind),
    );
  }

  void _notifyInternalTransition(HsmState<S, E> state, E? event, Object? data) {
    var tracked = false;
    assert(() {
      tracked = true;
      return true;
    }());
    if (!tracked) {
      observer.onInternalTransition(state, event, data);
      return;
    }
    _runObserved(() => observer.onInternalTransition(state, event, data));
  }

  void _notifyEventHandled(HsmState<S, E> state, E event, Object? data) {
    var tracked = false;
    assert(() {
      tracked = true;
      return true;
    }());
    if (!tracked) {
      observer.onEventHandled(state, event, data);
      return;
    }
    _runObserved(() => observer.onEventHandled(state, event, data));
  }

  @override
  String toString() => 'Machine($name)';
}

/// Work item queued on the machine's FIFO event loop.
sealed class _QueuedWork<S, E> {
  const _QueuedWork();
}

/// External or replayed deferred event queued for dispatch.
final class _EventWork<S, E> extends _QueuedWork<S, E> {
  final EventData<E> eventData;
  final Completer<bool>? completer;

  _EventWork(E event, Object? data, int id, Completer<bool> this.completer)
    : eventData = EventData<E>(event, data, id);

  _EventWork.retry(this.eventData) : completer = null;

  @override
  String toString() => '$eventData';
}

/// Expired relative timer (`after`) queued for FIFO RTC dispatch.
final class _TimerWork<S, E> extends _QueuedWork<S, E> {
  final State<S, E> state;
  final void Function() callback;

  const _TimerWork(this.state, this.callback);

  @override
  String toString() => 'TimerWork(${state.id})';
}

/// Unique object representing event data passed during event handling.
///
/// If an event is deferred - this object is held on to and potentially later
/// replayed. A copy should never be made of this.
final class EventData<E> {
  /// Unique ID for this object, tracked at the [Machine] level.
  final int id;

  /// The event that triggered this data.
  final E event;

  /// The data associated with the event.
  final Object? data;

  bool _handled = false;

  /// Whether this event has been handled by a state.
  bool get handled => _handled;
  set handled(bool value) {
    if (value) _handled = value;
  }

  /// Creates a new [EventData] with the specified event and data.
  EventData(this.event, this.data, this.id);

  @override
  String toString() =>
      '[$id]{event: $event, data: $data${handled ? ', handled' : ''}}';
}
