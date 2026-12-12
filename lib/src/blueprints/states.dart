part of '../machine.dart';

/// Base class for all state definitions in a [MachineBlueprint].
sealed class BasicBlueprint<S, E> {
  /// The unique identifier for this state.
  final S id;

  /// Creates a new [BasicBlueprint] with the specified [id].
  const BasicBlueprint({required this.id});

  /// A compound state that may contain children.
  ///
  /// Composite states have one region - that is, at most one child may be active
  /// at any one time.
  ///
  /// Composite states can have handlers, completion, entry and exit behaviors,
  /// record history, and define an initial state. This is the basis of nearly
  /// all machines.
  const factory BasicBlueprint.composite({
    required S id,
    Map<E, TransitionBlueprint<S, E>>? on,
    Set<E> defer,
    List<CompletionBlueprint<S, E>>? completion,
    List<AfterBlueprint<S, E>>? after,
    StateFunction? entry,
    ActivityFunction? doActivity,
    StateFunction? exit,
    List<BasicBlueprint<S, E>> children,
    S? initial,
    StateFunction? initialAction,
    HistoryDefaultBlueprint<S, E>? shallowHistoryDefault,
    HistoryDefaultBlueprint<S, E>? deepHistoryDefault,
  }) = CompositeBlueprint;

  /// A compound state in which each direct child forms a region.
  ///
  /// A parallel state is like a [CompositeBlueprint] except that all direct children
  /// are active at the same time - meaning they each have the ability to handle
  /// events.
  const factory BasicBlueprint.parallel({
    required S id,
    Map<E, TransitionBlueprint<S, E>>? on,
    Set<E> defer,
    List<CompletionBlueprint<S, E>>? completion,
    List<AfterBlueprint<S, E>>? after,
    StateFunction? entry,
    ActivityFunction? doActivity,
    StateFunction? exit,
    List<BasicBlueprint<S, E>> children,
  }) = ParallelBlueprint;

  /// A pseudostate that chooses a transition based on guards.
  const factory BasicBlueprint.choice({
    required S id,
    required DefaultTransitionBlueprint<S, E> defaultTransition,
    List<TransitionBlueprint<S, E>> transitions,
  }) = ChoiceBlueprint;

  /// A static conditional pseudostate that chains transition segments and
  /// evaluates outgoing guards before the source state exits.
  const factory BasicBlueprint.junction({
    required S id,
    List<TransitionBlueprint<S, E>> transitions,
    DefaultTransitionBlueprint<S, E>? defaultTransition,
  }) = JunctionBlueprint;

  /// A pseudostate that splits a transition into multiple simultaneous paths
  /// targeting different regions of a [ParallelBlueprint].
  ///
  /// Forks serve to enter a [ParallelBlueprint] at specific, non-default
  /// states in its orthogonal regions.
  ///
  /// Validation is performed during compilation. A valid fork must:
  /// 1. Have at least two target transitions.
  /// 2. Have a [ParallelBlueprint] as the Lowest Common Ancestor (LCA)
  ///    of all targets.
  /// 3. Have no more targets than there are regions in
  ///    that [ParallelBlueprint].
  /// 4. Target each orthogonal region at most once.
  const factory BasicBlueprint.fork({
    required S id,
    required List<ForkTransitionBlueprint<S, E>> transitions,
  }) = ForkBlueprint;

  /// A synchronization barrier that merges completion transitions from specific
  /// states across orthogonal regions of a [ParallelBlueprint].
  ///
  /// Think of a join as the mirror image of [BasicBlueprint.fork]: while
  /// `ParallelBlueprint.completion` waits for every region to hit a
  /// [FinalBlueprint], a join lets you wait on specific named states,
  /// synchronize a subset of regions (while remaining regions keep running
  /// until the barrier fires), or wire multiple joins out of the same parallel
  /// state for different outcome combinations (for example,
  /// `(compiled, tested) -> deploy` vs.
  /// `(compileFailed, testFailed) -> rollback`).
  const factory BasicBlueprint.join({
    required S id,
    List<CompletionBlueprint<S, E>> transitions,
    DefaultCompletionBlueprint<S, E>? defaultTransition,
  }) = JoinBlueprint;

  /// A state representing a UML `FinalState` in a region.
  ///
  /// Named `finish` instead of `final` because `final` is a reserved keyword
  /// in Dart (so `.final(...)` cannot be used as a factory constructor name).
  const factory BasicBlueprint.finish({required S id}) = FinalBlueprint;

