part of '../machine.dart';

/// A first-class PSSM `EntryPoint` border pseudostate owned directly by a
/// composite [State] or [ParallelState] (PSSM §8.5.7.2 / Figure 8.11).
///
/// An [EntryPointState] is placed on the boundary of [owner] (`parent == owner`,
/// so [owner] always precedes it in [path]).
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

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // Runtime execution lands in the EntryPoint runtime PR.
  }

  @override
  String toString() => debugLabel!;
}
