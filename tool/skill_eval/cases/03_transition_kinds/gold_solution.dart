import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the session blueprint demonstrating internal vs. external transitions.
MachineBlueprint<SessionState, SessionEvent> buildSessionBlueprint(
  SessionHooks hooks,
) => MachineBlueprint<SessionState, SessionEvent>(
  name: 'Session',
  root: .composite(
    id: .root,
    initial: .active,
    children: [
      .composite(
        id: .active,
        initial: .working,
        entry: hooks.onEnterActive,
        exit: hooks.onExitActive,
        doActivity: hooks.runKeepAlive,
        on: {
          .heartbeat: .to(action: (_, data) => hooks.onHeartbeat(data)),
          .resetSession: .to(target: .active, kind: .external),
        },
        children: [
          .composite(
            id: .working,
            on: {.finishWork: .to(target: .idle)},
          ),
          .composite(id: .idle),
        ],
      ),
    ],
  ),
);
