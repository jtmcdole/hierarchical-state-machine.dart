part of '../machine.dart';

/// Standard state blueprint base class accepting any [Enum] for entry and exit
/// ports.
///
/// For dot-shorthand port names (such as `.warm` or `.abort`) and compile-time
/// port type checking, use [PortBasicBlueprint] via [PortMachineBlueprint].
typedef BasicBlueprint<S, E> = PortBasicBlueprint<S, E, Enum, Enum>;

/// Standard composite state blueprint accepting any [Enum] for entry and exit
/// ports.
typedef CompositeBlueprint<S, E> = PortCompositeBlueprint<S, E, Enum, Enum>;

/// Standard parallel state blueprint accepting any [Enum] for entry and exit
/// ports.
typedef ParallelBlueprint<S, E> = PortParallelBlueprint<S, E, Enum, Enum>;

/// Standard choice pseudostate blueprint accepting any [Enum] for entry and
/// exit ports.
typedef ChoiceBlueprint<S, E> = PortChoiceBlueprint<S, E, Enum, Enum>;

/// Standard junction pseudostate blueprint accepting any [Enum] for entry and
/// exit ports.
typedef JunctionBlueprint<S, E> = PortJunctionBlueprint<S, E, Enum, Enum>;

/// Standard fork pseudostate blueprint accepting any [Enum] for entry ports.
typedef ForkBlueprint<S, E> = PortForkBlueprint<S, E, Enum, Enum>;

/// Standard join pseudostate blueprint accepting any [Enum] for entry and exit
/// ports.
typedef JoinBlueprint<S, E> = PortJoinBlueprint<S, E, Enum, Enum>;

/// Standard final state blueprint.
typedef FinalBlueprint<S, E> = PortFinalBlueprint<S, E, Enum, Enum>;

/// Standard terminate state blueprint.
typedef TerminateBlueprint<S, E> = PortTerminateBlueprint<S, E, Enum, Enum>;

/// Base class for all state definitions in a [PortMachineBlueprint].
sealed class PortBasicBlueprint<S, E, Ent extends Enum, Ext extends Enum> {
  /// The unique identifier for this state.
  final S id;

  /// Creates a new [PortBasicBlueprint] with the specified [id].
  const PortBasicBlueprint({required this.id});

  /// A compound state that may contain children.
  ///
  /// Composite states have one region - that is, at most one child may be active
  /// at any one time.
  ///
  /// Composite states can have handlers, completion, entry and exit behaviors,
  /// record history, and define an initial state. This is the basis of nearly
  /// all machines.
  const factory PortBasicBlueprint.composite({
    required S id,
    Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on,
    Set<E> defer,
    List<PortCompletionBlueprint<S, Ent, Ext>>? completion,
    List<PortAfterBlueprint<S, Ent, Ext>>? after,
    StateFunction? entry,
    ActivityFunction? doActivity,
    StateFunction? exit,
    List<PortBasicBlueprint<S, E, Ent, Ext>> children,
    S? initial,
    StateFunction? initialAction,
    PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault,
    PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault,
    Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints,
    Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints,
  }) = PortCompositeBlueprint<S, E, Ent, Ext>;

  /// A compound state in which each direct child forms a region.
  ///
  /// A parallel state is like a [PortCompositeBlueprint] except that all direct
  /// children are active at the same time - meaning they each have the ability
  /// to handle events.
  const factory PortBasicBlueprint.parallel({
    required S id,
    Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on,
    Set<E> defer,
    List<PortCompletionBlueprint<S, Ent, Ext>>? completion,
    List<PortAfterBlueprint<S, Ent, Ext>>? after,
    StateFunction? entry,
    ActivityFunction? doActivity,
    StateFunction? exit,
    List<PortBasicBlueprint<S, E, Ent, Ext>> children,
    Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints,
    Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints,
  }) = PortParallelBlueprint<S, E, Ent, Ext>;

