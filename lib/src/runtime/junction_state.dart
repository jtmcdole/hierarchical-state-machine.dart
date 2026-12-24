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
  /// junction or entry-point resolutions) starting from this junction,
  /// returning `null` if every path fails its guard or dead-ends.
  _JunctionResolution<S, E>? _resolveStaticChain(
    EventData<E>? eventData, [
    Set<BaseState<S, E>>? visiting,
    BaseState<S, E>? originSource,
    TransitionKind? incomingKind,
    bool isEnteredAnchor = false,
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
          isEnteredAnchor: isEnteredAnchor,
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
          isEnteredAnchor: isEnteredAnchor,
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
    TransitionKind? incomingKind, {
    bool isEnteredAnchor = false,
  }) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      final downstream = target._resolveStaticChain(
        eventData,
        visiting,
        originSource,
        incomingKind,
        isEnteredAnchor,
      );
      if (downstream == null) return null;
      return _JunctionResolution<S, E>(
        directChain: [branch, ...downstream.directChain!],
        initialChains: downstream.initialChains,
        entryBranches: downstream.entryBranches,
        exitBranches: downstream.exitBranches,
      );
    }

    if (target is ExitPointState<S, E>) {
      if (originSource != null &&
          !identical(originSource, target.owner) &&
          !originSource.isDescendantOf(target.owner)) {
        return null;
      }
      final arrivingSource =
          originSource is State<S, E> &&
              originSource.isDescendantOf(target.owner)
          ? originSource
          : this;
      final downstream = target._resolveArrival(
        arrivingSource,
        eventData,
        visiting: visiting,
      );
      if (downstream == null) return null;
      return _JunctionResolution<S, E>(
        directChain: [branch],
        initialChains: downstream.initialChains,
        entryBranches: downstream.entryBranches,
        exitBranches: downstream.exitBranches,
      );
    }

    if (originSource != null &&
        branch.kind == .local &&
        target is State<S, E> &&
        isDescendantOf(target)) {
      final localRes = _resolveUpwardLocalBranch(
        branch,
        target,
        eventData,
        visiting,
        originSource,
        isEnteredAnchor: isEnteredAnchor,
      );
      if (localRes != null) return localRes.$1;
    }

    final anchor = originSource is EntryPointState<S, E>
        ? originSource.owner
        : originSource;
    final effectiveSource = anchor ?? this;
    final effectiveKind = anchor != null && anchor.isAncestorOf(target)
        ? (incomingKind ?? branch.kind)
        : branch.kind;
    final downstream = _resolveTargetWithAncestors(
      effectiveSource,
      target,
      effectiveKind,
      branch.history,
      eventData,
      visiting,
      startIndex:
          isEnteredAnchor &&
              anchor is ParallelState<S, E> &&
              anchor.isAncestorOf(target)
          ? anchor.path.length - 1
          : null,
    );
    if (downstream == null) return null;
    return _JunctionResolution<S, E>(
      directChain: [branch],
      initialChains: downstream.initialChains,
      entryBranches: downstream.entryBranches,
      exitBranches: downstream.exitBranches,
    );
  }

  /// Handles upward-local completion and region-scoped parallel history for
  /// entered junction branches. Returns `(resolution,)` when handled (with a
  /// `null` payload if static validation failed), or `null` to fall through.
  (_JunctionResolution<S, E>?,)? _resolveUpwardLocalBranch(
    EventHandler<S, E> branch,
    State<S, E> target,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    BaseState<S, E> originSource, {
    required bool isEnteredAnchor,
  }) {
    if (branch.history == .none) {
      if (target.isAncestorOf(originSource)) {
        return (_JunctionResolution<S, E>(directChain: [branch]),);
      }
      if (isEnteredAnchor && identical(target, originSource)) {
        if (target is ParallelState<S, E>) {
          return (
            _resolveEnteredParallelCompletionSiblings(
              target,
              branch,
              eventData,
              visiting,
            ),
          );
        }
        return (_JunctionResolution<S, E>(directChain: [branch]),);
      }
      return null;
    }
    if (!isEnteredAnchor || !target.isAncestorOf(originSource)) return null;
    final (historyTarget, regionHistory) = _enteredHistoryTarget(
      target,
      originSource,
      branch.history,
    );
    final downstream = _resolveStaticTarget(
      historyTarget,
      eventData,
      history: regionHistory,
      visiting: visiting,
    );
    if (downstream == null) return (null,);
    return (
      _JunctionResolution<S, E>(
        directChain: [branch],
        initialChains: downstream.initialChains,
        entryBranches: downstream.entryBranches,
        exitBranches: downstream.exitBranches,
      ),
    );
  }

  (BaseState<S, E>, HistoryType) _enteredHistoryTarget(
    State<S, E> target,
    BaseState<S, E> originSource,
    HistoryType history,
  ) {
    final HistoryType regionHistory = history == .deep ? .deep : .none;
    if (target is ParallelState<S, E>) {
      final region = path[target.path.length] as State<S, E>;
      final next = regionHistory != .none && region.isAncestorOf(originSource)
          ? originSource
          : region;
      return (next, regionHistory);
    }
    final next = history == .deep
        ? originSource
        : originSource.path[target.path.length];
    return (next, regionHistory);
  }

  _JunctionResolution<S, E>? _resolveEnteredParallelCompletionSiblings(
    ParallelState<S, E> parallel,
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    final targetSub = path[parallel.path.length] as State<S, E>;
    var merged = _JunctionResolution<S, E>(directChain: [branch]);
    for (final child in parallel._children) {
      if (identical(child, targetSub)) continue;
      final sub = _resolveStaticTarget(child, eventData, visiting: visiting);
      if (!hsm.isRunning || sub == null) return null;
      merged = merged._mergeNested(sub);
    }
    return merged;
  }

  /// Enters this junction directly from an [EntryPointState] or
  /// [ExitPointState] using [source] as the active anchor state.
  void _enterFromBorder(
    BaseState<S, E> source,
    TransitionKind kind,
    EventData<E>? eventData, {
    ActionFunction<E?, Object?>? incomingAction,
    bool fromEntryPoint = false,
    BaseState<S, E>? transitionSource,
    TransitionKind? overrideExitKind,
  }) {
    if (hsm._pendingJunctionChains?.remove(this) case final chain?) {
      _executeBorderChain(
        source,
        chain,
        kind: kind,
        eventData: eventData,
        incomingAction: incomingAction,
        fromEntryPoint: fromEntryPoint,
        transitionSource: transitionSource,
        overrideExitKind: overrideExitKind,
      );
      return;
    }
    final resolution = _resolveStaticChain(
      eventData,
      null,
      fromEntryPoint ? (transitionSource ?? source) : source,
      kind,
    );
    if (resolution == null || !hsm.isRunning) return;
    _runWithResolution(
      resolution,
      () => _executeBorderChain(
        source,
        resolution.directChain!,
        kind: kind,
        eventData: eventData,
        incomingAction: incomingAction,
        fromEntryPoint: fromEntryPoint,
        transitionSource: transitionSource,
        overrideExitKind: overrideExitKind,
      ),
    );
  }

  void _executeBorderChain(
    BaseState<S, E> source,
    List<EventHandler<S, E>> chain, {
    required TransitionKind kind,
    required EventData<E>? eventData,
    ActionFunction<E?, Object?>? incomingAction,
    required bool fromEntryPoint,
    BaseState<S, E>? transitionSource,
    TransitionKind? overrideExitKind,
  }) {
    final finalHandler = chain.last;
    if (fromEntryPoint &&
        source is State<S, E> &&
        finalHandler.kind == .local &&
        identical(finalHandler.target, source) &&
        isDescendantOf(source)) {
      _finishEnteredRegionLocal(
        source,
        chain,
        finalHandler.history,
        eventData,
        incomingAction: incomingAction,
        transitionSource: transitionSource,
      );
      return;
    }
    _executeJunctionChain(
      source,
      chain,
      kind: kind,
      eventData: eventData,
      action: incomingAction,
      transitionSource: transitionSource,
      overrideExitKind: overrideExitKind,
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
    final resolution = _resolveStaticChain(eventData, null, this, .local, true);
    if (resolution == null || !hsm.isRunning) return;
    _runWithResolution(
      resolution,
      () => _executeEnteredChain(resolution.directChain!, eventData),
    );
  }

  void _executeEnteredChain(
    List<EventHandler<S, E>> chain,
    EventData<E>? eventData, {
    BaseState<S, E>? source,
    ActionFunction<E?, Object?>? incomingAction,
  }) {
    final finalHandler = chain.last;
    final finalTarget = finalHandler.target!;
    final anchor = source ?? parent;
    if (finalHandler.kind == .local &&
        finalTarget is State<S, E> &&
        isDescendantOf(finalTarget)) {
      if (identical(finalTarget, anchor)) {
        _finishEnteredRegionLocal(
          finalTarget,
          chain,
          finalHandler.history,
          eventData,
          incomingAction: incomingAction,
        );
        return;
      }
      if (finalTarget is ParallelState<S, E>) {
        final region = path[finalTarget.path.length] as State<S, E>;
        _finishEnteredRegionLocal(
          finalTarget,
          chain,
          finalHandler.history,
          eventData,
          incomingAction: incomingAction,
          exitRegion: anchor != null && region.isAncestorOf(anchor)
              ? region
              : null,
        );
        return;
      }
    }

    final origin = anchor ?? this;
    _executeJunctionChain(
      origin,
      chain,
      kind: .local,
      eventData: eventData,
      action: incomingAction,
    );
  }

  void _finishEnteredRegionLocal(
    State<S, E> target,
    List<EventHandler<S, E>> chain,
    HistoryType history,
    EventData<E>? eventData, {
    ActionFunction<E?, Object?>? incomingAction,
    BaseState<S, E>? transitionSource,
    State<S, E>? exitRegion,
  }) {
    if (history == .none) {
      _completeEnteredRegion(
        target,
        chain,
        eventData,
        incomingAction: incomingAction,
        transitionSource: transitionSource,
        exitRegion: exitRegion,
      );
      return;
    }
    _restoreEnteredRegionHistory(
      target,
      chain,
      history,
      eventData,
      incomingAction: incomingAction,
      transitionSource: transitionSource,
      exitRegion: exitRegion,
    );
  }

  void _completeEnteredRegion(
    State<S, E> target,
    List<EventHandler<S, E>> chain,
    EventData<E>? eventData, {
    ActionFunction<E?, Object?>? incomingAction,
    BaseState<S, E>? transitionSource,
    State<S, E>? exitRegion,
  }) {
    final completingState =
        target is ParallelState<S, E> && isDescendantOf(target)
        ? path[target.path.length] as State<S, E>
        : target;
    hsm._notifyTransition(
      transitionSource ?? this,
      target,
      eventData?.event,
      eventData?.data,
      .local,
    );
    if (!hsm.isRunning) return;
    if (exitRegion != null) {
      _exitToLca(exitRegion, exitRegion.path);
      if (!hsm.isRunning || !completingState.isActive) return;
    }
    incomingAction?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning || !completingState.isActive) return;
    for (final segment in chain) {
      segment.action?.call(eventData?.event, eventData?.data);
      if (!hsm.isRunning || !completingState.isActive) return;
    }
    completingState._regionCompleted = true;
    completingState._completionDispatched = false;
    hsm._enqueueCompletion(completingState);
  }

  void _restoreEnteredRegionHistory(
    State<S, E> target,
    List<EventHandler<S, E>> chain,
    HistoryType history,
    EventData<E>? eventData, {
    ActionFunction<E?, Object?>? incomingAction,
    BaseState<S, E>? transitionSource,
    State<S, E>? exitRegion,
  }) {
    hsm._notifyTransition(
      transitionSource ?? this,
      target,
      eventData?.event,
      eventData?.data,
      .local,
    );
    if (!hsm.isRunning) return;
    if (exitRegion != null) {
      _exitToLca(exitRegion, exitRegion.path);
      if (!hsm.isRunning || !target.isActive) return;
    }
    incomingAction?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning || !target.isActive) return;
    for (final segment in chain) {
      segment.action?.call(eventData?.event, eventData?.data);
      if (!hsm.isRunning || !target.isActive) return;
    }
    if (target is ParallelState<S, E> && isDescendantOf(target)) {
      _enterEnteredRegionLocal(
        path[target.path.length] as State<S, E>,
        this,
        target,
        history,
        eventData: eventData,
      );
      return;
    }
    _enterEnteredRegionLocal(
      target,
      this,
      target,
      history,
      eventData: eventData,
    );
  }
}

