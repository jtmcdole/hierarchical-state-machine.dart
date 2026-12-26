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
    TransitionKind? incomingKind,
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
          incomingKind,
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
          incomingKind,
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
    TransitionKind? incomingKind,
  ) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      final downstream = target._resolveStaticChain(
        eventData,
        visiting,
        originSource,
        incomingKind,
      );
      if (downstream == null) return null;
      return _JunctionResolution(
        directChain: [branch, ...downstream.directChain!],
        initialChains: downstream.initialChains,
      );
    }

    // Upward local transition through a junction (e.g. s12 -> J -> s1)
    // completes target without re-entering target's initial state.
    if (originSource != null &&
        branch.kind == .local &&
        branch.history == .none &&
        target is State<S, E> &&
        target.isAncestorOf(originSource)) {
      return _JunctionResolution(directChain: [branch]);
    }

    final effectiveSource = originSource ?? this;
    final effectiveKind =
        originSource != null && originSource.isAncestorOf(target)
        ? (incomingKind ?? branch.kind)
        : branch.kind;
    final downstream = _resolveTargetWithAncestors(
      effectiveSource,
      target,
      effectiveKind,
      branch.history,
      eventData,
      visiting,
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
    if (hsm._pendingJunctionChains?.remove(this) case final chain?) {
      _executeEnteredChain(chain, eventData);
      return;
    }
    final resolution = _resolveStaticChain(eventData, null, this);
    if (resolution == null || !hsm.isRunning) return;
    _runWithJunctionResolution(
      resolution,
      () => _executeEnteredChain(resolution.directChain!, eventData),
    );
  }

  void _executeEnteredChain(
    List<EventHandler<S, E>> chain,
    EventData<E>? eventData,
  ) {
    final finalHandler = chain.last;
    final finalTarget = finalHandler.target!;
    // Handle upward-local completion directly into this junction's parent
    // (e.g. Fork -> J -> parent (.local)) without double-exiting parent.
    if (parent case final State<S, E> p
        when finalHandler.kind == .local &&
            finalHandler.history == .none &&
            identical(finalTarget, p)) {
      hsm._notifyTransition(
        p,
        finalTarget,
        eventData?.event,
        eventData?.data,
        .local,
      );
      for (final segment in chain) {
        segment.action?.call(eventData?.event, eventData?.data);
        if (!hsm.isRunning || !p.isActive) return;
      }
      p._regionCompleted = true;
      p._completionDispatched = false;
      hsm._enqueueCompletion(p);
      return;
    }

    final source = parent ?? this;
    _executeJunctionChain(source, chain, kind: .local, eventData: eventData);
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
  EventData<E>? eventData, {
  int? startIndex,
}) {
  if (!source.hsm._hasStaticPseudostates) return const _JunctionResolution();

  // Upward local transitions complete the enclosing region without
  // re-entering target's initial state.
  if (kind == .local &&
      history == .none &&
      target is State<S, E> &&
      target.isAncestorOf(source)) {
    return const _JunctionResolution();
  }
  if (target is JunctionState<S, E>) {
    return target._resolveStaticChain(eventData, null, source, kind);
  }
  return _resolveTargetWithAncestors(
    source,
    target,
    kind,
    history,
    eventData,
    null,
    startIndex: startIndex,
  );
}

int _transitionStartIndex<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
) {
  final BaseState<S, E>? lca;
  if (kind == .local &&
      !identical(source, target) &&
      source.hasLineage(target)) {
    lca = source.isAncestorOf(target) ? source : target;
  } else {
    var found = lowestCommonAncestor(source, target);
    while (found is ParallelState<S, E> && !source.hasLineage(target)) {
      found = found.parent;
    }
    lca = found;
  }
  return lca == null ? 0 : lca.path.length;
}

bool _hasParallelAncestor<S, E>(List<BaseState<S, E>> path, int startIndex) {
  for (var i = startIndex; i < path.length - 1; i++) {
    if (path[i] is ParallelState<S, E>) return true;
  }
  return false;
}

bool _resolveEnteredParallelSiblings<S, E>(
  BaseState<S, E> target,
  int startIndex,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  Map<JunctionState<S, E>, List<EventHandler<S, E>>> chains,
) {
  final path = target.path;
  for (var i = startIndex; i < path.length - 1; i++) {
    if (path[i] case final ParallelState<S, E> parallel) {
      if (!_resolveUntargetedRegions(
        parallel,
        path[i + 1],
        eventData,
        visiting,
        chains,
      )) {
        return false;
      }
    }
  }
  return true;
}

bool _resolveUntargetedRegions<S, E>(
  ParallelState<S, E> parallel,
  BaseState<S, E> targetedRegion,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  Map<JunctionState<S, E>, List<EventHandler<S, E>>> chains,
) {
  for (final region in parallel._children) {
    if (identical(region, targetedRegion)) continue;
    final sub = _resolveStaticTarget(region, eventData, visiting: visiting);
    if (!parallel.hsm.isRunning || sub == null) return false;
    chains.addAll(sub.initialChains);
  }
  return true;
}

ParallelState<S, E>? _reenteringParallelLca<S, E>(
  List<BaseState<S, E>> path,
  int index,
) {
  if (index <= 0 || index >= path.length) return null;
  if (path[index - 1] case final ParallelState<S, E> lcaParallel
      when lcaParallel.isActive) {
    final targetRegion = path[index];
    for (final region in lcaParallel._children) {
      if (!identical(region, targetRegion) &&
          !region.isActive &&
          !lcaParallel._isArrivedAtJoin(region)) {
        return lcaParallel;
      }
    }
  }
  return null;
}

