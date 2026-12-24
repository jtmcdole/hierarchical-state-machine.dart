part of '../machine.dart';

/// A first-class PSSM `ExitPoint` border pseudostate owned directly by a
/// composite [State] or [ParallelState] (PSSM §8.5.7.2 / Figure 8.11).
///
/// An [ExitPointState] is placed on the boundary of [owner] (`parent == owner`).
/// Entering a non-synchronizing exit point exits the incoming internal source
/// (running its action), then exits [owner], runs the selected outgoing action,
/// and enters the outer target.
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

  /// Statically validates an arrival from [source] at this exit point per PSSM
  /// §8.5.7.2 (`ExitPointPseudostateActivation` Evaluation).
  _JunctionResolution<S, E>? _resolveArrival(
    BaseState<S, E> source,
    EventData<E>? eventData, {
    Set<BaseState<S, E>>? visiting,
  }) => _resolveOutgoingBranches(eventData, visiting);

  _JunctionResolution<S, E>? _resolveOutgoingBranches(
    EventData<E>? eventData,
    Set<BaseState<S, E>>? visiting,
  ) {
    final activeVisiting = visiting ?? {};
    if (!activeVisiting.add(this)) return null;
    try {
      for (final branch in branches) {
        final passed =
            branch.guard?.call(eventData?.event, eventData?.data) ?? true;
        if (!hsm.isRunning) return null;
        if (!passed) continue;

        final downstream = _resolveOutgoingBranch(
          branch,
          eventData,
          activeVisiting,
        );
        if (!hsm.isRunning) return null;
        if (downstream != null) {
          return _JunctionResolution<S, E>(
            exitBranches: {this: branch},
          )._mergeNested(downstream);
        }
      }
      return null;
    } finally {
      activeVisiting.remove(this);
    }
  }

  _JunctionResolution<S, E>? _resolveOutgoingBranch(
    EventHandler<S, E> branch,
    EventData<E>? eventData,
    Set<BaseState<S, E>> visiting,
  ) {
    final target = branch.target!;
    if (target is ExitPointState<S, E>) {
      return target._resolveArrival(owner, eventData, visiting: visiting);
    }
    if (target is JunctionState<S, E>) {
      final sub = target._resolveStaticChain(
        eventData,
        visiting,
        owner,
        branch.kind,
      );
      if (sub == null) return null;
      return _JunctionResolution<S, E>(
        initialChains: {target: sub.directChain!, ...sub.initialChains},
        entryBranches: sub.entryBranches,
        exitBranches: sub.exitBranches,
      );
    }
    if (branch._isUpwardLocal) {
      return const _JunctionResolution();
    }
    return _resolveTargetWithAncestors(
      owner,
      target,
      branch.kind,
      branch.history,
      eventData,
      visiting,
      startIndex: branch.lca?.path.length ?? 0,
    );
  }

  /// Selects an outgoing branch dynamically when entered from a dynamic
  /// [ChoiceState] without a pre-computed Phase 1 resolution.
  EventHandler<S, E>? _selectOutgoingNow(EventData<E>? eventData) {
    if (hsm._pendingExitBranches?.remove(this) case final preselected?) {
      return preselected;
    }
    final res = _resolveOutgoingBranches(eventData, {});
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