/// Pre-resolved static chains and border-point selections computed during
/// Phase 1 lookahead so Phase 2 execution never re-evaluates static guards.
final class _JunctionResolution<S, E> {
  final List<EventHandler<S, E>>? directChain;
  final Map<JunctionState<S, E>, List<EventHandler<S, E>>> initialChains;
  final Map<EntryPointState<S, E>, EventHandler<S, E>> entryBranches;
  final Map<ExitPointState<S, E>, EventHandler<S, E>> exitBranches;

  const _JunctionResolution({
    this.directChain,
    this.initialChains = const {},
    this.entryBranches = const {},
    this.exitBranches = const {},
  });

  bool get _isEmpty =>
      directChain == null &&
      initialChains.isEmpty &&
      entryBranches.isEmpty &&
      exitBranches.isEmpty;

  _JunctionResolution<S, E> _mergeNested(_JunctionResolution<S, E> other) {
    final chains = other.initialChains.isEmpty
        ? initialChains
        : {...initialChains, ...other.initialChains};
    final entries = other.entryBranches.isEmpty
        ? entryBranches
        : {...entryBranches, ...other.entryBranches};
    final exits = other.exitBranches.isEmpty
        ? exitBranches
        : {...exitBranches, ...other.exitBranches};
    return _JunctionResolution<S, E>(
      directChain: directChain,
      initialChains: chains,
      entryBranches: entries,
      exitBranches: exits,
    );
  }
}

