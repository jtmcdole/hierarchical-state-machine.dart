part of '../machine.dart';

/// A state that represents a completion of a region.
///
/// Final states are "silent" and do not process events. Entering a final state
/// triggers a completion check on the parent state.
final class FinalState<S, E> extends State<S, E> {
  /// Creates a new [FinalState] with the specified [id].
  FinalState(super.id, super.hsm, {super.parent}) : super(isSimple: false);

  @override
  (HandledStatus, Set<EventData<E>>?) _handle(EventData<E> eventData) {
    hsm.observer.onEventUnhandled(this, eventData.event, eventData.data);
    return (.unhandled, null);
  }

  @override
  _SelectionResult<S, E> _selectTransitions(
    EventData<E> eventData, {
    _TentativeArrivals<S, E>? tentative,
  }) => const _UnhandledSelection();

  /// Final states are always completed.
  @override
  bool get isCompleted => true;

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    HistoryType history = .none,
  }) {
    super._enter(path, index, eventData: eventData, history: history);
    // Abort if entry stopped the machine before clearing history or notifying
    // the parent.
    if (!hsm.isRunning) return;
    // Clear only the immediate parent's history once its region reaches a
    // FinalState, leaving untouched inner composite histories intact, then
    // notify the direct parent so it can run its completion transitions.
    parent?._history = null;
    parent?.onChildFinal();
  }
}
