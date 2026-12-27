import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

/// States for the active session machine.
enum SessionState { root, active, working, idle }

/// Events for the active session machine.
enum SessionEvent { heartbeat, resetSession, finishWork }

/// External callbacks invoked by the session machine.
abstract interface class SessionHooks {
  /// Called on `active` entry.
  void onEnterActive();

  /// Called on `active` exit.
  void onExitActive();

  /// Called in place on `heartbeat`.
  void onHeartbeat(Object? data);

  /// Long-running keep-alive activity bound to `active`.
  Future<void> runKeepAlive(CancellationToken token);
}
