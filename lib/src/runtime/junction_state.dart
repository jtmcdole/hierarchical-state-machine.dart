part of '../machine.dart';

/// A static conditional pseudostate that chains transition segments and
/// evaluates outgoing guards before the source state exits (UML 2.5.1
/// §14.2.3.7 / PSSM §8.5.7.2).
///
/// Unlike [ChoiceState], a junction's outgoing guards are evaluated during
/// static lookahead prior to exiting any source state. If no path through this
/// junction (and any chained junctions or target initial junctions) leads to a
/// valid destination state configuration, the entire incoming compound
/// transition is disabled.
final class JunctionState<S, E> extends BaseState<S, E> {
  /// Guarded or unguarded outgoing transition branches in declaration order.
  final List<EventHandler<S, E>> branches = [];

  /// Optional fallback (`[else]`) branch tried only when every guard in
  /// [branches] evaluates to `false`.
  EventHandler<S, E>? defaultBranch;

  /// Junction pseudostates are transient and never active at rest.
  @override
  bool get isActive => false;

  /// Creates a new [JunctionState] with the specified identity and hierarchy.
  JunctionState(super.id, super.hsm, {super.parent});

  /// Resolves a valid static outgoing chain (and any downstream initial
  /// junction chains) starting from this junction, returning `null` if every
  /// path fails its guard or dead-ends.
  _JunctionResolution<S, E>? _resolveStaticChain(
    EventData<E>? eventData, [
    Set<BaseState<S, E>>? visiting,
    BaseState<S, E>? originSource,
  ]) {
    final activeVisiting = visiting ?? {};
    if (!activeVisiting.add(this)) return null;
    try {
      var anyNonDefaultPassed = false;
      for (final branch in branches) {
        final passed =
            branch.guard?.call(eventData?.event, eventData?.data) ?? true;
        if (!hsm.isRunning) return null;
        if (!passed) continue;
        anyNonDefaultPassed = true;
        final resolved = _resolveBranchDownstream(
          branch,
          eventData,
          activeVisiting,
          originSource,
        );
        if (!hsm.isRunning) return null;
        if (resolved != null) return resolved;
      }

      if (!anyNonDefaultPassed && defaultBranch != null) {
        return _resolveBranchDownstream(
          defaultBranch!,
          eventData,
          activeVisiting,
          originSource,
        );
      }
      return null;
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E>? _resolveBranchDownstream(
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    BaseState<S, E>? originSource,
  ) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      final downstream = target._resolveStaticChain(
        eventData,
        visiting,
        originSource,
      );
      if (downstream == null) return null;
      return _JunctionResolution(
        directChain: [branch, ...downstream.directChain!],
        initialChains: downstream.initialChains,
      );
    }

    // Hybrid A3 upward local transition through a junction (e.g. s12 -> J -> s1)
    // completes target without re-entering target's initial state.
    if (originSource != null &&
        branch.kind == .local &&
        branch.history == .none &&
        target is State<S, E> &&
        target.isAncestorOf(originSource)) {
      return _JunctionResolution(directChain: [branch]);
    }

    final downstream = _resolveStaticTarget(
      target,
      eventData,
      history: branch.history,
      visiting: visiting,
    );
    if (downstream == null) return null;
    return _JunctionResolution(
      directChain: [branch],
      initialChains: downstream.initialChains,
    );
  }

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    final resolution = _resolveStaticChain(eventData);
    if (resolution == null || !hsm.isRunning) return;
    final source = parent ?? this;
    source._runWithJunctionResolution(
      resolution,
      () => _executeJunctionChain(
        source,
        resolution.directChain!,
        kind: .local,
        eventData: eventData,
      ),
    );
  }
}

/// Pre-resolved static junction chains computed during Phase 1 lookahead so
/// Phase 2 execution never re-evaluates junction guards.
final class _JunctionResolution<S, E> {
  /// Direct outgoing junction segments when the transition target itself is a
  /// [JunctionState].
  final List<EventHandler<S, E>>? directChain;

