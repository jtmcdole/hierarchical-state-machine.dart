part of '../machine.dart';

/// Standard transition blueprint accepting any [Enum] for entry and exit ports.
///
/// For dot-shorthand port names (such as `.warm` or `.abort`) and compile-time
/// port type checking, use [PortTransitionBlueprint] via
/// [PortMachineBlueprint].
typedef TransitionBlueprint<S, E> = PortTransitionBlueprint<S, E, Enum, Enum>;

/// Standard default transition blueprint accepting any [Enum] for entry and
/// exit ports.
typedef DefaultTransitionBlueprint<S, E> =
    PortDefaultTransitionBlueprint<S, E, Enum, Enum>;

/// Standard fork transition blueprint accepting any [Enum] for entry ports.
typedef ForkTransitionBlueprint<S, E> = PortForkTransitionBlueprint<S, E, Enum>;

/// Standard border-point transition blueprint accepting any [Enum] for entry
/// and exit ports.
typedef BorderTransitionBlueprint<S, E> =
    PortBorderTransitionBlueprint<S, E, Enum, Enum>;

/// Standard completion transition blueprint accepting any [Enum] for entry and
/// exit ports.
typedef CompletionBlueprint<S> = PortCompletionBlueprint<S, Enum, Enum>;

/// Standard default completion transition blueprint accepting any [Enum] for
/// entry and exit ports.
typedef DefaultCompletionBlueprint<S> =
    PortDefaultCompletionBlueprint<S, Enum, Enum>;

/// Standard `after` transition blueprint accepting any [Enum] for entry and
/// exit ports.
typedef AfterBlueprint<S> = PortAfterBlueprint<S, Enum, Enum>;

/// Standard history default blueprint accepting any [Enum] for entry ports.
typedef HistoryDefaultBlueprint<S> = PortHistoryDefaultBlueprint<S, Enum>;

/// Defines a transition to a target state or typed border point.
final class PortTransitionBlueprint<S, E, Ent extends Enum, Ext extends Enum> {
  /// An optional unique identifier of the destination state.
  ///
  /// When [entry] is set, [target] identifies the composite or parallel state
  /// owning that entry point. If [target], [entry], and [exit] are all `null`,
  /// the transition is considered "internal".
  final S? target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional named exit point port declared on an enclosing composite or
  /// parallel state (resolved to the nearest ancestor declaring [exit], or to
  /// [owner] if specified).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// An optional guard function that must return true for the transition to be
  /// taken.
  final GuardFunction<E?, Object?>? guard;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering the [target].
  final HistoryType history;

