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

  /// Statically validates entering [owner] through this entry point.
  _JunctionResolution<S, E>? _resolveStaticEntry(
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
  ) {
    final activeVisiting = visiting ?? {};
    if (!activeVisiting.add(this)) return null;
    try {
      if (isDefaultEntry) {
        return _resolveStaticTarget(owner, eventData, visiting: activeVisiting);
      }
      if (owner case final ParallelState<S, E> parallel) {
        return _resolveParallelEntryPoint(parallel, eventData, activeVisiting);
      }
      return _resolveCompositeEntryPoint(eventData, activeVisiting);
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E>? _resolveParallelEntryPoint(
    ParallelState<S, E> parallel,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    for (final branch in branches) {
      if (branch.guard case final guard?) {
        final passed = guard(eventData?.event, eventData?.data);
        if (!hsm.isRunning || !passed) return null;
      }
    }

    var merged = _JunctionResolution<S, E>();
    for (final region in parallel._children) {
      final branch = _findBranchForRegion(region);
      final sub = branch == null
          ? _resolveStaticTarget(region, eventData, visiting: visiting)
          : _resolveParallelBranch(
              parallel,
              region,
              branch,
              eventData,
              visiting,
            );
      if (!hsm.isRunning || sub == null) return null;
      merged = merged._mergeNested(sub);
    }
    return merged;
  }

  _JunctionResolution<S, E>? _resolveParallelBranch(
    ParallelState<S, E> parallel,
    State<S, E> region,
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      return _resolveParallelBranchTarget(
        region,
        target,
        branch.history,
        eventData,
        visiting,
      );
    }

    final chains = <JunctionState<S, E>, List<EventHandler<S, E>>>{};
    final entries = <EntryPointState<S, E>, EventHandler<S, E>>{};
    final exits = <ExitPointState<S, E>, EventHandler<S, E>>{};

    if (!_resolveEnteredParallelSiblings(
      target,
      parallel.path.length,
      eventData,
      visiting,
      chains,
      entries,
      exits,
    )) {
      return null;
    }

    final sub = _resolveParallelBranchTarget(
      region,
      target,
      branch.history,
      eventData,
      visiting,
    );
    if (!hsm.isRunning || sub == null) return null;

    return _JunctionResolution<S, E>(
      initialChains: chains,
      entryBranches: entries,
      exitBranches: exits,
    )._mergeNested(sub);
  }

  _JunctionResolution<S, E>? _resolveParallelBranchTarget(
    State<S, E> region,
    BaseState<S, E> target,
    HistoryType history,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    if (target is JunctionState<S, E>) {
      final sub = target._resolveStaticChain(
        eventData,
        visiting,
        region,
        .local,
        true,
      );
      if (!hsm.isRunning || sub == null) return null;
      return _JunctionResolution<S, E>(
        initialChains: {target: sub.directChain!, ...sub.initialChains},
        entryBranches: sub.entryBranches,
      );
    }
    return _resolveStaticTarget(
      target,
      eventData,
      history: history,
      visiting: visiting,
    );
  }

  _JunctionResolution<S, E>? _resolveCompositeEntryPoint(
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    for (final branch in branches) {
      final passed =
          branch.guard?.call(eventData?.event, eventData?.data) ?? true;
      if (!hsm.isRunning) return null;
      if (!passed) continue;

      final downstream = _resolveCompositeBranch(branch, eventData, visiting);
      if (!hsm.isRunning) return null;
      if (downstream != null) {
        return _JunctionResolution<S, E>(
          entryBranches: {this: branch},
        )._mergeNested(downstream);
      }
    }
    return null;
  }

  _JunctionResolution<S, E>? _resolveCompositeBranch(
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    final target = branch.target!;
    if (target is JunctionState<S, E>) {
      final sub = target._resolveStaticChain(
        eventData,
        visiting,
        this,
        branch.kind,
      );
      if (sub == null) return null;
      return _JunctionResolution<S, E>(
        initialChains: {target: sub.directChain!, ...sub.initialChains},
        entryBranches: sub.entryBranches,
        exitBranches: sub.exitBranches,
      );
    }
    if (target is ExitPointState<S, E>) {
      return target._resolveArrival(owner, eventData, visiting: visiting);
    }
    return _resolveTargetWithAncestors(
      owner,
      target,
      branch.kind,
      branch.history,
      eventData,
      visiting,
      startIndex: owner.path.length,
    );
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
    for (var i = 0; i < parallel._children.length; i++) {
      final region = parallel._children[i];
      final branch = _findBranchForRegion(region);
      if (branch != null &&
          _isEscapingParallelChain(parallel, region, resolvedChains[branch])) {
        return i;
      }
    }
    return -1;
  }

  bool _isEscapingParallelChain(
    ParallelState<S, E> parallel,
    State<S, E> region,
    List<EventHandler<S, E>>? chain,
  ) {
    if (chain == null) return false;
    final finalHandler = chain.last;
    final target = finalHandler.target!;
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
        } else if (junction._resolveStaticChain(
              eventData,
              null,
              region,
              .local,
              true,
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
        transitionKind: branch.kind,
      );
      return;
    }

    if (finalHandler.kind == .local &&
        finalTarget is State<S, E> &&
        (identical(finalTarget, region) || identical(finalTarget, parallel))) {
      if (deferred && !_notifyAndRunDeferredBranch(branch, chain, eventData)) {
        return;
      }
      _enterEnteredRegionLocal(
        region,
        arrivingVertex,
        finalTarget,
        finalHandler.history,
        eventData: eventData,
      );
      return;
    }

    if (identical(finalTarget, region) || finalTarget.isDescendantOf(region)) {
      if (deferred && !_notifyAndRunDeferredBranch(branch, chain, eventData)) {
        return;
      }
      region._enter(
        finalTarget.path,
        parallel.path.length,
        eventData: eventData,
        history: finalHandler.history,
      );
      return;
    }

    region._executeJunctionChain(
      region,
      chain,
      kind: branch.kind,
      eventData: eventData,
      action: branch.action,
      transitionSource: this,
    );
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
    final res = _resolveCompositeEntryPoint(eventData, {});
    if (res == null) return null;
    _installNestedPending(res);
    return hsm._pendingEntryBranches?.remove(this);
  }

  @override
  String toString() => debugLabel!;
}