  /// Pre-resolved chains for any [JunctionState] encountered along initial or
  /// history-default entry of the destination configuration.
  final Map<JunctionState<S, E>, List<EventHandler<S, E>>> initialChains;

  const _JunctionResolution({this.directChain, this.initialChains = const {}});
}

/// Statically validates a transition from [source] to [target], returning a
/// [_JunctionResolution] if all required junction paths succeed, or `null` if
/// the compound transition is disabled.
_JunctionResolution<S, E>? _resolveStaticTransition<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  EventData<E>? eventData,
) {
  // Hybrid A3 upward local transitions complete the enclosing region without
  // re-entering target's initial state.
  if (kind == .local &&
      history == .none &&
      target is State<S, E> &&
      target.isAncestorOf(source)) {
    return const _JunctionResolution();
  }
  if (target is JunctionState<S, E>) {
    return target._resolveStaticChain(eventData, null, source);
  }
  return _resolveStaticTarget(target, eventData, history: history);
}

_JunctionResolution<S, E>? _resolveStaticTarget<S, E>(
  BaseState<S, E> target,
  EventData<E>? eventData, {
  HistoryType history = .none,
  Set<BaseState<S, E>>? visiting,
}) => switch (target) {
  JunctionState<S, E>() => target._resolveStaticChain(eventData, visiting),
  ParallelState<S, E>() => _resolveParallelEntry(
    target,
    eventData,
    history,
    visiting,
  ),
  State<S, E>() =>
    target.isSimple
        ? const _JunctionResolution()
        : _resolveCompositeEntry(target, eventData, history, visiting),
  ChoiceState<S, E>() ||
  ForkState<S, E>() ||
  JoinState<S, E>() ||
  FinalState<S, E>() ||
  TerminateState<S, E>() => const _JunctionResolution(),
};

_JunctionResolution<S, E>? _resolveParallelEntry<S, E>(
  ParallelState<S, E> parallel,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
) {
  final regionHistory = history == .deep ? HistoryType.deep : HistoryType.none;
  Map<JunctionState<S, E>, List<EventHandler<S, E>>>? merged;
  for (final region in parallel._children) {
    final sub = _resolveStaticTarget(
      region,
      eventData,
      history: regionHistory,
      visiting: visiting,
    );
    if (!parallel.hsm.isRunning || sub == null) return null;
    if (sub.initialChains.isNotEmpty) {
      (merged ??= {}).addAll(sub.initialChains);
    }
  }
  return merged == null
      ? const _JunctionResolution()
      : _JunctionResolution(initialChains: merged);
}

_JunctionResolution<S, E>? _resolveCompositeEntry<S, E>(
  State<S, E> state,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
) {
  final entryTarget = _compositeStaticEntryTarget(state, history);
  if (entryTarget == null) return const _JunctionResolution();
  final (nextTarget, nextHistory) = entryTarget;

  if (nextTarget is JunctionState<S, E>) {
    final sub = nextTarget._resolveStaticChain(eventData, visiting);
    if (sub == null) return null;
    return _JunctionResolution(
      initialChains: {nextTarget: sub.directChain!, ...sub.initialChains},
    );
  }
  return _resolveStaticTarget(
    nextTarget,
    eventData,
    history: nextHistory,
    visiting: visiting,
  );
}

(BaseState<S, E>, HistoryType)? _compositeStaticEntryTarget<S, E>(
  State<S, E> state,
  HistoryType history,
) {
  if (history != .none && state._history != null) {
    return (
      state._history!,
      history == .deep ? HistoryType.deep : HistoryType.none,
    );
  }
  final historyDefault = switch (history) {
    .shallow => state.shallowHistoryDefault,
    .deep => state.deepHistoryDefault,
    .none => null,
  };
  if (historyDefault case (final target, _)) {
    return (target, HistoryType.none);
  }
  if (state.initialState case final initial?) {
    return (initial, HistoryType.none);
  }
  return null;
}
