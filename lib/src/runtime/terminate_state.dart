part of '../machine.dart';

/// A terminal node that immediately halts the state machine.
///
/// When a [TerminateState] is entered, the state machine's [Machine.isRunning]
/// property becomes false, and the [Machine.onTerminated] callback is invoked.
/// All history and deferred events are cleared across the machine.
final class TerminateState<S, E> extends BaseState<S, E> {
  /// A terminal node that immediately halts the state machine.
  ///
  /// Creates a new [TerminateState] with the specified [id].
  TerminateState(super.id, super.hsm, {super.parent});

  /// Terminate states are instantaneous and never "active" in a resting sense.
  @override
  bool get isActive => false;

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    // ignore: unused_element_parameter
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // _transition already exited states below the LCA and ran any transition
    // action before entering this state. Notify the observer and halt the
    // machine immediately without running remaining exit callbacks.
    try {
      hsm._notifyStateEnter(this);
    } finally {
      hsm._terminate();
    }
  }
}
