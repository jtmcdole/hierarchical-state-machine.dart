part of '../machine.dart';

/// A first-class PSSM `ExitPoint` border pseudostate owned directly by a
/// composite [State] or [ParallelState] (PSSM §8.5.7.2 / Figure 8.11).
///
/// An [ExitPointState] is placed on the boundary of [owner] (`parent == owner`).
/// - On a non-orthogonal composite [owner] or a [ParallelState] with a single
///   incoming region (`!isSynchronizing`), entering the exit point exits the
///   incoming internal source (running its action), then exits [owner] (running
///   any remaining active sibling regions and `owner.onExit`), then runs the
///   selected outgoing action and enters the outer target.
/// - On a [ParallelState] with multiple incoming orthogonal regions
///   (`isSynchronizing`), each arriving region exits up to [owner], runs its
///   incoming action, and parks in [_arrivedRegions] without exiting [owner].
///   Once the final required region arrives and an outgoing guard passes,
///   [owner] exits and the outgoing transition fires.
final class ExitPointState<S, E> extends BaseState<S, E> {
  /// The enum port identifier declared in `owner`'s `exitPoints` map.
  @override
  final Enum port;

  /// The composite [State] or [ParallelState] owning this exit point.
  final State<S, E> owner;

  /// Static outgoing transition branches evaluated in declaration order.
  final List<EventHandler<S, E>> branches = [];

  /// Direct orthogonal region children of [owner] that have reachable incoming
  /// transitions to this exit point (populated when [owner] is a
  /// [ParallelState]).
  final Set<State<S, E>> requiredRegions = {};

  /// Orthogonal regions currently parked at this exit point barrier during the
  /// current activation of [owner].
  final Set<State<S, E>> _arrivedRegions = {};

  /// Exit points are transient border pseudostates and never active at rest.
  @override
  bool get isActive => false;

  /// Whether this exit point acts as an orthogonal synchronization barrier
  /// across two or more distinct regions of a [ParallelState].
  bool get isSynchronizing =>
      owner is ParallelState<S, E> && requiredRegions.length >= 2;

  /// Collision-safe key combining the enum's runtime type and value name for
  /// snapshot serialization and fingerprinting.
  String get storageKey => '${port.runtimeType}.${port.name}';

  /// Creates an [ExitPointState] owned by [owner] for [port].
  ExitPointState({required this.owner, required this.port})
    : super(
        owner.id,
        owner.hsm,
        parent: owner,
        debugLabel: '${owner.id}::exit(${port.name})',
      );

  /// Returns the direct child region of [owner] containing [source].
  State<S, E> _regionOf(BaseState<S, E> source) =>
      source.path[owner.path.length] as State<S, E>;

  /// Returns `true` if [region] arriving completes all [requiredRegions],
  /// accounting for both already-parked regions and [tentative] Phase 1
  /// arrivals in the current RTC step.
  bool _isFinalRegionArrival(
    State<S, E> region, [
    _TentativeArrivals<S, E>? tentative,
  ]) {
    if (!isSynchronizing) return true;
    final arrived = (tentative != null && tentative.containsKey(this))
        ? tentative[this]!
        : _arrivedRegions;
    if (arrived.contains(region)) return false;
    return arrived.length + 1 == requiredRegions.length;
  }

  /// Statically validates an arrival from [source] at this exit point per PSSM
  /// §8.5.7.2 (`ExitPointPseudostateActivation` Evaluation steps 1–2).
  ///
  /// - Step 1: If the exit point cannot be entered yet (non-final orthogonal
  ///   arrival), returns an acceptable resolution recording the pending region
  ///   arrival.
  /// - Step 2: If the exit point can be entered (non-synchronizing or final
  ///   arrival), at least one outgoing branch must pass its guard and resolve
  ///   to a valid state configuration.
  _JunctionResolution<S, E>? _resolveArrival(
    BaseState<S, E> source,
    EventData<E>? eventData, {
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E>? tentative,
    _ResolutionAccept<S, E>? accept,
  }) {
    final State<S, E>? region = isSynchronizing ? _regionOf(source) : null;
    if (region != null && !_isFinalRegionArrival(region, tentative)) {
      final res = _JunctionResolution<S, E>(
        exitPointArrival: _ExitPointArrival<S, E>(
          exitPoint: this,
          region: region,
        ),
        hasDomain: true,
        transitionDomain: owner,
      );
      if (accept == null) return res;
      return accept(res, _withTentativePark(tentative, this, region));
    }

    final nextTentative = region != null
        ? _withoutTentativeBarrier(tentative, this)
        : tentative;
    return _resolveOutgoingBranches(
      eventData,
      visiting,
      nextTentative,
      region: region,
      accept: accept,
    );
  }

