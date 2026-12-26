part of '../machine.dart';

/// A first-class PSSM `EntryPoint` border pseudostate owned directly by a
/// composite [State] or [ParallelState] (PSSM §8.5.7.2 / Figure 8.11).
///
/// An [EntryPointState] is placed on the boundary of [owner] (`parent == owner`,
/// so [owner] always precedes it in [path]). Entering an [EntryPointState]
/// activates [owner] first (running `owner.onEnter` once), then either:
/// - performs default entry on [owner] when [isDefaultEntry] is `true`
///   (PSSM `Entry 002-A` / `Entry 002-D`),
/// - fans out concurrently into targeted and untargeted orthogonal regions when
///   [owner] is a [ParallelState] (PSSM §8.5.7.2 Case `b`), or
/// - executes the single statically selected outgoing branch when [owner] is a
///   non-orthogonal composite [State] (PSSM §8.5.7.2 Case `a`).
final class EntryPointState<S, E> extends BaseState<S, E> {
  /// The enum port identifier declared in `owner`'s `entryPoints` map.
  @override
  final Enum port;

  /// The composite [State] or [ParallelState] owning this entry point.
  final State<S, E> owner;

  /// Whether this entry point has no outgoing transitions and delegates to
  /// [owner]'s default entry behavior (PSSM `Entry 002-A` / `Entry 002-D`).
  final bool isDefaultEntry;

  /// Outgoing transition branches in declaration order.
  ///
  /// For a non-orthogonal [owner], the first branch whose guard passes and
  /// reaches a valid state configuration is selected statically before the
  /// source state exits. For a [ParallelState] [owner], all branch guards and
  /// downstreams must pass concurrently.
  final List<EventHandler<S, E>> branches = [];

  /// Entry points are transient border pseudostates and never active at rest.
  @override
  bool get isActive => false;

  /// Creates an [EntryPointState] owned by [owner] for [port].
  EntryPointState({
    required this.owner,
    required this.port,
    this.isDefaultEntry = false,
  }) : super(
         owner.id,
         owner.hsm,
         parent: owner,
         debugLabel: '${owner.id}::entry(${port.name})',
       );