  /// A state representing a terminate node for the whole machine.
  const factory BasicBlueprint.terminate({required S id}) = TerminateBlueprint;
}

/// Provides convenient type-checking and casting for [BasicBlueprint].
///
/// These helpers simplify working with blueprints in a polymorphic context,
/// such as when iterating over children or modifying a deep blueprint tree.
extension BasicBlueprintHelpers<S, E> on BasicBlueprint<S, E> {
  /// Returns `true` if this blueprint is a [CompositeBlueprint].
  bool get isComposite => this is CompositeBlueprint<S, E>;

  /// Casts this blueprint to a [CompositeBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [CompositeBlueprint].
  CompositeBlueprint<S, E> get asComposite => this as CompositeBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [ParallelBlueprint].
  bool get isParallel => this is ParallelBlueprint<S, E>;

  /// Casts this blueprint to a [ParallelBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [ParallelBlueprint].
  ParallelBlueprint<S, E> get asParallel => this as ParallelBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [ChoiceBlueprint].
  bool get isChoice => this is ChoiceBlueprint<S, E>;

  /// Casts this blueprint to a [ChoiceBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [ChoiceBlueprint].
  ChoiceBlueprint<S, E> get asChoice => this as ChoiceBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [JunctionBlueprint].
  bool get isJunction => this is JunctionBlueprint<S, E>;

  /// Casts this blueprint to a [JunctionBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [JunctionBlueprint].
  JunctionBlueprint<S, E> get asJunction => this as JunctionBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [ForkBlueprint].
  bool get isFork => this is ForkBlueprint<S, E>;

  /// Casts this blueprint to a [ForkBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [ForkBlueprint].
  ForkBlueprint<S, E> get asFork => this as ForkBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [JoinBlueprint].
  bool get isJoin => this is JoinBlueprint<S, E>;

  /// Casts this blueprint to a [JoinBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [JoinBlueprint].
  JoinBlueprint<S, E> get asJoin => this as JoinBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [FinalBlueprint].
  bool get isFinal => this is FinalBlueprint<S, E>;

  /// Casts this blueprint to a [FinalBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [FinalBlueprint].
  FinalBlueprint<S, E> get asFinal => this as FinalBlueprint<S, E>;

  /// Returns `true` if this blueprint is a [TerminateBlueprint].
  bool get isTerminate => this is TerminateBlueprint<S, E>;

  /// Casts this blueprint to a [TerminateBlueprint].
  ///
  /// Throws a [TypeError] if this blueprint is not a [TerminateBlueprint].
  TerminateBlueprint<S, E> get asTerminate => this as TerminateBlueprint<S, E>;

