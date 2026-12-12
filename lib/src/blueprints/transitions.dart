part of '../machine.dart';

/// Defines a transition to a target state.
final class TransitionBlueprint<S, E> {
  /// An optional unique identifier of the destination state.
  ///
  /// If this is null, the transition is considered "internal"
  final S? target;

  /// An optional guard function that must return true for the transition to be taken.
  final GuardFunction<E?, Object?>? guard;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Defines a transition to a target state.
  TransitionBlueprint({
    this.target,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Defines a transition to a target state.
  TransitionBlueprint.to({
    S? target,
    GuardFunction<E?, Object?>? guard,
    ActionFunction<E?, Object?>? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );

  /// Defines multiple transitions to a target state.
  factory TransitionBlueprint.any(List<TransitionBlueprint<S, E>> targets) =
      _MultiTransitionBlueprint;

  /// The individual transitions represented by this blueprint.
  ///
  /// For a single transition, yields this blueprint. For a blueprint created
  /// with [TransitionBlueprint.any], returns all flattened leaf branches in
  /// declaration order.
  Iterable<TransitionBlueprint<S, E>> get transitions =>
      List.unmodifiable([this]);
}

final class _MultiTransitionBlueprint<S, E> extends TransitionBlueprint<S, E> {
  final List<TransitionBlueprint<S, E>> _transitions;
  _MultiTransitionBlueprint(List<TransitionBlueprint<S, E>> transitions)
    : _transitions = List.unmodifiable([
        // Eagerly flatten nested TransitionBlueprint.any groups in declaration
        // order so reads are O(1) and immune to caller list mutations.
        for (final transition in transitions) ...transition.transitions,
      ]);

  @override
  Iterable<TransitionBlueprint<S, E>> get transitions => _transitions;
}

/// Specialized transition for choice states (no guard).
final class DefaultTransitionBlueprint<S, E> {
  /// The unique identifier of the destination state.
  final S target;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Specialized transition for choice states (no guard).
  DefaultTransitionBlueprint({
    required this.target,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Specialized transition for choice states (no guard).
  ///
  /// Shorthand for defining a default choice transition.
  DefaultTransitionBlueprint.to({
    required S target,
    ActionFunction<E?, Object?>? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(target: target, action: action, kind: kind, history: history);
}

/// Specialized transition for fork states.
final class ForkTransitionBlueprint<S, E> {
  /// The unique identifier of the destination state.
  final S target;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Specialized transition for fork states.
  ForkTransitionBlueprint({
    required this.target,
    this.action,
    this.history = .none,
  });

  /// Specialized transition for fork states.
  ///
  /// Shorthand for defining a fork transition.
  ForkTransitionBlueprint.to({
    required S target,
    ActionFunction<E?, Object?>? action,
    HistoryType history = .none,
  }) : this(target: target, action: action, history: history);
}

/// Defines a completion transition (no event).
///
/// A Completion Event is an internal control signal, not an external
/// data carrier. It signifies solely that "all Behaviors associated with
/// the source State... have completed execution". They execute with dispatching
/// priority. UML 14.2.3.8.3
final class CompletionBlueprint<S, E> {
  /// Optional unique identifier of the destination state.
  ///
  /// If this is not provided, the state is considered "at rest"
  final S? target;

  /// An optional guard function that must return true for the transition to be taken.
  final bool Function()? guard;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Defines a completion transition (no event).
  ///
  /// A Completion Event is an internal control signal, not an external
  /// data carrier. It signifies solely that "all Behaviors associated with
  /// the source State... have completed execution". They execute with dispatching
  /// priority. UML 14.2.3.8.3
  CompletionBlueprint({
    this.target,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Defines a completion transition (no event).
  ///
  /// A Completion Event is an internal control signal, not an external
  /// data carrier. It signifies solely that "all Behaviors associated with
  /// the source State... have completed execution". They execute with dispatching
  /// priority. UML 14.2.3.8.3
  ///
  /// Shorthand for defining a completion transition.
  CompletionBlueprint.to({
    S? target,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );
}

/// Specialized fallback completion transition (no guard, required target).
///
/// Used for [JoinBlueprint.defaultTransition] so `[else]` branches cannot
/// declare a guard or omit a target.
final class DefaultCompletionBlueprint<S, E> {
  /// The unique identifier of the destination state.
  final S target;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Creates a default completion transition to [target].
  const DefaultCompletionBlueprint({
    required this.target,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a default completion transition to [target].
  const DefaultCompletionBlueprint.to({
    required this.target,
    this.action,
    this.kind = .local,
    this.history = .none,
  });
}

/// Defines a relative time-triggered transition (`after`) on a state.
///
/// Timers start after the owning state completes `entry` and are cancelled
/// synchronously before `exit` or when the machine stops or terminates.
/// Multiple [AfterBlueprint] entries with the same [duration] share one timer
/// and evaluate guards in declaration order.
final class AfterBlueprint<S, E> {
  /// Relative delay after entering the owning state before firing.
  final Duration duration;

  /// Optional unique identifier of the destination state.
  ///
  /// When `null`, this transition is internal and leaves the state's active
  /// timers and `doActivity` running.
  final S? target;

  /// Optional guard evaluated when the timer expires.
  final bool Function()? guard;

  /// Optional effect executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Creates a relative time-triggered transition.
  const AfterBlueprint({
    required this.duration,
    this.target,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a relative time-triggered transition.
  const AfterBlueprint.to({
    required this.duration,
    this.target,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });
}

/// Convenience extension on [Duration] for concise [AfterBlueprint] creation.
extension AfterDurationExtension on Duration {
  /// Creates an [AfterBlueprint] that fires after this duration elapses.
  AfterBlueprint<S, E> to<S, E>({
    S? target,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) => AfterBlueprint<S, E>.to(
    duration: this,
    target: target,
    guard: guard,
    action: action,
    kind: kind,
    history: history,
  );
}

/// Defines the default transition taken when a composite state is entered via
/// shallow or deep history before any prior child history is recorded (or
/// after a [FinalBlueprint] clears history).
final class HistoryDefaultBlueprint<S, E> {
  /// Unique identifier of the descendant state to enter by default.
  final S target;

  /// Optional effect behavior executed when this default history transition is
  /// taken.
  final StateFunction? action;

  /// Creates a default history transition to [target].
  const HistoryDefaultBlueprint({required this.target, this.action});

  /// Shorthand for defining a default history transition to [target].
  const HistoryDefaultBlueprint.to({required this.target, this.action});
}

/// Extension to provide [copyWith] for [TransitionBlueprint].
extension TransitionBlueprintX<S, E> on TransitionBlueprint<S, E> {
  /// Creates a copy of this [TransitionBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  TransitionBlueprint<S, E> copyWith({
    ({S? to})? target,
    ({GuardFunction<E?, Object?>? to})? guard,
    ({ActionFunction<E?, Object?>? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    if (this is _MultiTransitionBlueprint<S, E>) {
      throw UnsupportedError(
        'Cannot call copyWith() on a TransitionBlueprint.any() '
        'multi-transition; update individual branches instead.',
      );
    }
    return TransitionBlueprint(
      target: target != null ? target.to : this.target,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [DefaultTransitionBlueprint].
extension DefaultTransitionBlueprintX<S, E>
    on DefaultTransitionBlueprint<S, E> {
  /// Creates a copy of this [DefaultTransitionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  DefaultTransitionBlueprint<S, E> copyWith({
    S? target,
    ({ActionFunction<E?, Object?>? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return DefaultTransitionBlueprint(
      target: target ?? this.target,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [ForkTransitionBlueprint].
extension ForkTransitionBlueprintX<S, E> on ForkTransitionBlueprint<S, E> {
  /// Creates a copy of this [ForkTransitionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  ForkTransitionBlueprint<S, E> copyWith({
    S? target,
    ({ActionFunction<E?, Object?>? to})? action,
    HistoryType? history,
  }) {
    return ForkTransitionBlueprint(
      target: target ?? this.target,
      action: action != null ? action.to : this.action,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [CompletionBlueprint].
extension CompletionBlueprintX<S, E> on CompletionBlueprint<S, E> {
  /// Creates a copy of this [CompletionBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  CompletionBlueprint<S, E> copyWith({
    ({S? to})? target,
    ({bool Function()? to})? guard,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return CompletionBlueprint(
      target: target != null ? target.to : this.target,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [DefaultCompletionBlueprint].
extension DefaultCompletionBlueprintX<S, E>
    on DefaultCompletionBlueprint<S, E> {
  /// Creates a copy of this [DefaultCompletionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  DefaultCompletionBlueprint<S, E> copyWith({
    S? target,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return DefaultCompletionBlueprint(
      target: target ?? this.target,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [AfterBlueprint].
extension AfterBlueprintX<S, E> on AfterBlueprint<S, E> {
  /// Creates a copy of this [AfterBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  AfterBlueprint<S, E> copyWith({
    Duration? duration,
    ({S? to})? target,
    ({bool Function()? to})? guard,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return AfterBlueprint(
      duration: duration ?? this.duration,
      target: target != null ? target.to : this.target,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [HistoryDefaultBlueprint].
extension HistoryDefaultBlueprintX<S, E> on HistoryDefaultBlueprint<S, E> {
  /// Creates a copy of this [HistoryDefaultBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  HistoryDefaultBlueprint<S, E> copyWith({
    S? target,
    ({StateFunction? to})? action,
  }) {
    return HistoryDefaultBlueprint(
      target: target ?? this.target,
      action: action != null ? action.to : this.action,
    );
  }
}