bool _resolveInactiveParallelSiblings<S, E>(
  ParallelState<S, E> parallel,
  BaseState<S, E> targetedRegion,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  Map<JunctionState<S, E>, List<EventHandler<S, E>>> chains,
) {
  for (final region in parallel._children) {
    if (identical(region, targetedRegion) ||
        region.isActive ||
        parallel._isArrivedAtJoin(region)) {
      continue;
    }
    final sub = _resolveStaticTarget(region, eventData, visiting: visiting);
    if (!parallel.hsm.isRunning || sub == null) return false;
    chains.addAll(sub.initialChains);
  }
  return true;
}

_JunctionResolution<S, E>? _resolveTargetWithAncestors<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting, {
  int? startIndex,
}) {
  final downstream = _resolveStaticTarget(
    target,
    eventData,
    history: history,
    visiting: visiting,
  );
  if (!source.hsm.isRunning || downstream == null) return null;

  final index = startIndex ?? _transitionStartIndex(source, target, kind);
  final lcaParallel = _reenteringParallelLca(target.path, index);
  if (!_hasParallelAncestor(target.path, index) && lcaParallel == null) {
    return downstream;
  }

  final chains = Map<JunctionState<S, E>, List<EventHandler<S, E>>>.of(
    downstream.initialChains,
  );
  if (lcaParallel != null &&
      !_resolveInactiveParallelSiblings(
        lcaParallel,
        target.path[index],
        eventData,
        visiting,
        chains,
      )) {
    return null;
  }
  if (!_resolveEnteredParallelSiblings(
    target,
    index,
    eventData,
    visiting,
    chains,
  )) {
    return null;
  }
  return chains.isEmpty
      ? const _JunctionResolution()
      : _JunctionResolution(initialChains: chains);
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
  ForkState<S, E>() => _resolveForkEntry(target, eventData, visiting),
  State<S, E>() =>
    target.isSimple
        ? const _JunctionResolution()
        : _resolveCompositeEntry(target, eventData, history, visiting),
  ChoiceState<S, E>() ||
  JoinState<S, E>() ||
  EntryPointState<S, E>() ||
  FinalState<S, E>() ||
  TerminateState<S, E>() => const _JunctionResolution(),
};

_JunctionResolution<S, E>? _resolveForkEntry<S, E>(
  ForkState<S, E> fork,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
) {
  final p = fork._targetsLca;
  if (p == null) return const _JunctionResolution();

  final activeVisiting = visiting ?? {};
  if (!activeVisiting.add(fork)) return null;
  try {
    final chains = <JunctionState<S, E>, List<EventHandler<S, E>>>{};
    final outerStart = fork.lca == null ? 0 : fork.lca!.path.length;
    if (!_resolveEnteredParallelSiblings(
      p,
      outerStart,
      eventData,
      activeVisiting,
      chains,
    )) {
      return null;
    }

    for (final region in p._children) {
      final branch = p._findTransitionForRegion(region, fork.children);
      if (!_resolveForkRegion(
        p,
        region,
        branch,
        eventData,
        activeVisiting,
        chains,
      )) {
        return null;
      }
    }
    return chains.isEmpty
        ? const _JunctionResolution()
        : _JunctionResolution(initialChains: chains);
  } finally {
    activeVisiting.remove(fork);
  }
}

bool _resolveForkRegion<S, E>(
  ParallelState<S, E> p,
  State<S, E> region,
  ForkTransition<S, E>? branch,
  EventData<E>? eventData,
  Set<BaseState<S, E>> visiting,
  Map<JunctionState<S, E>, List<EventHandler<S, E>>> chains,
) {
  if (branch == null) {
    final sub = _resolveStaticTarget(region, eventData, visiting: visiting);
    if (!p.hsm.isRunning || sub == null) return false;
    chains.addAll(sub.initialChains);
    return true;
  }

  final branchTarget = branch.target;
  if (!_resolveEnteredParallelSiblings(
    branchTarget,
    p.path.length,
    eventData,
    visiting,
    chains,
  )) {
    return false;
  }

  if (branchTarget is JunctionState<S, E>) {
    final sub = branchTarget._resolveStaticChain(
      eventData,
      visiting,
      branchTarget,
    );
    if (!p.hsm.isRunning || sub == null) return false;
    chains[branchTarget] = sub.directChain!;
    chains.addAll(sub.initialChains);
    return true;
  }

  final sub = _resolveStaticTarget(
    branchTarget,
    eventData,
    history: branch.history,
    visiting: visiting,
  );
  if (!p.hsm.isRunning || sub == null) return false;
  chains.addAll(sub.initialChains);
  return true;
}

_JunctionResolution<S, E>? _resolveParallelEntry<S, E>(
  ParallelState<S, E> parallel,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
) {
  final HistoryType regionHistory = history == .deep ? .deep : .none;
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
    final sub = nextTarget._resolveStaticChain(
      eventData,
      visiting,
      state,
      .local,
    );
    if (sub == null) return null;
    return _JunctionResolution(
      initialChains: {nextTarget: sub.directChain!, ...sub.initialChains},
    );
  }
  return _resolveTargetWithAncestors(
    state,
    nextTarget,
    .local,
    nextHistory,
    eventData,
    visiting,
    startIndex: state.path.length,
  );
}

(BaseState<S, E>, HistoryType)? _compositeStaticEntryTarget<S, E>(
  State<S, E> state,
  HistoryType history,
) {
  if (history != .none && state._history != null) {
    return (state._history!, history == .deep ? .deep : .none);
  }
  final historyDefault = switch (history) {
    .shallow => state.shallowHistoryDefault,
    .deep => state.deepHistoryDefault,
    .none => null,
  };
  if (historyDefault case (final target, _)) {
    return (target, .none);
  }
  if (state.initialState case final initial?) {
    return (initial, .none);
  }
  return null;
}