  /// Recursively searches for a state with the given [id] in this blueprint tree.
  BasicBlueprint<S, E>? findState(S id) {
    if (this.id == id) return this;
    final children = switch (this) {
      CompositeBlueprint<S, E>(:final children) => children,
      ParallelBlueprint<S, E>(:final children) => children,
      ChoiceBlueprint<S, E>() ||
      JunctionBlueprint<S, E>() ||
      ForkBlueprint<S, E>() ||
      JoinBlueprint<S, E>() ||
      FinalBlueprint<S, E>() ||
      TerminateBlueprint<S, E>() => null,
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
  ///
  /// This performs a deep search. If the state is found and transformed, all
  /// ancestors are rebuilt using their `copyWith` methods to maintain immutability.
  ///
  /// Example:
  /// ```dart
  /// root.replaceState('deploy', (found) => found.asComposite.copyWith(
  ///   on: (to: { 'APPROVE': .to(target: 'approval') })
  /// ));
  /// ```
  BasicBlueprint<S, E> replaceState(
    S id,
    BasicBlueprint<S, E> Function(BasicBlueprint<S, E> found) transform,
  ) {
    if (this.id == id) {
      return transform(this);
    }

    switch (this) {
      case final CompositeBlueprint<S, E> composite:
        if (_replaceInChildren(composite.children, id, transform)
            case final updated?) {
          return composite.copyWith(children: updated);
        }
      case final ParallelBlueprint<S, E> parallel:
        if (_replaceInChildren(parallel.children, id, transform)
            case final updated?) {
          return parallel.copyWith(children: updated);
        }
      case ChoiceBlueprint<S, E>() ||
          JunctionBlueprint<S, E>() ||
          ForkBlueprint<S, E>() ||
          JoinBlueprint<S, E>() ||
          FinalBlueprint<S, E>() ||
          TerminateBlueprint<S, E>():
        break;
    }

    return this;
  }

  List<BasicBlueprint<S, E>>? _replaceInChildren(
    List<BasicBlueprint<S, E>> children,
    S id,
    BasicBlueprint<S, E> Function(BasicBlueprint<S, E> found) transform,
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
final class CompositeBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// The map of event handlers for this state.
  final Map<E, TransitionBlueprint<S, E>>? on;

  /// The set of events that this state defers for later processing.
  ///
  /// Deferrals are only evaluated if there are no [on] handlers that pass,
  /// allowing for optional deferral.
  final Set<E> defer;

  /// Completion handlers are evaluated when a substate enters this state's
  /// [FinalBlueprint] child.
  final List<CompletionBlueprint<S, E>>? completion;

  /// Relative time-triggered transitions started after [entry] and cancelled
  /// before [exit].
  final List<AfterBlueprint<S, E>>? after;

  /// The effect behavior executed when this state is entered.
  final StateFunction? entry;

  /// Optional cancelable asynchronous activity started after [entry] and
  /// cancelled before [exit].
  final ActivityFunction? doActivity;

  /// The effect behavior executed when this state is exited.
  final StateFunction? exit;

  /// The list of direct descendants of this state.
  final List<BasicBlueprint<S, E>> children;

  /// Optional unique identifier of the default state to transition to when entered
  /// via the default entry mechanism (i.e. not history).
  final S? initial;

  /// The effect behavior executed when the [initial] state is entered.
  final StateFunction? initialAction;

  /// Optional default transition taken when entering this composite via
  /// [HistoryType.shallow] with no recorded history.
  final HistoryDefaultBlueprint<S, E>? shallowHistoryDefault;

  /// Optional default transition taken when entering this composite via
  /// [HistoryType.deep] with no recorded history.
  final HistoryDefaultBlueprint<S, E>? deepHistoryDefault;

  /// Creates a new [CompositeBlueprint] with the specified configuration.
  ///
  /// Composite states have one region - that is, at most one child may be active
  /// at any one time.
  ///
  /// Composite states can have handlers, completion, entry and exit behaviors,
  /// record history, and define an initial state. This is the basis of nearly
  /// all machines.
  const CompositeBlueprint({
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
  });
}

/// A compound state in which each direct child forms a region.
///
/// A parallel state is like a [CompositeBlueprint] except that all direct children
/// are active at the same time - meaning they each have the ability to handle
/// events.
final class ParallelBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// The map of event handlers for this state.
  final Map<E, TransitionBlueprint<S, E>>? on;

  /// The set of events that this parallel state defers for later processing.
  ///
  /// Evaluated when no active region or [on] handler processes the event.
  final Set<E> defer;

  /// Completion handlers evaluated when all orthogonal regions have completed.
  final List<CompletionBlueprint<S, E>>? completion;

  /// Relative time-triggered transitions started after [entry] and cancelled
  /// before [exit].
  final List<AfterBlueprint<S, E>>? after;

  /// The effect behavior executed when this state is entered.
  final StateFunction? entry;

  /// Optional cancelable asynchronous activity started after [entry] and
  /// cancelled before [exit].
  final ActivityFunction? doActivity;

  /// The effect behavior executed when this state is exited.
  final StateFunction? exit;

  /// The list of direct orthogonal regions of this state.
  final List<BasicBlueprint<S, E>> children;

  /// Creates a new [ParallelBlueprint] with the specified configuration.
  ///
  /// A parallel state is like a [CompositeBlueprint] except that all direct children
  /// are active at the same time - meaning they each have the ability to handle
  /// events.
  const ParallelBlueprint({
    required super.id,
    this.children = const [],
    this.entry,
    this.doActivity,
    this.exit,
    this.on,
    this.defer = const {},
    this.completion,
    this.after,
  });
}

/// A pseudostate that chooses a transition based on guards.
final class ChoiceBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// The transition to take if none of the [transitions] guards evaluate to
  /// true.
  final DefaultTransitionBlueprint<S, E> defaultTransition;

  /// The list of guarded outgoing transitions.
  final List<TransitionBlueprint<S, E>> transitions;

  /// Creates a new [ChoiceBlueprint] with the specified default and
  /// transitions.
  const ChoiceBlueprint({
    required super.id,
    required this.defaultTransition,
    this.transitions = const [],
  });
}

/// A static conditional pseudostate that chains transition segments and
/// evaluates outgoing guards before the source state exits.
///
/// Unlike [ChoiceBlueprint], which evaluates guards dynamically after the
/// source state exits, a junction's outgoing guards are evaluated statically
/// before any state exits. If no branch leads to a valid target state
/// configuration, the entire incoming compound transition is disabled.
final class JunctionBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// Guarded or unguarded outgoing transition branches evaluated in declaration
  /// order.
  final List<TransitionBlueprint<S, E>> transitions;