  /// A pseudostate that chooses a transition based on guards.
  const factory PortBasicBlueprint.choice({
    required S id,
    required PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition,
    List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions,
  }) = PortChoiceBlueprint<S, E, Ent, Ext>;

  /// A static conditional pseudostate that chains transition segments and
  /// evaluates outgoing guards before the source state exits.
  const factory PortBasicBlueprint.junction({
    required S id,
    List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions,
    PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition,
  }) = PortJunctionBlueprint<S, E, Ent, Ext>;

  /// A pseudostate that splits a transition into multiple simultaneous paths
  /// targeting different regions of a [PortParallelBlueprint].
  ///
  /// Forks serve to enter a [PortParallelBlueprint] at specific, non-default
  /// states in its orthogonal regions.
  ///
  /// Validation is performed during compilation. A valid fork must:
  /// 1. Have at least two target transitions.
  /// 2. Have a [PortParallelBlueprint] as the Lowest Common Ancestor (LCA)
  ///    of all targets.
  /// 3. Have no more targets than there are regions in
  ///    that [PortParallelBlueprint].
  /// 4. Target each orthogonal region at most once.
  const factory PortBasicBlueprint.fork({
    required S id,
    required List<PortForkTransitionBlueprint<S, E, Ent>> transitions,
  }) = PortForkBlueprint<S, E, Ent, Ext>;

  /// A synchronization barrier that merges completion transitions from specific
  /// states across orthogonal regions of a [PortParallelBlueprint].
  const factory PortBasicBlueprint.join({
    required S id,
    List<PortCompletionBlueprint<S, Ent, Ext>> transitions,
    PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition,
  }) = PortJoinBlueprint<S, E, Ent, Ext>;

  /// A state representing a UML `FinalState` in a region.
  ///
  /// Named `finish` instead of `final` because `final` is a reserved keyword
  /// in Dart (so `.final(...)` cannot be used as a factory constructor name).
  const factory PortBasicBlueprint.finish({required S id}) =
      PortFinalBlueprint<S, E, Ent, Ext>;

  /// A state representing a terminate node for the whole machine.
  const factory PortBasicBlueprint.terminate({required S id}) =
      PortTerminateBlueprint<S, E, Ent, Ext>;
}

