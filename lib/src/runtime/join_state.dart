part of '../machine.dart';

/// Runtime synchronization barrier that merges unguarded completion
/// transitions from distinct orthogonal regions of a [ParallelState]
/// (UML 2.5.1 §14.2.3.7 / PSSM §8.5.7.1).
///
/// Each arriving branch exits its region and records itself in [_arrived] while
/// sibling regions keep running. Once the final required branch completes and
/// an outgoing guard passes, [sourceParallel] exits and the join fires. Use
/// joins to synchronize specific non-final states, a subset of regions, or
/// multiple distinct outcome combinations out of one parallel state.
final class JoinState<S, E> extends BaseState<S, E> {
  /// The enclosing [ParallelState] whose orthogonal regions feed this join.
  late ParallelState<S, E> sourceParallel;

  /// All compiled incoming completion source states that must arrive before
  /// this join fires its outgoing transition.
  final Set<BaseState<S, E>> incomingSources = {};

  /// Incoming sources that have arrived during the current activation of
  /// [sourceParallel]. Cleared whenever [sourceParallel] exits or the join
  /// fires.
  final Set<BaseState<S, E>> _arrived = {};

  /// Outgoing completion branches evaluated in declaration order when the final
  /// incoming branch arrives.
  final List<CompletionHandler<S, E>> outgoing = [];

  /// Optional fallback (`[else]`) outgoing transition tried only when every
  /// guard in [outgoing] evaluates to `false`.
  CompletionHandler<S, E>? defaultOutgoing;

  /// Join pseudostates are transient and never active at rest.
  @override
  bool get isActive => false;

  /// Creates a new [JoinState] with the specified identity and hierarchy.
  JoinState(super.id, super.hsm, {super.parent});

  /// Returns `true` if [source] is the sole remaining unarrived incoming
  /// branch.
  bool _isFinalArrival(BaseState<S, E> source) =>
      !_arrived.contains(source) &&
      _arrived.length + 1 == incomingSources.length;

  /// Statically selects the outgoing transition (and any downstream static
  /// junction or border-point resolution) when [source] is the final arriving
  /// branch (PSSM `Join 003`).
  ///
  /// Returns `null` if no outgoing branch passes its guard and reaches a valid
  /// state configuration (or if a guard stops the machine), leaving [source]
  /// active.
  _JoinOutgoingMatch<S, E>? _selectOutgoingOnFinalArrival(
    BaseState<S, E> source,
  ) {
    var anyNonDefaultPassed = false;
    for (final handler in outgoing) {
      final passed = handler.guard?.call() ?? true;
      if (!hsm.isRunning || !source.isActive) return null;
      if (!passed) continue;
      anyNonDefaultPassed = true;
      final resolution = _resolveJoinOutgoing(handler);
      if (!hsm.isRunning || !source.isActive) return null;
      if (resolution != null) {
        return _JoinOutgoingMatch.fromCompletion(handler, resolution);
      }
    }

    if (!anyNonDefaultPassed && defaultOutgoing != null) {
      return _tryDefaultOutgoing(defaultOutgoing!, source);
    }
    return null;
  }

  _JoinOutgoingMatch<S, E>? _tryDefaultOutgoing(
    CompletionHandler<S, E> handler,
    BaseState<S, E> source,
  ) {
    final resolution = _resolveJoinOutgoing(handler);
    if (!hsm.isRunning || !source.isActive || resolution == null) return null;
    return _JoinOutgoingMatch.fromCompletion(handler, resolution);
  }

  _JunctionResolution<S, E>? _resolveJoinOutgoing(
    CompletionHandler<S, E> handler,
  ) => _resolveStaticTransition(
    sourceParallel,
    handler.target!,
    handler.kind,
    handler.history,
    null,
    startIndex: handler.lca?.path.length ?? 0,
  );

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // Joins are entered exclusively via BaseState._transitionToJoin; direct
    // entry is rejected at compile time.
  }
}

/// Pre-resolved outgoing transition match selected when the final incoming
/// branch arrives at a [JoinState].
final class _JoinOutgoingMatch<S, E> {
  final BaseState<S, E> target;
  final ActionFunction<E?, Object?>? action;
  final TransitionKind kind;
  final HistoryType history;
  final BaseState<S, E>? lca;
  final _JunctionResolution<S, E> resolution;

  const _JoinOutgoingMatch({
    required this.target,
    required this.action,
    required this.kind,
    required this.history,
    required this.lca,
    required this.resolution,
  });

  factory _JoinOutgoingMatch.fromCompletion(
    CompletionHandler<S, E> handler,
    _JunctionResolution<S, E> resolution,
  ) {
    final action = handler.action;
    return _JoinOutgoingMatch(
      target: handler.target!,
      action: action == null ? null : (_, _) => action(),
      kind: handler.kind,
      history: handler.history,
      lca: handler.lca,
      resolution: resolution,
    );
  }
}

/// Carries join arrival metadata from completion matching into dispatch.
final class _JoinDispatch<S, E> {
  final JoinState<S, E> join;
  final _JoinOutgoingMatch<S, E>? outgoing;

  const _JoinDispatch(this.join, {this.outgoing});
}