_JunctionResolution<S, E>? _resolveStaticTransition<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  EventData<E>? eventData, {
  int? startIndex,
}) {
  if (!source.hsm._hasStaticPseudostates) return const _JunctionResolution();

  if (target is ExitPointState<S, E>) {
    return target._resolveArrival(source, eventData);
  }

  // Direct sibling simple-leaf fast path (no ParallelState exited or entered).
  if (kind == .external &&
      history == .none &&
      source is State<S, E> &&
      source.isSimple &&
      target is State<S, E> &&
      target.isSimple &&
      source.parent != null &&
      identical(source.parent, target.parent) &&
      source.parent is! ParallelState<S, E>) {
    return const _JunctionResolution();
  }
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
  final geometryTarget = target is EntryPointState<S, E>
      ? target.owner
      : target;
  final BaseState<S, E>? lca;
  if (kind == .local &&
      !identical(source, geometryTarget) &&
      source.hasLineage(geometryTarget)) {
    lca = source.isAncestorOf(geometryTarget) ? source : geometryTarget;
  } else {
    var found = lowestCommonAncestor(source, geometryTarget);
    while (found is ParallelState<S, E> && !source.hasLineage(geometryTarget)) {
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
  Map<EntryPointState<S, E>, EventHandler<S, E>> entries,
  Map<ExitPointState<S, E>, EventHandler<S, E>> exits,
) {
  final path = target.path;
  for (var i = startIndex; i < path.length - 1; i++) {
    if (path[i] case final ParallelState<S, E> parallel) {
      if (path[i + 1] is EntryPointState<S, E>) continue;
      if (!_resolveUntargetedRegions(
        parallel,
        path[i + 1],
        eventData,
        visiting,
        chains,
        entries,
        exits,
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
  Map<EntryPointState<S, E>, EventHandler<S, E>> entries,
  Map<ExitPointState<S, E>, EventHandler<S, E>> exits,
) {
  for (final region in parallel._children) {
    if (identical(region, targetedRegion)) continue;
    final sub = _resolveStaticTarget(region, eventData, visiting: visiting);
    if (!parallel.hsm.isRunning || sub == null) return false;
    chains.addAll(sub.initialChains);
    entries.addAll(sub.entryBranches);
    exits.addAll(sub.exitBranches);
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
  Map<EntryPointState<S, E>, EventHandler<S, E>> entries,
  Map<ExitPointState<S, E>, EventHandler<S, E>> exits,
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
    entries.addAll(sub.entryBranches);
    exits.addAll(sub.exitBranches);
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
  final entries = Map<EntryPointState<S, E>, EventHandler<S, E>>.of(
    downstream.entryBranches,
  );
  final exits = Map<ExitPointState<S, E>, EventHandler<S, E>>.of(
    downstream.exitBranches,
  );

  if (lcaParallel != null &&
      !_resolveInactiveParallelSiblings(
        lcaParallel,
        target.path[index],
        eventData,
        visiting,
        chains,
        entries,
        exits,
      )) {
    return null;
  }
  if (!_resolveEnteredParallelSiblings(
    target,
    index,
    eventData,
    visiting,
    chains,
    entries,
    exits,
  )) {
    return null;
  }
  return _JunctionResolution<S, E>(
    initialChains: chains,
    entryBranches: entries,
    exitBranches: exits,
  );
}

_JunctionResolution<S, E>? _resolveStaticTarget<S, E>(
  BaseState<S, E> target,
  EventData<E>? eventData, {
  HistoryType history = .none,
  Set<BaseState<S, E>>? visiting,
}) => switch (target) {
  EntryPointState<S, E>() => target._resolveStaticEntry(eventData, visiting),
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
  ExitPointState<S, E>() ||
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
    final entries = <EntryPointState<S, E>, EventHandler<S, E>>{};
    final exits = <ExitPointState<S, E>, EventHandler<S, E>>{};
    final outerStart = fork.lca == null ? 0 : fork.lca!.path.length;
    if (!_resolveEnteredParallelSiblings(
      p,
      outerStart,
      eventData,
      activeVisiting,
      chains,
      entries,
      exits,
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
        entries,
        exits,
      )) {
        return null;
      }
    }
    return _JunctionResolution<S, E>(
      initialChains: chains,
      entryBranches: entries,
      exitBranches: exits,
    );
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
  Map<EntryPointState<S, E>, EventHandler<S, E>> entries,
  Map<ExitPointState<S, E>, EventHandler<S, E>> exits,
) {
  if (branch == null) {
    final sub = _resolveStaticTarget(region, eventData, visiting: visiting);
    if (!p.hsm.isRunning || sub == null) return false;
    chains.addAll(sub.initialChains);
    entries.addAll(sub.entryBranches);
    exits.addAll(sub.exitBranches);
    return true;
  }

  final branchTarget = branch.target;
  if (!_resolveEnteredParallelSiblings(
    branchTarget,
    p.path.length,
    eventData,
    visiting,
    chains,
    entries,
    exits,
  )) {
    return false;
  }

  if (branchTarget is JunctionState<S, E>) {
    final sub = branchTarget._resolveStaticChain(
      eventData,
      visiting,
      branchTarget,
      .local,
      true,
    );
    if (!p.hsm.isRunning || sub == null) return false;
    chains[branchTarget] = sub.directChain!;
    chains.addAll(sub.initialChains);
    entries.addAll(sub.entryBranches);
    exits.addAll(sub.exitBranches);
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
  entries.addAll(sub.entryBranches);
  exits.addAll(sub.exitBranches);
  return true;
}

_JunctionResolution<S, E>? _resolveParallelEntry<S, E>(
  ParallelState<S, E> parallel,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
) {
  final HistoryType regionHistory = history == .deep ? .deep : .none;
  var merged = _JunctionResolution<S, E>();
  for (final region in parallel._children) {
    final sub = _resolveStaticTarget(
      region,
      eventData,
      history: regionHistory,
      visiting: visiting,
    );
    if (!parallel.hsm.isRunning || sub == null) return null;
    merged = merged._mergeNested(sub);
  }
  return merged;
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
      true,
    );
    if (sub == null) return null;
    return _JunctionResolution<S, E>(
      initialChains: {nextTarget: sub.directChain!, ...sub.initialChains},
      entryBranches: sub.entryBranches,
      exitBranches: sub.exitBranches,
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
