part of 'machine.dart';

/// Defines the type of history restoration to apply during a transition.
enum HistoryType {
  /// No history restoration.
  none,

  /// Restore the last active direct child state.
  shallow,

  /// Restore the last active active leaf state (recursively).
  deep,
}

/// Represents the result of an event handling attempt.
enum HandledStatus {
  /// The event was not handled by the state or its descendants.
  unhandled,

  /// The event was handled (either by a transition or an internal action).
  handled,

  /// The event was deferred by the state.
  deferred,
}

/// Defines whether a transition is local or external.
enum TransitionKind {
  /// Implies that the Transition exits its source Vertex.
  external,

  /// Implies that the Transition does not exit its containing State.
  /// The target Vertex must be different from its source Vertex.
  /// This is the default kind.
  local,
}

/// Handler associated with a state's event table.
///
/// Handlers are compiled from [TransitionBlueprint] definitions and can trigger
/// a transition to [target], guard execution with [guard], or run as an
/// internal transition when [target] is `null`. When a state has multiple
/// handlers for the same event (for example via [TransitionBlueprint.any]), the
/// first handler whose [guard] returns `true` (or has no guard) is processed.
///
/// The handler can define the transition [kind] as external or local. Local
/// transitions do not generate exit() and re-entry() events on the LCA state.
/// External can be specified for UML 1.0 backwards compatibility and can be
/// useful for handling timeout situations to harness onExit/onEnter methods.
///
/// It is important to note: [action] is executed mid-transition, after the
/// state is exited up to the LCA and before enters() are called to the new
/// state. If you need to perform an operation before the machine changes,
/// do that in [guard].
///
/// Order of operations for the following state, assuming event T1 is fired and
/// s11 is the current state.
///     1) T1 delivered to s1
///     2) Guard g() is called. If it returns false, stop.
///     3) a(), b(), t(), c(), d(), e()
/// ┌──────────────────────────|s|──────────────────────────┐
/// │┌────|s1|────┐                    ┌────|s2|───────────┐│
/// ││exit:b()    │                    │entry:c()          ││
/// ││┌──|s11|──┐ │                    │-*:d()->┌──|s21|──┐││
/// │││exit:a() │ │--T1{guard:g(),     │        │entry:e()│││
/// │││         │ │      action:t()}-->│        │         │││
/// ││└─────────┘ │                    │        └─────────┘││
/// │└────────────┘                    └───────────────────┘│
/// └───────────────────────────────────────────────────────┘
final class EventHandler<S, E> {
  /// The destination state for this transition.
  final BaseState<S, E>? target;

  /// The lowest common ancestor between the source state and the target state.
  /// Pre-calculated during compilation for performance.
  BaseState<S, E>? lca;

  /// Pre-calculated at compile time for direct [State] transitions and
  /// [ExitPointState] outgoing branches: true when this transition is an
  /// upward-local region completion (`kind == .local`, `history == .none`,
  /// and `target` is a strict ancestor of the guaranteed-active source).
  bool _isUpwardLocal = false;

  /// An optional guard function that must return true for the transition to be taken.
  final GuardFunction<E?, Object?>? guard;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The type of history restoration to apply when entering the target state.
  final HistoryType history;

  /// Returns true if this handler does not trigger a transition to a new state.
  bool get isInternal => target == null;

  String? _lazy;

  /// Creates a new [EventHandler] with the specified configuration.
  EventHandler({
    this.target,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  @override
  String toString() {
    _lazy ??=
        'EventHandler${(target: isInternal ? 'internal' : target, guard: guard != null, action: action != null, kind: kind, history: history)}';
    return _lazy!;
  }
}

/// A handler for completion transitions (joins), evaluated when a region completes.
final class CompletionHandler<S, E> {
  /// The destination state for this transition.
  final BaseState<S, E>? target;

  /// The lowest common ancestor between the source state and the target state.
  /// Pre-calculated during compilation for performance.
  BaseState<S, E>? lca;

  /// An optional guard function that must return true for the transition to be taken.
  final bool Function()? guard;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The type of history restoration to apply when entering the target state.
  final HistoryType history;

  /// Creates a new [CompletionHandler] with the specified configuration.
  CompletionHandler({
    this.target,
    this.guard,
    this.action,
    this.history = .none,
    this.kind = .local,
  });
}

/// A handler for relative time-triggered transitions (`after`).
final class AfterHandler<S, E> {
  /// The delay after state entry before this handler fires.
  final Duration duration;

  /// The destination state for this transition, or `null` for an internal
  /// time-triggered transition.
  final BaseState<S, E>? target;

  /// The lowest common ancestor between source and [target], pre-calculated
  /// during compilation.
  BaseState<S, E>? lca;

  /// An optional guard function that must return true for the transition to be taken.
  final bool Function()? guard;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The type of history restoration to apply when entering [target].
  final HistoryType history;

  /// Creates a new [AfterHandler] with the specified configuration.
  AfterHandler({
    required this.duration,
    this.target,
    this.guard,
    this.action,
    this.history = .none,
    this.kind = .local,
  });
}

/// Function signature for state entrance/exit behaviors.
typedef StateFunction = void Function();

/// Function signature for cancelable ongoing state activities (`doActivity`).
typedef ActivityFunction = Future<void> Function(CancellationToken token);

/// Function signature for guard conditions.
typedef GuardFunction<E, D extends Object?> = bool Function(E event, D data);

/// Function signature for transition effect behaviors.
typedef ActionFunction<E, D extends Object?> = void Function(E event, D data);