  _JunctionResolution<S, E>? _resolveOutgoingBranches(
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
    _TentativeArrivals<S, E>? tentative, {
    State<S, E>? region,
    _ResolutionAccept<S, E>? accept,
  }) {
    final activeVisiting = visiting ?? {};
    if (!activeVisiting.add(this)) return null;
    try {
      for (final branch in branches) {
        final passed =
            branch.guard?.call(eventData?.event, eventData?.data) ?? true;
        if (!hsm.isRunning) return null;
        if (!passed) continue;

        final res = _resolveOutgoingBranch(
          branch,
          eventData,
          activeVisiting,
          tentative,
          accept == null
              ? null
              : (downstream, nextT) =>
                    accept(_wrapExitBranch(branch, region, downstream), nextT),
        );
        if (!hsm.isRunning) return null;
        if (res != null) {
          return accept == null ? _wrapExitBranch(branch, region, res) : res;
        }
      }
      return null;
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E> _wrapExitBranch(
    EventHandler<S, E> branch,
    State<S, E>? region,
    _JunctionResolution<S, E> downstream,
  ) {
    final arrival = region != null
        ? _ExitPointArrival<S, E>(
            exitPoint: this,
            region: region,
            selectedBranch: branch,
            next: downstream.exitPointArrival,
          )
        : downstream.exitPointArrival;
    return _JunctionResolution<S, E>(
      initialChains: downstream.initialChains,
      entryBranches: downstream.entryBranches,
      exitBranches: {this: branch, ...downstream.exitBranches},
      exitPointArrival: arrival,
      hasDomain: downstream.hasDomain,
      transitionDomain: downstream.transitionDomain,
    );
  }

  _JunctionResolution<S, E>? _resolveOutgoingBranch(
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
          ._resolveStaticChain(
            eventData,
            visiting,
            owner,
            branch.kind,
            tentative,
            accept == null
                ? null
                : (sub, nextT) => accept(
                    _wrapExitJunction(target, branch.kind, sub),
                    nextT,
                  ),
          )
          ?._transformIfNullAccept(
            accept,
            (sub) => _wrapExitJunction(target, branch.kind, sub),
          );
    }
    if (branch._isUpwardLocal) {
      return _emitResolution(
        _JunctionResolution<S, E>(hasDomain: true, transitionDomain: target),
        tentative,
        accept,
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
      startIndex: branch.lca?.path.length ?? 0,
      accept: accept == null
          ? null
          : (sub, nextT) => accept(sub._withDomain(domain), nextT),
    )?._withDomainIfNullAccept(accept, domain);
  }

  _JunctionResolution<S, E> _wrapExitJunction(
    JunctionState<S, E> target,
    TransitionKind kind,
    _JunctionResolution<S, E> sub,
  ) {
    final domain = _compoundTransitionDomain(owner, sub.directChain!, kind);
    return _JunctionResolution<S, E>(
      initialChains: {target: sub.directChain!, ...sub.initialChains},
      entryBranches: sub.entryBranches,
      exitBranches: sub.exitBranches,
      exitPointArrival: sub.exitPointArrival,
      hasDomain: sub.hasDomain,
      transitionDomain: sub.transitionDomain,
    )._withDomain(domain);
  }

  /// Selects an outgoing branch dynamically when entered from a dynamic
  /// [ChoiceState] without a pre-computed Phase 1 resolution.
  EventHandler<S, E>? _selectOutgoingNow(EventData<E>? eventData) {
    if (hsm._pendingExitBranches?.remove(this) case final preselected?) {
      return preselected;
    }
    final res = _resolveOutgoingBranches(eventData, {}, null);
    if (res == null) return null;
    _installNestedPending(res);
    return hsm._pendingExitBranches?.remove(this);
  }

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // ExitPoints are entered via BaseState._transitionToExitPoint.
  }

  @override
  String toString() => debugLabel!;
}

/// Phase 1 cumulative tentative arrival tracker for synchronizing
/// [ExitPointState]s across orthogonal regions within a single RTC step.
typedef _TentativeArrivals<S, E> = Map<ExitPointState<S, E>, Set<State<S, E>>>;

/// Linked arrival metadata for a transition passing through one or more
/// synchronizing [ExitPointState]s (ordered innermost to outermost).
final class _ExitPointArrival<S, E> {
  final ExitPointState<S, E> exitPoint;
  final State<S, E> region;
  final EventHandler<S, E>? selectedBranch;
  final _ExitPointArrival<S, E>? next;

  const _ExitPointArrival({
    required this.exitPoint,
    required this.region,
    this.selectedBranch,
    this.next,
  });

  bool get isFinal => selectedBranch != null;

  /// Returns the arrival node owned by [parallel], or `null` if this chain
  /// does not pass through a synchronizing [ExitPointState] on [parallel].
  _ExitPointArrival<S, E>? forOwner(ParallelState<S, E> parallel) {
    for (_ExitPointArrival<S, E>? cur = this; cur != null; cur = cur.next) {
      if (identical(cur.exitPoint.owner, parallel)) return cur;
    }
    return null;
  }
}
