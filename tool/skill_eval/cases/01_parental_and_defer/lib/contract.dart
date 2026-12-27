/// States for the connection handshake machine.
enum ConnState { root, offline, online, handshaking, ready }

/// Events for the connection handshake machine.
enum ConnEvent { connect, authOk, sendPayload, disconnected }

/// External callbacks invoked by the connection machine.
abstract interface class ConnHooks {
  /// Sends a payload once the connection is ready.
  void onSend(Object? payload);

  /// Called when entering the `online` composite state.
  void onEnterOnline();

  /// Called when exiting the `online` composite state.
  void onExitOnline();
}