  /// Defines a transition to a target state or border point.
  const PortTransitionBlueprint({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Defines a transition to a target state or border point.
  const PortTransitionBlueprint.to({
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    GuardFunction<E?, Object?>? guard,
    ActionFunction<E?, Object?>? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );

  /// Defines multiple transitions to a target state.
  factory PortTransitionBlueprint.any(
    List<PortTransitionBlueprint<S, E, Ent, Ext>> targets,
  ) = _MultiTransitionBlueprint<S, E, Ent, Ext>;

  /// The individual transitions represented by this blueprint.
  ///
  /// For a single transition, yields this blueprint. For a blueprint created
  /// with [PortTransitionBlueprint.any], returns all flattened leaf branches
  /// in declaration order.
  Iterable<PortTransitionBlueprint<S, E, Ent, Ext>> get transitions =>
      List.unmodifiable([this]);
}

final class _MultiTransitionBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortTransitionBlueprint<S, E, Ent, Ext> {
  final List<PortTransitionBlueprint<S, E, Ent, Ext>> _transitions;
  _MultiTransitionBlueprint(
    List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions,
  ) : _transitions = List.unmodifiable([
        // Eagerly flatten nested PortTransitionBlueprint.any groups in
        // declaration order so reads are O(1) and immune to caller mutations.
        for (final transition in transitions) ...transition.transitions,
      ]);

  @override
  Iterable<PortTransitionBlueprint<S, E, Ent, Ext>> get transitions =>
      _transitions;
}

/// Specialized fallback (`[else]`) transition for choice and junction states
/// (no guard).
///
/// Provide either [target] (optionally with [entry]) or [exit] (optionally
/// with an explicit ancestor [owner]).
final class PortDefaultTransitionBlueprint<
  S,
  E,
  Ent extends Enum,
  Ext extends Enum
> {
  /// The unique identifier of the destination state, or `null` when targeting
  /// an enclosing [exit] point.
  final S? target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional named exit point port declared on an enclosing composite or
  /// parallel state (resolved to the nearest ancestor declaring [exit], or to
  /// [owner] if specified).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Creates a fallback transition for choice or junction states.
  const PortDefaultTransitionBlueprint({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a fallback choice or junction transition.
  const PortDefaultTransitionBlueprint.to({
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    ActionFunction<E?, Object?>? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         action: action,
         kind: kind,
         history: history,
       );
}

/// Specialized transition for fork states.
final class PortForkTransitionBlueprint<S, E, Ent extends Enum> {
  /// The unique identifier of the destination state.
  final S target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// An optional effect behavior executed when this transition is taken.
  final ActionFunction<E?, Object?>? action;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Specialized transition for fork states.
  const PortForkTransitionBlueprint({
    required this.target,
    this.entry,
    this.action,
    this.history = .none,
  });

  /// Shorthand for defining a fork transition.
  const PortForkTransitionBlueprint.to({
    required S target,
    Ent? entry,
    ActionFunction<E?, Object?>? action,
    HistoryType history = .none,
  }) : this(target: target, entry: entry, action: action, history: history);
}

/// Defines an outgoing transition (or static multi-branch routing, or default
/// entry) from a PSSM `EntryPoint` or `ExitPoint` border pseudostate.
///
/// Outgoing transitions from border points never specify an event trigger; they
/// carry only optional [guard], [action], [kind], and [history] properties.
///
/// - Use [PortBorderTransitionBlueprint.to] for a single outgoing branch.
/// - Use [PortBorderTransitionBlueprint.any] for multiple static branches
///   (static conditional selection on a non-orthogonal composite state, or
///   concurrent orthogonal region fan-out on a [PortParallelBlueprint]
///   `entryPoints` entry).
/// - Use [PortBorderTransitionBlueprint.defaultEntry] on an `EntryPoint` with
///   no outgoing transitions to perform default entry on the owning state
///   (PSSM `Entry 002-A` / `Entry 002-D`).
final class PortBorderTransitionBlueprint<
  S,
  E,
  Ent extends Enum,
  Ext extends Enum
> {
  /// Optional unique identifier of the destination state (or the owning state
  /// of a chained [entry] point).
  final S? target;

  /// Optional named entry point port declared on [target] for nested border
  /// chaining.
  final Ent? entry;

  /// Optional named exit point port declared on the same composite owner (for
  /// `EntryPoint` pass-through) or on an enclosing ancestor (for nested exit
  /// chaining).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// Optional static guard evaluated before the source state exits.
  final GuardFunction<E?, Object?>? guard;

  /// Optional effect behavior executed when traversing this outgoing segment.
  final ActionFunction<E?, Object?>? action;

  /// Optional transition kind override for `ExitPoint` outgoing branches.
  ///
  /// When omitted (`null`), `ExitPoint` branches default to
  /// [TransitionKind.external]. `EntryPoint` outgoing branches always
  /// penetrate locally into their owning state (UML 2.5.1 §14.2.4.9) and
  /// reject [TransitionKind.external] at compile time.
  final TransitionKind? kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Whether this entry point performs default entry on its owning state
  /// without explicit outgoing branches (PSSM `Entry 002-A` / `Entry 002-D`).
  final bool isDefaultEntry;

  /// Creates a single outgoing transition from a border point.
  const PortBorderTransitionBlueprint({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.guard,
    this.action,
    this.kind,
    this.history = .none,
  }) : isDefaultEntry = false;

  /// Shorthand for defining a single outgoing transition from a border point.
  const PortBorderTransitionBlueprint.to({
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    GuardFunction<E?, Object?>? guard,
    ActionFunction<E?, Object?>? action,
    TransitionKind? kind,
    HistoryType history = .none,
  }) : this(
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );

  /// Defines a zero-outgoing `EntryPoint` that enters its owning state and
  /// performs default entry (PSSM §8.5.7.2 Step 2 / `Entry 002-A`,
  /// `Entry 002-D`).
  const PortBorderTransitionBlueprint.defaultEntry()
    : target = null,
      entry = null,
      exit = null,
      owner = null,
      guard = null,
      action = null,
      kind = null,
      history = .none,
      isDefaultEntry = true;

  /// Defines multiple static outgoing branches from a border point.
  ///
  /// On a non-orthogonal composite state, branches are evaluated statically in
  /// declaration order. On a [PortParallelBlueprint] `entryPoints` entry,
  /// branches fan out concurrently to distinct orthogonal regions.
  factory PortBorderTransitionBlueprint.any(
    List<PortBorderTransitionBlueprint<S, E, Ent, Ext>> branches,
  ) = _MultiBorderTransitionBlueprint<S, E, Ent, Ext>;

  /// The flattened leaf outgoing branches in declaration order.
  ///
  /// Returns an empty iterable when [isDefaultEntry] is `true`.
  Iterable<PortBorderTransitionBlueprint<S, E, Ent, Ext>> get branches =>
      isDefaultEntry ? const [] : List.unmodifiable([this]);
}

final class _MultiBorderTransitionBlueprint<
  S,
  E,
  Ent extends Enum,
  Ext extends Enum
>
    extends PortBorderTransitionBlueprint<S, E, Ent, Ext> {
  final List<PortBorderTransitionBlueprint<S, E, Ent, Ext>> _branches;

  _MultiBorderTransitionBlueprint(
    List<PortBorderTransitionBlueprint<S, E, Ent, Ext>> branches,
  ) : _branches = List.unmodifiable([
        for (final branch in branches)
          if (branch.isDefaultEntry) branch else ...branch.branches,
      ]);

  @override
  Iterable<PortBorderTransitionBlueprint<S, E, Ent, Ext>> get branches =>
      _branches;
}

/// Defines a completion transition (no event).
///
/// A Completion Event is an internal control signal, not an external
/// data carrier. It signifies solely that "all Behaviors associated with
/// the source State... have completed execution". They execute with dispatching
/// priority. UML 14.2.3.8.3
final class PortCompletionBlueprint<S, Ent extends Enum, Ext extends Enum> {
  /// Optional unique identifier of the destination state.
  ///
  /// If [target], [entry], and [exit] are all `null`, the state is considered
  /// "at rest" (internal completion transition).
  final S? target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional named exit point port declared on an enclosing composite or
  /// parallel state (resolved to the nearest ancestor declaring [exit], or to
  /// [owner] if specified).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// An optional guard function that must return true for the transition to be
  /// taken.
  final bool Function()? guard;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Defines a completion transition (no event).
  const PortCompletionBlueprint({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a completion transition.
  const PortCompletionBlueprint.to({
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );
}

/// Specialized fallback completion transition (no guard).
///
/// Used for [PortJoinBlueprint.defaultTransition] so `[else]` branches cannot
/// declare a guard. Provide either [target] (optionally with [entry]) or [exit]
/// (optionally with an explicit ancestor [owner]).
final class PortDefaultCompletionBlueprint<
  S,
  Ent extends Enum,
  Ext extends Enum
> {
  /// The unique identifier of the destination state, or `null` when targeting
  /// an enclosing [exit] point.
  final S? target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional named exit point port declared on an enclosing composite or
  /// parallel state (resolved to the nearest ancestor declaring [exit], or to
  /// [owner] if specified).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// An optional effect behavior executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Creates a default completion transition.
  const PortDefaultCompletionBlueprint({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a default completion transition.
  const PortDefaultCompletionBlueprint.to({
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         action: action,
         kind: kind,
         history: history,
       );
}

/// Defines a relative time-triggered transition (`after`) on a state.
///
/// Timers start after the owning state completes `entry` and are cancelled
/// synchronously before `exit` or when the machine stops or terminates.
/// Multiple [PortAfterBlueprint] entries with the same [duration] share one
/// timer and evaluate guards in declaration order.
final class PortAfterBlueprint<S, Ent extends Enum, Ext extends Enum> {
  /// Relative delay after entering the owning state before firing.
  final Duration duration;

  /// Optional unique identifier of the destination state.
  ///
  /// When [target], [entry], and [exit] are all `null`, this transition is
  /// internal and leaves the state's active timers and `doActivity` running.
  final S? target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional named exit point port declared on an enclosing composite or
  /// parallel state (resolved to the nearest ancestor declaring [exit], or to
  /// [owner] if specified).
  final Ext? exit;

  /// Optional explicit enclosing ancestor state owning [exit].
  final S? owner;

  /// Optional guard evaluated when the timer expires.
  final bool Function()? guard;

  /// Optional effect executed when this transition is taken.
  final void Function()? action;

  /// Whether the transition is local or external.
  final TransitionKind kind;

  /// The history restoration strategy to use when entering [target].
  final HistoryType history;

  /// Creates a relative time-triggered transition.
  const PortAfterBlueprint({
    required this.duration,
    this.target,
    this.entry,
    this.exit,
    this.owner,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Shorthand for defining a relative time-triggered transition.
  const PortAfterBlueprint.to({
    required Duration duration,
    S? target,
    Ent? entry,
    Ext? exit,
    S? owner,
    bool Function()? guard,
    void Function()? action,
    TransitionKind kind = .local,
    HistoryType history = .none,
  }) : this(
         duration: duration,
         target: target,
         entry: entry,
         exit: exit,
         owner: owner,
         guard: guard,
         action: action,
         kind: kind,
         history: history,
       );
}

/// Defines the default transition taken when a composite state is entered via
/// shallow or deep history before any prior child history is recorded (or
/// after a [PortFinalBlueprint] clears history).
final class PortHistoryDefaultBlueprint<S, Ent extends Enum> {
  /// Unique identifier of the descendant state to enter by default.
  final S target;

  /// Optional named entry point port declared on [target].
  final Ent? entry;

  /// Optional effect behavior executed when this default history transition is
  /// taken.
  final StateFunction? action;

  /// Creates a default history transition to [target].
  const PortHistoryDefaultBlueprint({
    required this.target,
    this.entry,
    this.action,
  });

  /// Shorthand for defining a default history transition to [target].
  const PortHistoryDefaultBlueprint.to({
    required S target,
    Ent? entry,
    StateFunction? action,
  }) : this(target: target, entry: entry, action: action);
}

/// Extension to provide [copyWith] for [PortTransitionBlueprint].
extension TransitionBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortTransitionBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortTransitionBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortTransitionBlueprint<S, E, Ent, Ext> copyWith({
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({GuardFunction<E?, Object?>? to})? guard,
    ({ActionFunction<E?, Object?>? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    if (this is _MultiTransitionBlueprint<S, E, Ent, Ext>) {
      throw UnsupportedError(
        'Cannot call copyWith() on a TransitionBlueprint.any() '
        'multi-transition; update individual branches instead.',
      );
    }
    return PortTransitionBlueprint<S, E, Ent, Ext>(
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortBorderTransitionBlueprint].
extension BorderTransitionBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortBorderTransitionBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortBorderTransitionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortBorderTransitionBlueprint<S, E, Ent, Ext> copyWith({
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({GuardFunction<E?, Object?>? to})? guard,
    ({ActionFunction<E?, Object?>? to})? action,
    ({TransitionKind? to})? kind,
    HistoryType? history,
  }) {
    if (this is _MultiBorderTransitionBlueprint<S, E, Ent, Ext>) {
      throw UnsupportedError(
        'Cannot call copyWith() on a BorderTransitionBlueprint.any() '
        'multi-branch transition; update individual branches instead.',
      );
    }
    if (isDefaultEntry) {
      throw UnsupportedError(
        'Cannot call copyWith() on a BorderTransitionBlueprint.defaultEntry() '
        'entry point; replace it with BorderTransitionBlueprint.to() instead.',
      );
    }
    return PortBorderTransitionBlueprint<S, E, Ent, Ext>(
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind != null ? kind.to : this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortDefaultTransitionBlueprint].
extension DefaultTransitionBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortDefaultTransitionBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortDefaultTransitionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortDefaultTransitionBlueprint<S, E, Ent, Ext> copyWith({
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({ActionFunction<E?, Object?>? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return PortDefaultTransitionBlueprint<S, E, Ent, Ext>(
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortForkTransitionBlueprint].
extension ForkTransitionBlueprintX<S, E, Ent extends Enum>
    on PortForkTransitionBlueprint<S, E, Ent> {
  /// Creates a copy of this [PortForkTransitionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortForkTransitionBlueprint<S, E, Ent> copyWith({
    S? target,
    ({Ent? to})? entry,
    ({ActionFunction<E?, Object?>? to})? action,
    HistoryType? history,
  }) {
    return PortForkTransitionBlueprint<S, E, Ent>(
      target: target ?? this.target,
      entry: entry != null ? entry.to : this.entry,
      action: action != null ? action.to : this.action,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortCompletionBlueprint].
extension CompletionBlueprintX<S, Ent extends Enum, Ext extends Enum>
    on PortCompletionBlueprint<S, Ent, Ext> {
  /// Creates a copy of this [PortCompletionBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortCompletionBlueprint<S, Ent, Ext> copyWith({
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({bool Function()? to})? guard,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return PortCompletionBlueprint<S, Ent, Ext>(
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortDefaultCompletionBlueprint].
extension DefaultCompletionBlueprintX<S, Ent extends Enum, Ext extends Enum>
    on PortDefaultCompletionBlueprint<S, Ent, Ext> {
  /// Creates a copy of this [PortDefaultCompletionBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortDefaultCompletionBlueprint<S, Ent, Ext> copyWith({
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return PortDefaultCompletionBlueprint<S, Ent, Ext>(
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortAfterBlueprint].
extension AfterBlueprintX<S, Ent extends Enum, Ext extends Enum>
    on PortAfterBlueprint<S, Ent, Ext> {
  /// Creates a copy of this [PortAfterBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortAfterBlueprint<S, Ent, Ext> copyWith({
    Duration? duration,
    ({S? to})? target,
    ({Ent? to})? entry,
    ({Ext? to})? exit,
    ({S? to})? owner,
    ({bool Function()? to})? guard,
    ({void Function()? to})? action,
    TransitionKind? kind,
    HistoryType? history,
  }) {
    return PortAfterBlueprint<S, Ent, Ext>(
      duration: duration ?? this.duration,
      target: target != null ? target.to : this.target,
      entry: entry != null ? entry.to : this.entry,
      exit: exit != null ? exit.to : this.exit,
      owner: owner != null ? owner.to : this.owner,
      guard: guard != null ? guard.to : this.guard,
      action: action != null ? action.to : this.action,
      kind: kind ?? this.kind,
      history: history ?? this.history,
    );
  }
}

/// Extension to provide [copyWith] for [PortHistoryDefaultBlueprint].
extension HistoryDefaultBlueprintX<S, Ent extends Enum>
    on PortHistoryDefaultBlueprint<S, Ent> {
  /// Creates a copy of this [PortHistoryDefaultBlueprint] with the specified
  /// fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  PortHistoryDefaultBlueprint<S, Ent> copyWith({
    S? target,
    ({Ent? to})? entry,
    ({StateFunction? to})? action,
  }) {
    return PortHistoryDefaultBlueprint<S, Ent>(
      target: target ?? this.target,
      entry: entry != null ? entry.to : this.entry,
      action: action != null ? action.to : this.action,
    );
  }
}