  /// Statically validates entering [owner] through this entry point, returning
  /// a [_JunctionResolution] capturing all pre-selected static choices or
  /// `null` if no valid path exists.
  _JunctionResolution<S, E>? _resolveStaticEntry(
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E>? tentative, [
    _ResolutionAccept<S, E>? accept,
  ]) {
    final activeVisiting = visiting ?? {};
    if (!activeVisiting.add(this)) return null;
    try {
      if (isDefaultEntry) {
        return _resolveStaticTarget(
          owner,
          eventData,
          visiting: activeVisiting,
          tentative: tentative,
          accept: accept,
        );
      }
      if (owner case final ParallelState<S, E> parallel) {
        return _resolveParallelEntryPoint(
          parallel,
          eventData,
          activeVisiting,
          tentative,
          accept,
        );
      }
      return _resolveCompositeEntryPoint(
        eventData,
        activeVisiting,
        tentative,
        accept,
      );
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E>? _resolveParallelEntryPoint(
    ParallelState<S, E> parallel,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ) {
    for (final branch in branches) {
      if (branch.guard case final guard?) {
        final passed = guard(eventData?.event, eventData?.data);
        if (!hsm.isRunning || !passed) return null;
      }
    }

    final specs = <_RegionEntrySpec<S, E>>[
      for (final region in parallel._children)
        switch (_findBranchForRegion(region)) {
          final branch? => (
            target: branch.target!,
            history: branch.history,
            isExplicit: true,
            startIndex: parallel.path.length,
            originSource: region,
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
    return parallel._resolveConcurrentEntry(
      specs,
      eventData,
      visiting,
      tentative,
      accept,
    );
  }

  _JunctionResolution<S, E>? _resolveCompositeEntryPoint(
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ) {
    for (final branch in branches) {
      final passed =
          branch.guard?.call(eventData?.event, eventData?.data) ?? true;
      if (!hsm.isRunning) return null;
      if (!passed) continue;

      final res = _resolveCompositeBranch(
        branch,
        eventData,
        visiting,
        tentative,
        accept == null
            ? null
            : (downstream, nextT) =>
                  accept(_wrapCompositeBranch(branch, downstream), nextT),
      );
      if (!hsm.isRunning) return null;
      if (res != null) {
        return accept == null ? _wrapCompositeBranch(branch, res) : res;
      }
    }
    return null;
  }

  _JunctionResolution<S, E> _wrapCompositeBranch(
    EventHandler<S, E> branch,
    _JunctionResolution<S, E> downstream,
  ) => _JunctionResolution<S, E>(
    entryBranches: {this: branch},
  )._mergeNested(downstream);

  _JunctionResolution<S, E>? _resolveCompositeBranch(
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  ) {
    final target = branch.target!;
    if (target is ExitPointState<S, E>) {
      return target
          ._resolveArrival(
            owner,
            eventData,
            visiting: visiting,
            tentative: tentative,
            accept: accept == null
                ? null
                : (sub, nextT) => accept(sub._withDomain(target.owner), nextT),
          )
          ?._withDomainIfNullAccept(accept, target.owner);
    }
    if (target is JunctionState<S, E>) {
      return target
          ._resolveStaticChainInternal(
            eventData,
            visiting,
            this,
            branch.kind,
            tentative,
            accept == null
                ? null
                : (sub, nextT) => accept(
                    _wrapCompositeJunction(target, branch.kind, sub),
                    nextT,
                  ),
          )
          ?._transformIfNullAccept(
            accept,
            (sub) => _wrapCompositeJunction(target, branch.kind, sub),
          );
    }
    final domain = _edgeDomain(
      owner,
      target,
      branch.kind,
      branch.history,
      branch.lca,
    );
    return _resolveTargetWithAncestors<S, E>(
      owner,
      target,
      branch.kind,
      branch.history,
      eventData,
      visiting,
      tentative,
      startIndex: owner.path.length,
      accept: accept == null
          ? null
          : (sub, nextT) => accept(sub._withDomain(domain), nextT),
    )?._withDomainIfNullAccept(accept, domain);
  }

  _JunctionResolution<S, E> _wrapCompositeJunction(
    JunctionState<S, E> target,
    TransitionKind kind,
    _JunctionResolution<S, E> sub,
  ) {
    final domain = _compoundTransitionDomain(this, sub.directChain!, kind);
    return _JunctionResolution<S, E>(
      initialChains: {target: sub.directChain!, ...sub.initialChains},
      entryBranches: sub.entryBranches,
      exitBranches: sub.exitBranches,
      exitPointArrival: sub.exitPointArrival,
      hasDomain: sub.hasDomain,
      transitionDomain: sub.transitionDomain,
    )._withDomain(domain);
  }

  EventHandler<S, E>? _findBranchForRegion(State<S, E> region) {
    for (final branch in branches) {
      final target = branch.target!;
      if (identical(target, region) || target.isDescendantOf(region)) {
        return branch;
      }
    }
    return null;
  }

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    if (!hsm.isRunning || !owner.isActive) return;

    if (isDefaultEntry) {
      _enterDefault(eventData);
      return;
    }

    if (owner case final ParallelState<S, E> parallel) {
      _enterParallel(parallel, eventData);
      return;
    }

    _enterComposite(eventData);
  }

  void _enterDefault(EventData<E>? eventData) {
    if (owner case final ParallelState<S, E> parallel) {
      final generation = parallel._entryGeneration;
      for (final child in parallel._children) {
        if (parallel._isEntryInterrupted(generation)) break;
        child._enter(child.path, child.path.length - 1, eventData: eventData);
      }
      return;
    }
    owner._enterTargetLeaf(eventData: eventData);
  }

  void _enterParallel(ParallelState<S, E> parallel, EventData<E>? eventData) {
    final generation = parallel._entryGeneration;
    final resolvedChains = _takeParallelJunctionChains(parallel, eventData);
    final firstEscapeIdx = _firstEscapingRegionIndex(parallel, resolvedChains);

    for (final branch in branches) {
      if (_shouldDeferParallelBranch(parallel, branch, firstEscapeIdx)) {
        continue;
      }
      final target = resolvedChains[branch]?.last.target ?? branch.target!;
      if (target is ExitPointState<S, E>) continue;
      hsm._notifyTransition(
        this,
        target,
        eventData?.event,
        eventData?.data,
        branch.kind,
      );
      if (parallel._isEntryInterrupted(generation)) return;
    }

    if (!_runParallelBranchActions(
      parallel,
      generation,
      resolvedChains,
      firstEscapeIdx,
      eventData,
    )) {
      return;
    }

    for (final region in parallel._children) {
      if (parallel._isEntryInterrupted(generation)) break;
      final branch = _findBranchForRegion(region);
      if (branch != null) {
        _enterParallelBranch(
          parallel,
          region,
          branch,
          resolvedChains[branch],
          eventData,
          deferred: _shouldDeferParallelBranch(
            parallel,
            branch,
            firstEscapeIdx,
          ),
        );
      } else {
        region._enter(
          region.path,
          region.path.length - 1,
          eventData: eventData,
        );
      }
    }
  }

  int _firstEscapingRegionIndex(
    ParallelState<S, E> parallel,
    Map<EventHandler<S, E>, List<EventHandler<S, E>>> resolvedChains,
  ) {
    Map<ExitPointState<S, E>, Set<State<S, E>>>? seen;
    for (var i = 0; i < parallel._children.length; i++) {
      final region = parallel._children[i];
      final branch = _findBranchForRegion(region);
      if (branch == null) continue;
      final chain = resolvedChains[branch];
      if (chain == null) continue;
      if (_isEscapingParallelChain(
        parallel,
        region,
        chain,
        seen ??= <ExitPointState<S, E>, Set<State<S, E>>>{},
      )) {
        return i;
      }
    }
    return -1;
  }

  bool _isEscapingParallelChain(
    ParallelState<S, E> parallel,
    State<S, E> region,
    List<EventHandler<S, E>> chain,
    Map<ExitPointState<S, E>, Set<State<S, E>>> seen,
  ) {
    final finalHandler = chain.last;
    final target = finalHandler.target!;
    if (target is ExitPointState<S, E>) {
      if (!target.isSynchronizing || !identical(target.owner, parallel)) {
        return true;
      }
      final arrived = seen.putIfAbsent(target, () => {});
      arrived.add(region);
      return arrived.length >= target.requiredRegions.length;
    }
    if (identical(target, region) || target.isDescendantOf(region)) {
      return false;
    }
    if (finalHandler.kind == .local && identical(target, parallel)) {
      return false;
    }
    return true;
  }

  bool _shouldDeferParallelBranch(
    ParallelState<S, E> parallel,
    EventHandler<S, E> branch,
    int firstEscapeIdx,
  ) {
    if (firstEscapeIdx < 0) return false;
    final region = branch.target!.path[parallel.path.length] as State<S, E>;
    return parallel._children.indexOf(region) >= firstEscapeIdx;
  }

  bool _runParallelBranchActions(
    ParallelState<S, E> parallel,
    int generation,
    Map<EventHandler<S, E>, List<EventHandler<S, E>>> resolvedChains,
    int firstEscapeIdx,
    EventData<E>? eventData,
  ) {
    for (final branch in branches) {
      if (_shouldDeferParallelBranch(parallel, branch, firstEscapeIdx)) {
        continue;
      }
      final chain = resolvedChains[branch];
      if (chain?.last.target is ExitPointState<S, E>) continue;
      _runBranchWithChainActions(
        branch,
        chain,
        eventData?.event,
        eventData?.data,
      );
      if (parallel._isEntryInterrupted(generation)) return false;
    }
    return true;
  }

  void _runBranchWithChainActions(
    EventHandler<S, E> branch,
    List<EventHandler<S, E>>? chain,
    E? event,
    Object? data,
  ) {
    branch.action?.call(event, data);
    if (!hsm.isRunning || chain == null) return;
    for (final seg in chain) {
      seg.action?.call(event, data);
      if (!hsm.isRunning) return;
    }
  }

  Map<EventHandler<S, E>, List<EventHandler<S, E>>> _takeParallelJunctionChains(
    ParallelState<S, E> parallel,
    EventData<E>? eventData,
  ) {
    final resolved = <EventHandler<S, E>, List<EventHandler<S, E>>>{};
    for (final branch in branches) {
      if (branch.target case final JunctionState<S, E> junction) {
        final region = junction.path[parallel.path.length] as State<S, E>;
        if (hsm._pendingJunctionChains?.remove(junction) case final chain?) {
          resolved[branch] = chain;
        } else if (junction._resolveStaticChainInternal(
              eventData,
              null,
              region,
              .local,
              null,
              null,
              isEnteredAnchor: true,
            )
            case final res?) {
          _installNestedPending(res);
          resolved[branch] = res.directChain!;
        }
      }
    }
    return resolved;
  }

  void _enterParallelBranch(
    ParallelState<S, E> parallel,
    State<S, E> region,
    EventHandler<S, E> branch,
    List<EventHandler<S, E>>? chain,
    EventData<E>? eventData, {
    bool deferred = false,
  }) {
    if (chain == null) {
      if (deferred && !_notifyAndRunDeferredBranch(branch, null, eventData)) {
        return;
      }
      region._enter(
        branch.target!.path,
        parallel.path.length,
        eventData: eventData,
        history: branch.history,
      );
      return;
    }

    _enterParallelJunctionChain(
      parallel,
      region,
      branch,
      chain,
      eventData,
      deferred: deferred,
    );
  }

  void _enterParallelJunctionChain(
    ParallelState<S, E> parallel,
    State<S, E> region,
    EventHandler<S, E> branch,
    List<EventHandler<S, E>> chain,
    EventData<E>? eventData, {
    required bool deferred,
  }) {
    final finalHandler = chain.last;
    final finalTarget = finalHandler.target!;
    final arrivingVertex = chain.length >= 2
        ? chain[chain.length - 2].target!
        : branch.target!;
    if (finalTarget is ExitPointState<S, E>) {
      parallel._transitionToExitPoint(
        finalTarget,
        eventData: eventData,
        action: (event, data) =>
            _runBranchWithChainActions(branch, chain, event, data),
        transitionSource: this,
        arrivingVertex: arrivingVertex,
        transitionKind: branch.kind,
      );
      return;
    }

    final isLocalRegionTarget =
        finalHandler.kind == .local &&
        finalTarget is State<S, E> &&
        (identical(finalTarget, region) || identical(finalTarget, parallel));
    final isInsideRegion =
        identical(finalTarget, region) || finalTarget.isDescendantOf(region);
    if (!isLocalRegionTarget && !isInsideRegion) {
      region._executeJunctionChain(
        region,
        chain,
        kind: branch.kind,
        eventData: eventData,
        action: branch.action,
        transitionSource: this,
      );
      return;
    }

    if (deferred && !_notifyAndRunDeferredBranch(branch, chain, eventData)) {
      return;
    }
    if (isLocalRegionTarget) {
      _enterEnteredRegionLocal(
        region,
        arrivingVertex,
        finalTarget,
        finalHandler.history,
        eventData: eventData,
      );
    } else {
      region._enter(
        finalTarget.path,
        parallel.path.length,
        eventData: eventData,
        history: finalHandler.history,
      );
    }
  }

  bool _notifyAndRunDeferredBranch(
    EventHandler<S, E> branch,
    List<EventHandler<S, E>>? chain,
    EventData<E>? eventData,
  ) {
    final target = chain?.last.target ?? branch.target!;
    hsm._notifyTransition(
      this,
      target,
      eventData?.event,
      eventData?.data,
      branch.kind,
    );
    if (!hsm.isRunning || !owner.isActive) return false;
    _runBranchWithChainActions(
      branch,
      chain,
      eventData?.event,
      eventData?.data,
    );
    return hsm.isRunning && owner.isActive;
  }

  void _enterComposite(EventData<E>? eventData) {
    final branch = _takeSelectedBranch(eventData);
    if (branch == null || !hsm.isRunning || !owner.isActive) return;

    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      target._enterFromBorder(
        owner,
        branch.kind,
        eventData,
        incomingAction: branch.action,
        fromEntryPoint: true,
        transitionSource: this,
      );
      return;
    }
    if (target is ExitPointState<S, E>) {
      owner._transitionToExitPoint(
        target,
        eventData: eventData,
        action: branch.action,
        transitionSource: this,
        transitionKind: branch.kind,
      );
      return;
    }

    hsm._notifyTransition(
      this,
      target,
      eventData?.event,
      eventData?.data,
      branch.kind,
    );
    if (!hsm.isRunning || !owner.isActive) return;

    branch.action?.call(eventData?.event, eventData?.data);
    if (!hsm.isRunning || !owner.isActive) return;

    _enterBelowLca(
      owner,
      target,
      target.path,
      owner.path.length,
      eventData: eventData,
      history: branch.history,
    );
  }

  EventHandler<S, E>? _takeSelectedBranch(EventData<E>? eventData) {
    if (hsm._pendingEntryBranches?.remove(this) case final preselected?) {
      return preselected;
    }
    final res = _resolveCompositeEntryPoint(eventData, {}, null, null);
    if (res == null) return null;
    _installNestedPending(res);
    return hsm._pendingEntryBranches?.remove(this);
  }

  @override
  String toString() => debugLabel!;
}
