part of '../machine.dart';

/// The read-only view of a state within a [Machine].
sealed class HsmState<S, E> {
  HsmState._();

  /// The unique identifier for this state.
  S get id;

  /// Human-readable debug label for this state, or `null` for standard
  /// user-declared states.
  ///
  /// Border pseudostates (`EntryPoint` and `ExitPoint`) populate this label
  /// with their owning state and port name (for example,
  /// `AppState.running::entry(warm)` or `AppState.running::exit(abort)`).
  String? get debugLabel;

  /// The enum port identifier for a border pseudostate (`EntryPoint` or
  /// `ExitPoint`), or `null` for standard states and non-border pseudostates.
  Enum? get port;

  /// The parent state, if any.
  HsmState<S, E>? get parent;

  /// Whether this state is currently active.
  bool get isActive;

  /// Returns the state path from root to this state.
  List<HsmState<S, E>> get path;
}

/// The type of a state within a [Machine].
enum StateType {
  /// A basic state which can have at most one active child.
  composite,

  /// A compound state in which all direct descendants are active at once.
  parallel,

  /// A pseudostate that chooses a transition based on guards.
  choice,

  /// A static conditional pseudostate that evaluates guards before source exit.
  junction,

  /// A pseudostate that splits a transition into multiple simultaneous paths.
  fork,

  /// A pseudostate that synchronizes completion transitions from orthogonal
  /// regions of a parallel state.
  join,

  /// A border pseudostate that provides named entry into a composite or
  /// parallel state.
  entryPoint,

  /// A border pseudostate that provides named exit out of a composite or
  /// parallel state.
  exitPoint,

  /// A state representing a final node in a region.
  finish,

  /// A state representing a terminate node for the whole machine.
  terminate,
}

/// Provides access to the [StateType] of an [HsmState].
extension StateTypeExtension<S, E> on HsmState<S, E> {
  /// The specific type of this state.
  StateType get type => switch (this) {
    FinalState<S, E> _ => .finish,
    ParallelState<S, E> _ => .parallel,
    State<S, E> _ => .composite,
    ChoiceState<S, E> _ => .choice,
    JunctionState<S, E> _ => .junction,
    ForkState<S, E> _ => .fork,
    JoinState<S, E> _ => .join,
    EntryPointState<S, E> _ => .entryPoint,
    ExitPointState<S, E> _ => .exitPoint,
    TerminateState<S, E> _ => .terminate,
  };
}
