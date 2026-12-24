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
  /// junction or border-point resolutions) starting from this junction,
  /// returning `null` if every path fails its guard or dead-ends.
  _JunctionResolution<S, E>? _resolveStaticChain(
    EventData<E>? eventData, [
    Set<BaseState<S, E>>? visiting,
    BaseState<S, E>? originSource,
    TransitionKind? incomingKind,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ]) {
    return _resolveStaticChainInternal(
      eventData,
      visiting,
      originSource,
      incomingKind,
      tentative,
      accept,
    );
  }

  _JunctionResolution<S, E>? _resolveStaticChainInternal(
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    BaseState<S, E>? originSource,
    TransitionKind? incomingKind,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept, {
    bool isEnteredAnchor = false,
  }) {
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
          tentative,
          accept,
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
          tentative,
          accept,
          isEnteredAnchor: isEnteredAnchor,
        );
      }
      return null;
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E> _prependBranch(
    EventHandler<S, E> branch,
    _JunctionResolution<S, E> downstream,
  ) => _JunctionResolution<S, E>(
    directChain: [branch, ...downstream.directChain!],
    initialChains: downstream.initialChains,
    entryBranches: downstream.entryBranches,
    exitBranches: downstream.exitBranches,
    exitPointArrival: downstream.exitPointArrival,
    hasDomain: downstream.hasDomain,
    transitionDomain: downstream.transitionDomain,
  );

  _JunctionResolution<S, E> _wrapDirectBranch(
    EventHandler<S, E> branch,
    _JunctionResolution<S, E> downstream,
  ) => _JunctionResolution<S, E>(
    directChain: [branch],
    initialChains: downstream.initialChains,
    entryBranches: downstream.entryBranches,
    exitBranches: downstream.exitBranches,
    exitPointArrival: downstream.exitPointArrival,
    hasDomain: downstream.hasDomain,
    transitionDomain: downstream.transitionDomain,
  );

  _JunctionResolution<S, E>? _resolveBranchDownstream(
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    BaseState<S, E>? originSource,
    TransitionKind? incomingKind,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept, {
    bool isEnteredAnchor = false,
  }) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      return target
          ._resolveStaticChainInternal(
            eventData,
            visiting,
            originSource,
            incomingKind,
            tentative,
            accept == null
                ? null
                : (downstream, nextT) =>
                      accept(_prependBranch(branch, downstream), nextT),
            isEnteredAnchor: isEnteredAnchor,
          )
          ?._transformIfNullAccept(accept, (d) => _prependBranch(branch, d));
    }

    if (target is ExitPointState<S, E>) {
      return _resolveExitPointBranch(
        branch,
        target,
        eventData,
        visiting,
        originSource,
        tentative,
        accept,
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
        tentative,
        accept,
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
    return _resolveTargetWithAncestors<S, E>(
      effectiveSource,
      target,
      effectiveKind,
      branch.history,
      eventData,
      visiting,
      tentative,
      startIndex:
          isEnteredAnchor &&
              anchor is ParallelState<S, E> &&
              anchor.isAncestorOf(target)
          ? anchor.path.length - 1
          : null,
      accept: accept == null
          ? null
          : (downstream, nextT) =>
                accept(_wrapDirectBranch(branch, downstream), nextT),
    )?._transformIfNullAccept(accept, (d) => _wrapDirectBranch(branch, d));
  }

  /// Handles upward-local completion and region-scoped parallel history for
  /// entered junction branches. Returns `(resolution,)` when handled (with a
  /// `null` payload if static validation failed), or `null` to fall through.
  (_JunctionResolution<S, E>?,)? _resolveUpwardLocalBranch(
    EventHandler<S, E> branch,
    State<S, E> target,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    BaseState<S, E> originSource,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept, {
    required bool isEnteredAnchor,
  }) {
    if (branch.history == .none) {
      if (target.isAncestorOf(originSource)) {
        return (
          _emitResolution(
            _JunctionResolution<S, E>(
              directChain: [branch],
              hasDomain: true,
              transitionDomain: target,
            ),
            tentative,
            accept,
          ),
        );
      }
      if (isEnteredAnchor && identical(target, originSource)) {
        if (target is ParallelState<S, E>) {
          return (
            _resolveEnteredParallelCompletionSiblings(
              target,
              branch,
              eventData,
              visiting,
              tentative,
              accept,
            ),
          );
        }
        return (
          _emitResolution(
            _JunctionResolution<S, E>(
              directChain: [branch],
              hasDomain: true,
              transitionDomain: target,
            ),
            tentative,
            accept,
          ),
        );
      }
      return null;
    }
    if (!isEnteredAnchor || !target.isAncestorOf(originSource)) return null;
    final (historyTarget, regionHistory) = _enteredHistoryTarget(
      target,
      originSource,
      branch.history,
    );
    return (
      _resolveStaticTarget<S, E>(
        historyTarget,
        eventData,
        history: regionHistory,
        visiting: visiting,
        tentative: tentative,
        accept: accept == null
            ? null
            : (downstream, nextT) =>
                  accept(_wrapDirectBranch(branch, downstream), nextT),
      )?._transformIfNullAccept(accept, (d) => _wrapDirectBranch(branch, d)),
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
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ) {
    final targetSub = path[parallel.path.length] as State<S, E>;
    final specs = <_RegionEntrySpec<S, E>>[
      for (final child in parallel._children)
        if (!identical(child, targetSub))
          (
            target: child,
            history: .none,
            isExplicit: false,
            startIndex: child.path.length,
            originSource: null,
          ),
    ];
    return parallel
        ._resolveConcurrentEntry(
          specs,
          eventData,
          visiting,
          tentative,
          accept == null
              ? null
              : (sub, nextT) => accept(_wrapDirectBranch(branch, sub), nextT),
        )
        ?._transformIfNullAccept(accept, (s) => _wrapDirectBranch(branch, s));
  }

  _JunctionResolution<S, E>? _resolveExitPointBranch(
    EventHandler<S, E> branch,
    ExitPointState<S, E> target,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    BaseState<S, E>? originSource,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ) {
    if (originSource != null &&
        !identical(originSource, target.owner) &&
        !originSource.isDescendantOf(target.owner)) {
      return null;
    }
    final arrivingSource =
        originSource is State<S, E> && originSource.isDescendantOf(target.owner)
        ? originSource
        : this;
    return target
        ._resolveArrival(
          arrivingSource,
          eventData,
          visiting: visiting,
          tentative: tentative,
          accept: accept == null
              ? null
              : (downstream, nextT) => accept(
                  _wrapDirectBranch(
                    branch,
                    downstream,
                  )._withDomain(target.owner),
                  nextT,
                ),
        )
        ?._transformIfNullAccept(
          accept,
          (d) => _wrapDirectBranch(branch, d)._withDomain(target.owner),
        );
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
    final lastJunction = chain.length >= 2
        ? chain[chain.length - 2].target
        : this;
    _executeJunctionChain(
      source,
      chain,
      kind: kind,
      eventData: eventData,
      action: incomingAction,
      transitionSource: transitionSource,
      arrivingVertex: lastJunction,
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
    final resolution = _resolveStaticChain(eventData, null, this);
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
    final lastJunction = chain.length >= 2
        ? chain[chain.length - 2].target
        : this;
    _executeJunctionChain(
      origin,
      chain,
      kind: .local,
      eventData: eventData,
      action: incomingAction,
      arrivingVertex: lastJunction,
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
  /// Direct outgoing junction segments when the transition target itself is a
  /// [JunctionState].
  final List<EventHandler<S, E>>? directChain;

  /// Pre-resolved chains for any [JunctionState] encountered along initial,
  /// history-default, fork, or border-point entry of the destination.
  final Map<JunctionState<S, E>, List<EventHandler<S, E>>> initialChains;

  /// Pre-selected outgoing branches for composite [EntryPointState]s visited
  /// during static lookahead.
  final Map<EntryPointState<S, E>, EventHandler<S, E>> entryBranches;

  /// Pre-selected outgoing branches for [ExitPointState]s firing during static
  /// lookahead.
  final Map<ExitPointState<S, E>, EventHandler<S, E>> exitBranches;

  /// Arrival metadata when the transition terminates at an [ExitPointState].
  final _ExitPointArrival<S, E>? exitPointArrival;

  /// Whether [transitionDomain] was explicitly folded from one or more
  /// resolved compound/nested segments (`null` [transitionDomain] with
  /// `hasDomain: true` means above root, i.e., full-machine exit).
  final bool hasDomain;

  /// Shallowest enclosing state left unexited across all resolved segments,
  /// enabling O(1) orthogonal conflict detection in [ParallelState].
  final BaseState<S, E>? transitionDomain;

  const _JunctionResolution({
    this.directChain,
    this.initialChains = const {},
    this.entryBranches = const {},
    this.exitBranches = const {},
    this.exitPointArrival,
    this.hasDomain = false,
    this.transitionDomain,
  });
}

extension _JunctionResolutionX<S, E> on _JunctionResolution<S, E> {
  _JunctionResolution<S, E> _withDomain(BaseState<S, E>? domain) =>
      _JunctionResolution<S, E>(
        directChain: directChain,
        initialChains: initialChains,
        entryBranches: entryBranches,
        exitBranches: exitBranches,
        exitPointArrival: exitPointArrival,
        hasDomain: true,
        transitionDomain: hasDomain
            ? _shallowestState(transitionDomain, domain)
            : domain,
      );

  _JunctionResolution<S, E> _withDomainIfNullAccept(
    _ResolutionAccept<S, E>? accept,
    BaseState<S, E>? domain,
  ) => accept == null ? _withDomain(domain) : this;

  _JunctionResolution<S, E> _transformIfNullAccept(
    _ResolutionAccept<S, E>? accept,
    _JunctionResolution<S, E> Function(_JunctionResolution<S, E>) fn,
  ) => accept == null ? fn(this) : this;

  bool get _isEmpty =>
      directChain == null &&
      initialChains.isEmpty &&
      entryBranches.isEmpty &&
      exitBranches.isEmpty &&
      exitPointArrival == null &&
      !hasDomain;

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
    final mergedHasDomain = hasDomain || other.hasDomain;
    final BaseState<S, E>? mergedDomain;
    if (hasDomain && other.hasDomain) {
      mergedDomain = _shallowestState(transitionDomain, other.transitionDomain);
    } else {
      mergedDomain = hasDomain ? transitionDomain : other.transitionDomain;
    }
    return _JunctionResolution<S, E>(
      directChain: directChain,
      initialChains: chains,
      entryBranches: entries,
      exitBranches: exits,
      exitPointArrival: _mergeExitPointArrivals(
        exitPointArrival,
        other.exitPointArrival,
      ),
      hasDomain: mergedHasDomain,
      transitionDomain: mergedDomain,
    );
  }
}

/// Continuation invoked by static resolvers when a [ParallelState] needs
/// backtracking across coupled orthogonal regions (PSSM §8.5.7.2).
typedef _ResolutionAccept<S, E> =
    _JunctionResolution<S, E>? Function(
      _JunctionResolution<S, E> resolution,
      _TentativeArrivals<S, E>? tentative,
    );

_JunctionResolution<S, E>? _emitResolution<S, E>(
  _JunctionResolution<S, E> res,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) => accept == null ? res : accept(res, tentative);

_TentativeArrivals<S, E> _withTentativePark<S, E>(
  _TentativeArrivals<S, E>? tentative,
  ExitPointState<S, E> exitPoint,
  State<S, E> region,
) {
  final next = tentative != null
      ? _cloneTentative(tentative)
      : <ExitPointState<S, E>, Set<State<S, E>>>{};
  _recordTentativeParkOnMap(next, exitPoint, region);
  return next;
}

void _recordTentativeParkOnMap<S, E>(
  _TentativeArrivals<S, E> map,
  ExitPointState<S, E> exitPoint,
  State<S, E> region,
) {
  if (exitPoint.owner case final ParallelState<S, E> parallel) {
    _pruneRegionFromParallelBarriersOnMap(
      map,
      parallel,
      region,
      skip: exitPoint,
    );
  }
  (map[exitPoint] ??= {...exitPoint._arrivedRegions}).add(region);
}

void _clearTentativeBarrierOnMap<S, E>(
  _TentativeArrivals<S, E> map,
  ExitPointState<S, E> ep,
) {
  if (ep._arrivedRegions.isEmpty) {
    map.remove(ep);
  } else {
    map[ep] = {};
  }
}

_TentativeArrivals<S, E> _withoutTentativeBarrier<S, E>(
  _TentativeArrivals<S, E>? tentative,
  ExitPointState<S, E> exitPoint,
) {
  final next = tentative != null
      ? _cloneTentative(tentative)
      : <ExitPointState<S, E>, Set<State<S, E>>>{};
  if (exitPoint.owner case final ParallelState<S, E> parallel) {
    _clearActiveParallelBarriersOnMap(next, parallel);
  } else {
    _clearTentativeBarrierOnMap(next, exitPoint);
  }
  return next;
}

_TentativeArrivals<S, E>? _seedExitedBarriers<S, E>(
  BaseState<S, E> source,
  List<BaseState<S, E>> nextPath,
  int startIndex,
  _TentativeArrivals<S, E>? tentative,
) {
  if (!source.hsm._hasSynchronizingExitPoints) return tentative;
  final lca = startIndex > 0 ? nextPath[startIndex - 1] : null;
  if (lca != null && !lca.isActive) return tentative;
  final next = tentative != null
      ? _cloneTentative(tentative)
      : <ExitPointState<S, E>, Set<State<S, E>>>{};
  switch (lca) {
    case null:
      _clearActiveParallelBarriersOnMap(next, source.hsm._root);
    case ParallelState<S, E>():
      _seedExitedParallelLca(next, lca, nextPath);
    case State<S, E>():
      if (lca.active case final activeChild?) {
        _clearActiveParallelBarriersOnMap(next, activeChild);
      }
    default:
      break;
  }
  return next.isEmpty && tentative == null ? null : next;
}

void _seedExitedParallelLca<S, E>(
  _TentativeArrivals<S, E> map,
  ParallelState<S, E> lca,
  List<BaseState<S, E>> nextPath,
) {
  final regionIndex = lca.path.length;
  if (regionIndex < nextPath.length &&
      nextPath[regionIndex] is! EntryPointState<S, E>) {
    if (nextPath[regionIndex] case final State<S, E> region) {
      _clearActiveParallelBarriersOnMap(map, region);
    }
    return;
  }
  _clearActiveParallelBarriersOnMap(map, lca);
}

void _clearActiveParallelBarriersOnMap<S, E>(
  _TentativeArrivals<S, E> map,
  State<S, E> state,
) {
  if (state is ParallelState<S, E>) {
    for (final ep in state._exitPoints.values) {
      if (ep.isSynchronizing) _clearTentativeBarrierOnMap(map, ep);
    }
    for (final region in state._children) {
      if (region.isActive) {
        _clearActiveParallelBarriersOnMap(map, region);
      }
    }
    return;
  }
  if (state.active case final activeChild?) {
    _clearActiveParallelBarriersOnMap(map, activeChild);
  }
}

void _pruneRegionFromParallelBarriersOnMap<S, E>(
  _TentativeArrivals<S, E> map,
  ParallelState<S, E> parallel,
  State<S, E> region, {
  ExitPointState<S, E>? skip,
}) {
  for (final ep in parallel._exitPoints.values) {
    if (!ep.isSynchronizing || identical(ep, skip)) continue;
    final current = map.containsKey(ep) ? map[ep]! : ep._arrivedRegions;
    if (current.contains(region)) {
      final updated = {...current}..remove(region);
      if (updated.length == ep._arrivedRegions.length &&
          updated.containsAll(ep._arrivedRegions)) {
        map.remove(ep);
      } else {
        map[ep] = updated;
      }
    }
  }
}

_ExitPointArrival<S, E>? _mergeExitPointArrivals<S, E>(
  _ExitPointArrival<S, E>? first,
  _ExitPointArrival<S, E>? second,
) {
  if (first == null) return second;
  if (second == null) return first;
  final exitedOwners = Set<State<S, E>>.identity();
  _collectExitedOwners(first, exitedOwners);
  _collectExitedOwners(second, exitedOwners);
  final kept = <_ExitPointArrival<S, E>>[];
  _collectSurvivingArrivals(first, exitedOwners, kept);
  _collectSurvivingArrivals(second, exitedOwners, kept);
  _ExitPointArrival<S, E>? tail;
  for (var i = kept.length - 1; i >= 0; i--) {
    final node = kept[i];
    tail = _ExitPointArrival<S, E>(
      exitPoint: node.exitPoint,
      region: node.region,
      selectedBranch: node.selectedBranch,
      next: tail,
    );
  }
  return tail;
}

void _collectExitedOwners<S, E>(
  _ExitPointArrival<S, E>? head,
  Set<State<S, E>> out,
) {
  for (_ExitPointArrival<S, E>? cur = head; cur != null; cur = cur.next) {
    if (cur.isFinal) out.add(cur.exitPoint.owner);
  }
}

void _collectSurvivingArrivals<S, E>(
  _ExitPointArrival<S, E>? head,
  Set<State<S, E>> exitedOwners,
  List<_ExitPointArrival<S, E>> out,
) {
  for (_ExitPointArrival<S, E>? cur = head; cur != null; cur = cur.next) {
    final owner = cur.exitPoint.owner;
    if (!cur.isFinal &&
        exitedOwners.any(
          (o) => identical(owner, o) || owner.isDescendantOf(o),
        )) {
      continue;
    }
    out.add(cur);
  }
}

/// Returns the shallower of [a] and [b] in the state hierarchy (`null`
/// represents above-root and is strictly shallower than every state).
BaseState<S, E>? _shallowestState<S, E>(
  BaseState<S, E>? a,
  BaseState<S, E>? b,
) {
  if (a == null || b == null) return null;
  return a.path.length <= b.path.length ? a : b;
}

/// Computes the transition domain (enclosing unexited state) of a single
/// resolved transition edge for O(1) orthogonal conflict detection.
BaseState<S, E>? _edgeDomain<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  BaseState<S, E>? lca,
) {
  if (target is ExitPointState<S, E>) return target.owner;
  var domain = lca;
  if (target is ForkState<S, E>) {
    domain = _shallowestState(domain, target.lca);
  }
  if (domain != null &&
      identical(domain, target) &&
      !(kind == .local && history == .none)) {
    domain = domain.parent;
  }
  return domain;
}

/// Computes the transition domain of a compound static junction [chain]
/// originating from [source] with [incomingKind].
BaseState<S, E>? _compoundTransitionDomain<S, E>(
  BaseState<S, E> source,
  List<EventHandler<S, E>> chain,
  TransitionKind incomingKind,
) {
  final finalHandler = chain.last;
  final finalTarget = finalHandler.target!;
  if (finalTarget is ExitPointState<S, E>) return finalTarget.owner;
  final (compoundKind, compoundLca) = source._compoundJunctionGeometry(
    source,
    chain,
    incomingKind,
  );
  return _edgeDomain(
    source,
    finalTarget,
    compoundKind,
    finalHandler.history,
    compoundLca,
  );
}

/// Statically validates a transition from [source] to [target], returning a
/// [_JunctionResolution] if all required static paths succeed, or `null` if
/// the compound transition is disabled.
_JunctionResolution<S, E>? _resolveStaticTransition<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  EventData<E>? eventData, {
  int? startIndex,
  _TentativeArrivals<S, E>? tentative,
}) {
  if (!source.hsm._hasStaticPseudostates) return const _JunctionResolution();

  if (target is ExitPointState<S, E>) {
    return target._resolveArrival(source, eventData, tentative: tentative);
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

  // Upward local transitions complete the enclosing region without
  // re-entering target's initial state.
  if (kind == .local &&
      history == .none &&
      target is State<S, E> &&
      target.isAncestorOf(source)) {
    return const _JunctionResolution();
  }
  if (target is JunctionState<S, E>) {
    return target._resolveStaticChain(eventData, null, source, kind, tentative);
  }
  return _resolveTargetWithAncestors(
    source,
    target,
    kind,
    history,
    eventData,
    null,
    tentative,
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

int _nextEnteredParallelIndex<S, E>(
  List<BaseState<S, E>> path,
  int startIndex,
) {
  for (var i = startIndex; i < path.length - 1; i++) {
    if (path[i] is ParallelState<S, E> &&
        path[i + 1] is! EntryPointState<S, E>) {
      return i;
    }
  }
  return -1;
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
          !lcaParallel._isArrivedAtBarrier(region)) {
        return lcaParallel;
      }
    }
  }
  return null;
}

_JunctionResolution<S, E>? _resolveTargetWithAncestors<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind kind,
  HistoryType history,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative, {
  int? startIndex,
  _ResolutionAccept<S, E>? accept,
}) {
  final index = startIndex ?? _transitionStartIndex(source, target, kind);
  final effectiveTentative = _seedExitedBarriers(
    source,
    target.path,
    index,
    tentative,
  );
  final lcaParallel = _reenteringParallelLca(target.path, index);
  if (lcaParallel != null) {
    final targetRegion = target.path[index];
    final specs = <_RegionEntrySpec<S, E>>[
      for (final region in lcaParallel._children)
        if (identical(region, targetRegion))
          (
            target: target,
            history: history,
            isExplicit: true,
            startIndex: index,
            originSource: null,
          )
        else if (!region.isActive && !lcaParallel._isArrivedAtBarrier(region))
          (
            target: region,
            history: .none,
            isExplicit: false,
            startIndex: region.path.length,
            originSource: null,
          ),
    ];
    return lcaParallel._resolveConcurrentEntry(
      specs,
      eventData,
      visiting,
      effectiveTentative,
      accept,
      false,
    );
  }
  return _resolveTargetFromIndex(
    target,
    index,
    history,
    eventData,
    visiting,
    effectiveTentative,
    accept: accept,
  );
}

