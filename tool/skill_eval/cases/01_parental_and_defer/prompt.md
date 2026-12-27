# Case 01: Parental Hierarchy and FIFO Event Deferral

Implement `buildConnectionBlueprint` in `lib/solution.dart` matching the types
and signature in `lib/contract.dart` (do not modify `lib/contract.dart`).

## Requirements

- Root composite state `ConnState.root` starts in `ConnState.offline`.
- `ConnEvent.connect` transitions from `offline` to `online`.
- `online` is a composite container with `initial: .handshaking`, lifecycle
  callbacks `entry: hooks.onEnterOnline` and `exit: hooks.onExitOnline`, and a
  single lifted `ConnEvent.disconnected` handler transitioning to `offline` (do
  not duplicate `.disconnected` on child states).
- `handshaking` defers `ConnEvent.sendPayload` (using HSM `defer:`, not manual
  buffering) and transitions to `ready` on `ConnEvent.authOk`.
- `ready` handles `ConnEvent.sendPayload` in place (without exiting `ready` or
  `online`) by calling `hooks.onSend(data)`.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthand syntax and keep
  all guards pure.
