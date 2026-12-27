import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the connection handshake blueprint.
MachineBlueprint<ConnState, ConnEvent> buildConnectionBlueprint(
  ConnHooks hooks,
) => MachineBlueprint<ConnState, ConnEvent>(
  name: 'Connection',
  root: .composite(
    id: .root,
    initial: .offline,
    children: [
      .composite(
        id: .offline,
        on: {.connect: .to(target: .online)},
      ),
      .composite(
        id: .online,
        initial: .handshaking,
        entry: hooks.onEnterOnline,
        exit: hooks.onExitOnline,
        on: {.disconnected: .to(target: .offline)},
        children: [
          .composite(
            id: .handshaking,
            defer: {.sendPayload},
            on: {.authOk: .to(target: .ready)},
          ),
          .composite(
            id: .ready,
            on: {.sendPayload: .to(action: (_, data) => hooks.onSend(data))},
          ),
        ],
      ),
    ],
  ),
);