_JunctionResolution<S, E>? _resolveTargetFromIndex<S, E>(
  BaseState<S, E> target,
  int startIndex,
  HistoryType history,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative, {
  _ResolutionAccept<S, E>? accept,
  bool wrapJunction = false,
  BaseState<S, E>? junctionAnchor,
}) {
  if (wrapJunction &&
      target is ForkState<S, E> &&
      (visiting?.contains(target) ?? false)) {
    return _resolveForkFromIndex(
      target,
      target._targetsLca!,
      startIndex,
      eventData,
      visiting!,
      tentative,
      accept,
    );
  }
  if (wrapJunction && target is JunctionState<S, E> && junctionAnchor != null) {
    return _resolveWrappedInitialJunction(
      target,
      junctionAnchor,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }
  final path = target.path;
  final parIdx = _nextEnteredParallelIndex(path, startIndex);
  if (parIdx >= 0) {
    final parallel = path[parIdx] as ParallelState<S, E>;
    final targetRegion = path[parIdx + 1];
    final specs = <_RegionEntrySpec<S, E>>[
      for (final region in parallel._children)
        if (identical(region, targetRegion))
          (
            target: target,
            history: history,
            isExplicit: true,
            startIndex: parIdx + 1,
            originSource: junctionAnchor,
          )
        else
          (
            target: region,
            history: .none,
            isExplicit: false,
            startIndex: region.path.length,
            originSource: null,
          ),
    ];
    return parallel._resolveConcurrentEntry(
      specs,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }

  if (wrapJunction && target is JunctionState<S, E>) {
    return _resolveWrappedInitialJunction(
      target,
      target,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }

  return _resolveStaticTarget(
    target,
    eventData,
    history: history,
    visiting: visiting,
    tentative: tentative,
    accept: accept,
  );
}

_JunctionResolution<S, E>? _resolveWrappedInitialJunction<S, E>(
  JunctionState<S, E> target,
  BaseState<S, E> anchor,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) => target
    ._resolveStaticChainInternal(
      eventData,
      visiting,
      anchor,
      .local,
      tentative,
      accept == null
          ? null
          : (sub, nextT) => accept(_wrapInitialJunction(target, sub), nextT),
      isEnteredAnchor: true,
    )
    ?._transformIfNullAccept(accept, (s) => _wrapInitialJunction(target, s));

_JunctionResolution<S, E> _wrapInitialJunction<S, E>(
  JunctionState<S, E> junction,
  _JunctionResolution<S, E> sub,
) => _JunctionResolution<S, E>(
  initialChains: {junction: sub.directChain!, ...sub.initialChains},
  entryBranches: sub.entryBranches,
  exitBranches: sub.exitBranches,
  exitPointArrival: sub.exitPointArrival,
  hasDomain: sub.hasDomain,
  transitionDomain: sub.transitionDomain,
)._withDomain(_compoundTransitionDomain(junction, sub.directChain!, .local));

_JunctionResolution<S, E>? _resolveStaticTarget<S, E>(
  BaseState<S, E> target,
  EventData<E>? eventData, {
  HistoryType history = .none,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
}) => switch (target) {
  EntryPointState<S, E>() => target._resolveStaticEntry(
    eventData,
    visiting,
    tentative,
    accept,
  ),
  ExitPointState<S, E>() => target._resolveArrival(
    target.owner,
    eventData,
    visiting: visiting,
    tentative: tentative,
    accept: accept,
  ),
  JunctionState<S, E>() => target._resolveStaticChainInternal(
    eventData,
    visiting,
    null,
    null,
    tentative,
    accept,
  ),
  ParallelState<S, E>() => _resolveParallelEntry(
    target,
    eventData,
    history,
    visiting,
    tentative,
    accept,
  ),
  ForkState<S, E>() => _resolveForkEntry(
    target,
    eventData,
    visiting,
    tentative,
    accept,
  ),
  State<S, E>() =>
    target.isSimple
        ? _emitResolution(const _JunctionResolution(), tentative, accept)
        : _resolveCompositeEntry(
            target,
            eventData,
            history,
            visiting,
            tentative,
            accept,
          ),
  ChoiceState<S, E>() ||
  JoinState<S, E>() ||
  FinalState<S, E>() ||
  TerminateState<S, E>() => _emitResolution(
    const _JunctionResolution(),
    tentative,
    accept,
  ),
};

_JunctionResolution<S, E>? _resolveForkEntry<S, E>(
  ForkState<S, E> fork,
  EventData<E>? eventData,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) {
  final p = fork._targetsLca;
  if (p == null) {
    return _emitResolution(const _JunctionResolution(), tentative, accept);
  }

  final activeVisiting = visiting ?? {};
  if (!activeVisiting.add(fork)) return null;
  try {
    final outerStart = fork.lca == null ? 0 : fork.lca!.path.length;
    final effectiveTentative = _seedExitedBarriers(
      fork,
      p.path,
      outerStart,
      tentative,
    );
    return _resolveForkFromIndex<S, E>(
      fork,
      p,
      outerStart,
      eventData,
      activeVisiting,
      effectiveTentative,
      accept == null
          ? null
          : (res, nextT) => accept(res._withDomain(fork.lca), nextT),
    )?._withDomainIfNullAccept(accept, fork.lca);
  } finally {
    activeVisiting.remove(fork);
  }
}

_JunctionResolution<S, E>? _resolveForkFromIndex<S, E>(
  ForkState<S, E> fork,
  ParallelState<S, E> p,
  int startIndex,
  EventData<E>? eventData,
  Set<BaseState<S, E>> visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) {
  final parIdx = _nextEnteredParallelIndex(p.path, startIndex);
  if (parIdx >= 0) {
    final outer = p.path[parIdx] as ParallelState<S, E>;
    final targetRegion = p.path[parIdx + 1];
    final specs = <_RegionEntrySpec<S, E>>[
      for (final region in outer._children)
        if (identical(region, targetRegion))
          (
            target: fork,
            history: .none,
            isExplicit: true,
            startIndex: parIdx + 1,
            originSource: null,
          )
        else
          (
            target: region,
            history: .none,
            isExplicit: false,
            startIndex: region.path.length,
            originSource: null,
          ),
    ];
    return outer._resolveConcurrentEntry(
      specs,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }
  final specs = <_RegionEntrySpec<S, E>>[
    for (final region in p._children)
      switch (p._findTransitionForRegion(region, fork.children)) {
        final branch? => (
          target: branch.target,
          history: branch.history,
          isExplicit: true,
          startIndex: p.path.length,
          originSource: null,
        ),
        null => (
          target: region,
          history: .none,
          isExplicit: false,
          startIndex: region.path.length,
          originSource: null,
        ),
      },
  ];
  return p._resolveConcurrentEntry(
    specs,
    eventData,
    visiting,
    tentative,
    accept,
  );
}

_JunctionResolution<S, E>? _resolveParallelEntry<S, E>(
  ParallelState<S, E> parallel,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) {
  final HistoryType regionHistory = history == .deep ? .deep : .none;
  final specs = <_RegionEntrySpec<S, E>>[
    for (final region in parallel._children)
      (
        target: region,
        history: regionHistory,
        isExplicit: false,
        startIndex: region.path.length,
        originSource: null,
      ),
  ];
  return parallel._resolveConcurrentEntry(
    specs,
    eventData,
    visiting,
    tentative,
    accept,
  );
}

_JunctionResolution<S, E>? _resolveCompositeEntry<S, E>(
  State<S, E> state,
  EventData<E>? eventData,
  HistoryType history,
  Set<BaseState<S, E>>? visiting,
  _TentativeArrivals<S, E>? tentative,
  _ResolutionAccept<S, E>? accept,
) {
  final entryTarget = _compositeStaticEntryTarget(state, history);
  if (entryTarget == null) {
    return _emitResolution(const _JunctionResolution(), tentative, accept);
  }
  final (nextTarget, nextHistory) = entryTarget;

  if (nextTarget is JunctionState<S, E>) {
    return _resolveWrappedInitialJunction(
      nextTarget,
      state,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }
  return _resolveTargetWithAncestors(
    state,
    nextTarget,
    .local,
    nextHistory,
    eventData,
    visiting,
    tentative,
    startIndex: state.path.length,
    accept: accept,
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