/// Provides convenient type-checking and casting for [PortBasicBlueprint].
///
/// These helpers simplify working with blueprints in a polymorphic context,
/// such as when iterating over children or modifying a deep blueprint tree.
extension BasicBlueprintHelpers<S, E, Ent extends Enum, Ext extends Enum>
    on PortBasicBlueprint<S, E, Ent, Ext> {
  /// Returns `true` if this blueprint is a [PortCompositeBlueprint].
  bool get isComposite => this is PortCompositeBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortCompositeBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortCompositeBlueprint].
  PortCompositeBlueprint<S, E, Ent, Ext> get asComposite =>
      this as PortCompositeBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortParallelBlueprint].
  bool get isParallel => this is PortParallelBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortParallelBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortParallelBlueprint].
  PortParallelBlueprint<S, E, Ent, Ext> get asParallel =>
      this as PortParallelBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortChoiceBlueprint].
  bool get isChoice => this is PortChoiceBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortChoiceBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortChoiceBlueprint].
  PortChoiceBlueprint<S, E, Ent, Ext> get asChoice =>
      this as PortChoiceBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortJunctionBlueprint].
  bool get isJunction => this is PortJunctionBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortJunctionBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortJunctionBlueprint].
  PortJunctionBlueprint<S, E, Ent, Ext> get asJunction =>
      this as PortJunctionBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortForkBlueprint].
  bool get isFork => this is PortForkBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortForkBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortForkBlueprint].
  PortForkBlueprint<S, E, Ent, Ext> get asFork =>
      this as PortForkBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortJoinBlueprint].
  bool get isJoin => this is PortJoinBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortJoinBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortJoinBlueprint].
  PortJoinBlueprint<S, E, Ent, Ext> get asJoin =>
      this as PortJoinBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortFinalBlueprint].
  bool get isFinal => this is PortFinalBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortFinalBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortFinalBlueprint].
  PortFinalBlueprint<S, E, Ent, Ext> get asFinal =>
      this as PortFinalBlueprint<S, E, Ent, Ext>;

  /// Returns `true` if this blueprint is a [PortTerminateBlueprint].
  bool get isTerminate => this is PortTerminateBlueprint<S, E, Ent, Ext>;

  /// Casts this blueprint to a [PortTerminateBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [PortTerminateBlueprint].
  PortTerminateBlueprint<S, E, Ent, Ext> get asTerminate =>
      this as PortTerminateBlueprint<S, E, Ent, Ext>;

  /// Recursively searches for a state with the given [id] in this blueprint
  /// tree.
  PortBasicBlueprint<S, E, Ent, Ext>? findState(S id) {
    if (this.id == id) return this;
    final children = switch (this) {
      PortCompositeBlueprint<S, E, Ent, Ext>(:final children) => children,
      PortParallelBlueprint<S, E, Ent, Ext>(:final children) => children,
      PortChoiceBlueprint<S, E, Ent, Ext>() ||
      PortJunctionBlueprint<S, E, Ent, Ext>() ||
      PortForkBlueprint<S, E, Ent, Ext>() ||
      PortJoinBlueprint<S, E, Ent, Ext>() ||
      PortFinalBlueprint<S, E, Ent, Ext>() ||
      PortTerminateBlueprint<S, E, Ent, Ext>() => null,
    };
    if (children == null) return null;
    for (final child in children) {
      final found = child.findState(id);
      if (found != null) return found;
    }
    return null;
  }

  /// Returns a new blueprint tree where the state with [id] is replaced by the
  /// result of calling [transform] on it.
  PortBasicBlueprint<S, E, Ent, Ext> replaceState(
    S id,
    PortBasicBlueprint<S, E, Ent, Ext> Function(
      PortBasicBlueprint<S, E, Ent, Ext> found,
    )
    transform,
  ) {
    if (this.id == id) {
      return transform(this);
    }

    switch (this) {
      case final PortCompositeBlueprint<S, E, Ent, Ext> composite:
        if (_replaceInChildren(composite.children, id, transform)
            case final updated?) {
          return composite.copyWith(children: updated);
        }
      case final PortParallelBlueprint<S, E, Ent, Ext> parallel:
        if (_replaceInChildren(parallel.children, id, transform)
            case final updated?) {
          return parallel.copyWith(children: updated);
        }
      case PortChoiceBlueprint<S, E, Ent, Ext>() ||
          PortJunctionBlueprint<S, E, Ent, Ext>() ||
          PortForkBlueprint<S, E, Ent, Ext>() ||
          PortJoinBlueprint<S, E, Ent, Ext>() ||
          PortFinalBlueprint<S, E, Ent, Ext>() ||
          PortTerminateBlueprint<S, E, Ent, Ext>():
        break;
    }

    return this;
  }

  List<PortBasicBlueprint<S, E, Ent, Ext>>? _replaceInChildren(
    List<PortBasicBlueprint<S, E, Ent, Ext>> children,
    S id,
    PortBasicBlueprint<S, E, Ent, Ext> Function(
      PortBasicBlueprint<S, E, Ent, Ext> found,
    )
    transform,
  ) {
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      final updated = child.replaceState(id, transform);
      if (!identical(updated, child)) {
        final newChildren = [...children];
        newChildren[i] = updated;
        return newChildren;
      }
    }
    return null;
  }
}