  /// Optional fallback (`[else]`) transition tried only when all non-default
  /// branch guards evaluate to `false`.
  final DefaultTransitionBlueprint<S, E>? defaultTransition;

  /// Creates a new [JunctionBlueprint].
  const JunctionBlueprint({
    required super.id,
    this.transitions = const [],
    this.defaultTransition,
  });
}

/// A pseudostate that splits a transition into multiple simultaneous paths
/// targeting different regions of a [ParallelBlueprint].
///
/// Forks serve to enter a [ParallelBlueprint] at specific, non-default
/// states in its orthogonal regions.
///
/// Validation is performed during compilation. A valid fork must:
/// 1. Have at least two target transitions.
/// 2. Have a [ParallelBlueprint] as the Lowest Common Ancestor (LCA)
///    of all targets.
/// 3. Have no more targets than there are regions in
///    that [ParallelBlueprint].
/// 4. Target each orthogonal region at most once.
final class ForkBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// The list of transitions to take simultaneously.
  final List<ForkTransitionBlueprint<S, E>> transitions;

  /// A pseudostate that splits a transition into multiple simultaneous paths
  /// targeting different regions of a [ParallelBlueprint].
  ///
  /// Forks serve to enter a [ParallelBlueprint] at specific, non-default
  /// states in its orthogonal regions.
  ///
  /// Validation is performed during compilation. A valid fork must:
  /// 1. Have at least two target transitions.
  /// 2. Have a [ParallelBlueprint] as the Lowest Common Ancestor (LCA)
  ///    of all targets.
  /// 3. Have no more targets than there are regions in
  ///    that [ParallelBlueprint].
  /// 4. Target each orthogonal region at most once.
  const ForkBlueprint({required super.id, required this.transitions});
}

/// A synchronization barrier that merges unguarded completion transitions from
/// distinct orthogonal regions of a [ParallelBlueprint] (UML 2.5.1 §14.2.3.7 /
/// PSSM §8.5.7.1).
///
/// Unlike [ParallelBlueprint.completion], which only fires once every region
/// reaches a [FinalBlueprint], a join lets you synchronize specific named
/// states, wait on a subset of regions (leaving other regions running until
/// the barrier fires), or attach multiple joins to one [ParallelBlueprint] for
/// distinct outcome combinations (for example,
/// `(compiled, tested) -> deploy` vs.
/// `(compileFailed, testFailed) -> rollback`).
///
/// Validation is performed during compilation. A valid join must:
/// 1. Only receive unguarded completion transitions.
/// 2. Have at least two incoming completion transitions whose Lowest Common
///    Ancestor (LCA) is a [ParallelBlueprint].
/// 3. Receive at most one incoming transition per orthogonal region of that
///    [ParallelBlueprint].
/// 4. Reside outside its source [ParallelBlueprint].
/// 5. Define at least one outgoing transition (or [defaultTransition]) with a
///    non-null target.
final class JoinBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// Outgoing completion transitions evaluated in declaration order on final
  /// arrival.
  final List<CompletionBlueprint<S, E>> transitions;

  /// Optional fallback (`[else]`) outgoing transition evaluated only when every
  /// guard in [transitions] evaluates to `false`.
  final DefaultCompletionBlueprint<S, E>? defaultTransition;

  /// Creates a new [JoinBlueprint].
  const JoinBlueprint({
    required super.id,
    this.transitions = const [],
    this.defaultTransition,
  });
}

/// A state representing a final node in a region.
final class FinalBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// Creates a new [FinalBlueprint] with the specified [id].
  const FinalBlueprint({required super.id});
}

/// A state representing a terminate node for the whole machine.
final class TerminateBlueprint<S, E> extends BasicBlueprint<S, E> {
  /// Creates a new [TerminateBlueprint] with the specified [id].
  const TerminateBlueprint({required super.id});
}

