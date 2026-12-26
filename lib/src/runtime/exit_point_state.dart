part of '../machine.dart';

/// A first-class PSSM `ExitPoint` border pseudostate owned directly by a
/// composite [State] or [ParallelState] (PSSM §8.5.7.2 / Figure 8.11).
///
/// An [ExitPointState] is placed on the boundary of [owner] (`parent == owner`).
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

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // Runtime execution lands in the ExitPoint runtime PRs.
  }

  @override
  String toString() => debugLabel!;
}