/// A compound state that may contain children.
///
/// Composite states have one region - that is, at most one child may be active
/// at any one time.
///
/// Composite states can have handlers, completion, entry and exit behaviors,
/// record history, and define an initial state. This is the basis of nearly
/// all machines.
final class PortCompositeBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// The map of event handlers for this state.
  final Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on;

  /// The set of events that this state defers for later processing.
  ///
  /// Deferrals are only evaluated if there are no [on] handlers that pass,
  /// allowing for optional deferral.
  final Set<E> defer;

  /// Completion handlers are evaluated when a substate enters this state's
  /// [PortFinalBlueprint] child.
  final List<PortCompletionBlueprint<S, Ent, Ext>>? completion;

  /// Relative time-triggered transitions started after [entry] and cancelled
  /// before [exit].
  final List<PortAfterBlueprint<S, Ent, Ext>>? after;

  /// The effect behavior executed when this state is entered.
  final StateFunction? entry;

  /// Optional cancelable asynchronous activity started after [entry] and
  /// cancelled before [exit].
  final ActivityFunction? doActivity;

  /// The effect behavior executed when this state is exited.
  final StateFunction? exit;

  /// The list of direct descendants of this state.
  final List<PortBasicBlueprint<S, E, Ent, Ext>> children;

  /// Optional unique identifier of the default state to transition to when
  /// entered via the default entry mechanism (i.e. not history).
  final S? initial;

  /// The effect behavior executed when the [initial] state is entered.
  final StateFunction? initialAction;

  /// Optional default transition taken when entering this composite via
  /// [HistoryType.shallow] with no recorded history.
  final PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault;

  /// Optional default transition taken when entering this composite via
  /// [HistoryType.deep] with no recorded history.
  final PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault;

  /// Named PSSM `EntryPoint` border pseudostates declared on this composite
  /// state.
  final Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints;

  /// Named PSSM `ExitPoint` border pseudostates declared on this composite
  /// state.
  final Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints;

  /// Creates a new [PortCompositeBlueprint] with the specified configuration.
  const PortCompositeBlueprint({
    required super.id,
    this.on,
    this.defer = const {},
    this.completion,
    this.after,
    this.entry,
    this.doActivity,
    this.exit,
    this.children = const [],
    this.initial,
    this.initialAction,
    this.shallowHistoryDefault,
    this.deepHistoryDefault,
    this.entryPoints = const {},
    this.exitPoints = const {},
  });
}

/// A compound state in which each direct child forms a region.
///
/// A parallel state is like a [PortCompositeBlueprint] except that all direct
/// children are active at the same time - meaning they each have the ability
/// to handle events.
final class PortParallelBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// The map of event handlers for this state.
  final Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on;

  /// The set of events that this parallel state defers for later processing.
  ///
  /// Evaluated when no active region or [on] handler processes the event.
  final Set<E> defer;

  /// Completion handlers evaluated when all orthogonal regions have completed.
  final List<PortCompletionBlueprint<S, Ent, Ext>>? completion;

  /// Relative time-triggered transitions started after [entry] and cancelled
  /// before [exit].
  final List<PortAfterBlueprint<S, Ent, Ext>>? after;

  /// The effect behavior executed when this state is entered.
  final StateFunction? entry;

  /// Optional cancelable asynchronous activity started after [entry] and
  /// cancelled before [exit].
  final ActivityFunction? doActivity;

  /// The effect behavior executed when this state is exited.
  final StateFunction? exit;

  /// The list of direct orthogonal regions of this state.
  final List<PortBasicBlueprint<S, E, Ent, Ext>> children;

  /// Named PSSM `EntryPoint` border pseudostates declared on this parallel
  /// state.
  final Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints;

  /// Named PSSM `ExitPoint` border pseudostates declared on this parallel
  /// state.
  final Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints;

  /// Creates a new [PortParallelBlueprint] with the specified configuration.
  const PortParallelBlueprint({
    required super.id,
    this.children = const [],
    this.entry,
    this.doActivity,
    this.exit,
    this.on,
    this.defer = const {},
    this.completion,
    this.after,
    this.entryPoints = const {},
    this.exitPoints = const {},
  });
}