/// Extension to provide [copyWith] for [CompositeBlueprint].
extension CompositeBlueprintX<S, E> on CompositeBlueprint<S, E> {
  /// Creates a copy of this [CompositeBlueprint] with the specified fields
  /// replaced.
  CompositeBlueprint<S, E> copyWith({
    S? id,
    Set<E>? defer,
    List<BasicBlueprint<S, E>>? children,
    ({S? to})? initial,
    ({Map<E, TransitionBlueprint<S, E>>? to})? on,
    ({List<CompletionBlueprint<S, E>>? to})? completion,
    ({List<AfterBlueprint<S, E>>? to})? after,
    ({StateFunction? to})? entry,
    ({ActivityFunction? to})? doActivity,
    ({StateFunction? to})? exit,
    ({StateFunction? to})? initialAction,
    ({HistoryDefaultBlueprint<S, E>? to})? shallowHistoryDefault,
    ({HistoryDefaultBlueprint<S, E>? to})? deepHistoryDefault,
  }) {
    return CompositeBlueprint(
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
    );
  }
}

/// Extension to provide [copyWith] for [ParallelBlueprint].
extension ParallelBlueprintX<S, E> on ParallelBlueprint<S, E> {
  /// Creates a copy of this [ParallelBlueprint] with the specified fields
  /// replaced.
  ParallelBlueprint<S, E> copyWith({
    S? id,
    Set<E>? defer,
    List<BasicBlueprint<S, E>>? children,
    ({Map<E, TransitionBlueprint<S, E>>? to})? on,
    ({List<CompletionBlueprint<S, E>>? to})? completion,
    ({List<AfterBlueprint<S, E>>? to})? after,
    ({StateFunction? to})? entry,
    ({ActivityFunction? to})? doActivity,
    ({StateFunction? to})? exit,
  }) {
    return ParallelBlueprint(
      id: id ?? this.id,
      defer: defer ?? this.defer,
      children: children ?? this.children,
      on: on != null ? on.to : this.on,
      completion: completion != null ? completion.to : this.completion,
      after: after != null ? after.to : this.after,
      entry: entry != null ? entry.to : this.entry,
      doActivity: doActivity != null ? doActivity.to : this.doActivity,
      exit: exit != null ? exit.to : this.exit,
    );
  }
}

/// Extension to provide [copyWith] for [ChoiceBlueprint].
extension ChoiceBlueprintX<S, E> on ChoiceBlueprint<S, E> {
  /// Creates a copy of this [ChoiceBlueprint] with the specified fields
  /// replaced.
  ChoiceBlueprint<S, E> copyWith({
    S? id,
    DefaultTransitionBlueprint<S, E>? defaultTransition,
    List<TransitionBlueprint<S, E>>? transitions,
  }) {
    return ChoiceBlueprint(
      id: id ?? this.id,
      defaultTransition: defaultTransition ?? this.defaultTransition,
      transitions: transitions ?? this.transitions,
    );
  }
}

/// Extension to provide [copyWith] for [JunctionBlueprint].
extension JunctionBlueprintX<S, E> on JunctionBlueprint<S, E> {
  /// Creates a copy of this [JunctionBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  JunctionBlueprint<S, E> copyWith({
    S? id,
    List<TransitionBlueprint<S, E>>? transitions,
    ({DefaultTransitionBlueprint<S, E>? to})? defaultTransition,
  }) {
    return JunctionBlueprint(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
      defaultTransition: defaultTransition != null
          ? defaultTransition.to
          : this.defaultTransition,
    );
  }
}

/// Extension to provide [copyWith] for [ForkBlueprint].
extension ForkBlueprintX<S, E> on ForkBlueprint<S, E> {
  /// Creates a copy of this [ForkBlueprint] with the specified fields
  /// replaced.
  ForkBlueprint<S, E> copyWith({
    S? id,
    List<ForkTransitionBlueprint<S, E>>? transitions,
  }) {
    return ForkBlueprint(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
    );
  }
}

/// Extension to provide [copyWith] for [JoinBlueprint].
extension JoinBlueprintX<S, E> on JoinBlueprint<S, E> {
  /// Creates a copy of this [JoinBlueprint] with the specified fields replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting the
  /// field to `null`.
  JoinBlueprint<S, E> copyWith({
    S? id,
    List<CompletionBlueprint<S, E>>? transitions,
    ({DefaultCompletionBlueprint<S, E>? to})? defaultTransition,
  }) {
    return JoinBlueprint(
      id: id ?? this.id,
      transitions: transitions ?? this.transitions,
      defaultTransition: defaultTransition != null
          ? defaultTransition.to
          : this.defaultTransition,
    );
  }
}
