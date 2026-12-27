import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the fetch-with-retry blueprint using declarative `after:` timers and
/// a dynamic `.choice` pseudostate.
MachineBlueprint<FetchState, FetchEvent> buildFetchBlueprint(
  FetchHooks hooks,
) => MachineBlueprint<FetchState, FetchEvent>(
  name: 'FetchRetry',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        on: {.start: .to(target: .fetching)},
      ),
      .composite(
        id: .fetching,
        entry: hooks.onAttemptStarted,
        on: {.response: .to(target: .evaluate)},
        after: [
          .to(
            duration: const Duration(seconds: 5),
            target: .evaluate,
            action: hooks.onTimedOut,
          ),
        ],
      ),
      .choice(
        id: .evaluate,
        transitions: [
          .to(target: .succeeded, guard: (_, _) => hooks.isResponseOk),
          .to(target: .retrying, guard: (_, _) => hooks.canRetry),
        ],
        defaultTransition: .to(target: .failed),
      ),
      .composite(
        id: .retrying,
        after: [.to(duration: const Duration(seconds: 2), target: .fetching)],
      ),
      .composite(
        id: .succeeded,
        on: {.reset: .to(target: .idle)},
      ),
      .composite(
        id: .failed,
        on: {.reset: .to(target: .idle)},
      ),
    ],
  ),
);