/// A pseudostate that chooses a transition based on guards.
final class PortChoiceBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// The transition to take if none of the [transitions] guards evaluate to
  /// true.
  final PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition;

  /// The list of guarded outgoing transitions.
  final List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions;

  /// Creates a new [PortChoiceBlueprint] with the specified default and
  /// transitions.
  const PortChoiceBlueprint({
    required super.id,
    required this.defaultTransition,
    this.transitions = const [],
  });
}

/// A static conditional pseudostate that chains transition segments and
/// evaluates outgoing guards before the source state exits.
final class PortJunctionBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// Guarded or unguarded outgoing transition branches evaluated in declaration
  /// order.
  final List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions;

  /// Optional fallback (`[else]`) transition tried only when all non-default
  /// branch guards evaluate to `false`.
  final PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition;

  /// Creates a new [PortJunctionBlueprint].
  const PortJunctionBlueprint({
    required super.id,
    this.transitions = const [],
    this.defaultTransition,
  });
}

/// A pseudostate that splits a transition into multiple simultaneous paths
/// targeting different regions of a [PortParallelBlueprint].
final class PortForkBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// The list of transitions to take simultaneously.
  final List<PortForkTransitionBlueprint<S, E, Ent>> transitions;

  /// Creates a new [PortForkBlueprint].
  const PortForkBlueprint({required super.id, required this.transitions});
}

/// A synchronization barrier that merges unguarded completion transitions from
/// distinct orthogonal regions of a [PortParallelBlueprint] (UML 2.5.1
/// §14.2.3.7 / PSSM §8.5.7.1).
final class PortJoinBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// Outgoing completion transitions evaluated in declaration order on final
  /// arrival.
  final List<PortCompletionBlueprint<S, Ent, Ext>> transitions;

  /// Optional fallback (`[else]`) outgoing transition evaluated only when every
  /// guard in [transitions] evaluates to `false`.
  final PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition;

  /// Creates a new [PortJoinBlueprint].
  const PortJoinBlueprint({
    required super.id,
    this.transitions = const [],
    this.defaultTransition,
  });
}

/// A state representing a final node in a region.
final class PortFinalBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// Creates a new [PortFinalBlueprint] with the specified [id].
  const PortFinalBlueprint({required super.id});
}

/// A state representing a terminate node for the whole machine.
final class PortTerminateBlueprint<S, E, Ent extends Enum, Ext extends Enum>
    extends PortBasicBlueprint<S, E, Ent, Ext> {
  /// Creates a new [PortTerminateBlueprint] with the specified [id].
  const PortTerminateBlueprint({required super.id});
}

/// Extension to provide [copyWith] for [PortCompositeBlueprint].
extension CompositeBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortCompositeBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortCompositeBlueprint] with the specified fields
  /// replaced.
  PortCompositeBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    Set<E>? defer,
    List<PortBasicBlueprint<S, E, Ent, Ext>>? children,
    ({S? to})? initial,
    ({Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? to})? on,
    ({List<PortCompletionBlueprint<S, Ent, Ext>>? to})? completion,
    ({List<PortAfterBlueprint<S, Ent, Ext>>? to})? after,
    ({StateFunction? to})? entry,
    ({ActivityFunction? to})? doActivity,
    ({StateFunction? to})? exit,
    ({StateFunction? to})? initialAction,
    ({PortHistoryDefaultBlueprint<S, Ent>? to})? shallowHistoryDefault,
    ({PortHistoryDefaultBlueprint<S, Ent>? to})? deepHistoryDefault,
    Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? entryPoints,
    Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? exitPoints,
  }) {
    return PortCompositeBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      on: on != null ? on.to : this.on,
      defer: defer ?? this.defer,
      completion: completion != null ? completion.to : this.completion,
      after: after != null ? after.to : this.after,
      entry: entry != null ? entry.to : this.entry,
      doActivity: doActivity != null ? doActivity.to : this.doActivity,
      exit: exit != null ? exit.to : this.exit,
      children: children ?? this.children,
      initial: initial != null ? initial.to : this.initial,
      initialAction: initialAction != null
          ? initialAction.to
          : this.initialAction,
      shallowHistoryDefault: shallowHistoryDefault != null
          ? shallowHistoryDefault.to
          : this.shallowHistoryDefault,
      deepHistoryDefault: deepHistoryDefault != null
          ? deepHistoryDefault.to
          : this.deepHistoryDefault,
      entryPoints: entryPoints ?? this.entryPoints,
      exitPoints: exitPoints ?? this.exitPoints,
    );
  }
}

/// Extension to provide [copyWith] for [PortParallelBlueprint].
extension ParallelBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortParallelBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortParallelBlueprint] with the specified fields
  /// replaced.
  PortParallelBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    Set<E>? defer,
    List<PortBasicBlueprint<S, E, Ent, Ext>>? children,
    ({Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? to})? on,
    ({List<PortCompletionBlueprint<S, Ent, Ext>>? to})? completion,
    ({List<PortAfterBlueprint<S, Ent, Ext>>? to})? after,
    ({StateFunction? to})? entry,
    ({ActivityFunction? to})? doActivity,
    ({StateFunction? to})? exit,
    Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? entryPoints,
    Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? exitPoints,
  }) {
    return PortParallelBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      defer: defer ?? this.defer,
      children: children ?? this.children,
      on: on != null ? on.to : this.on,
      completion: completion != null ? completion.to : this.completion,
      after: after != null ? after.to : this.after,
      entry: entry != null ? entry.to : this.entry,
      doActivity: doActivity != null ? doActivity.to : this.doActivity,
      exit: exit != null ? exit.to : this.exit,
      entryPoints: entryPoints ?? this.entryPoints,
      exitPoints: exitPoints ?? this.exitPoints,
    );
  }
}

/// Extension to provide [copyWith] for [PortChoiceBlueprint].
extension ChoiceBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortChoiceBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortChoiceBlueprint] with the specified fields
  /// replaced.
  PortChoiceBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition,
    List<PortTransitionBlueprint<S, E, Ent, Ext>>? transitions,
  }) {
    return PortChoiceBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      defaultTransition: defaultTransition ?? this.defaultTransition,
      transitions: transitions ?? this.transitions,
    );
  }
}

/// Extension to provide [copyWith] for [PortJunctionBlueprint].
extension JunctionBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortJunctionBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortJunctionBlueprint] with the specified fields
  /// replaced.
  PortJunctionBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    List<PortTransitionBlueprint<S, E, Ent, Ext>>? transitions,
    ({PortDefaultTransitionBlueprint<S, E, Ent, Ext>? to})? defaultTransition,
  }) {
    return PortJunctionBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
      defaultTransition: defaultTransition != null
          ? defaultTransition.to
          : this.defaultTransition,
    );
  }
}

/// Extension to provide [copyWith] for [PortForkBlueprint].
extension ForkBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortForkBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortForkBlueprint] with the specified fields
  /// replaced.
  PortForkBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    List<PortForkTransitionBlueprint<S, E, Ent>>? transitions,
  }) {
    return PortForkBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
    );
  }
}

/// Extension to provide [copyWith] for [PortJoinBlueprint].
extension JoinBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortJoinBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortJoinBlueprint] with the specified fields
  /// replaced.
  PortJoinBlueprint<S, E, Ent, Ext> copyWith({
    S? id,
    List<PortCompletionBlueprint<S, Ent, Ext>>? transitions,
    ({PortDefaultCompletionBlueprint<S, Ent, Ext>? to})? defaultTransition,
  }) {
    return PortJoinBlueprint<S, E, Ent, Ext>(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
      defaultTransition: defaultTransition != null
          ? defaultTransition.to
          : this.defaultTransition,
    );
  }
}
