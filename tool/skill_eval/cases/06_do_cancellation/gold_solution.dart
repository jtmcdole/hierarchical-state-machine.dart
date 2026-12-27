import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the worker blueprint with a cancelable `doActivity:` bound to
/// `CancellationToken`.
MachineBlueprint<WorkerState, WorkerEvent> buildWorkerBlueprint(
  WorkerHooks hooks,
) => MachineBlueprint<WorkerState, WorkerEvent>(
  name: 'AsyncWorker',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        on: {.start: .to(target: .running)},
      ),
      .composite(
        id: .running,
        doActivity: (CancellationToken token) async {
          token.whenCancelled(hooks.onAborted);
          for (var step = 0; step < 3; step++) {
            if (token.isCancelled) return;
            await hooks.runStep(step);
            if (token.isCancelled) return;
          }
        },
        on: {.cancel: .to(target: .cancelled)},
        completion: [.to(target: .finished, action: hooks.onFinished)],
      ),
      .composite(id: .cancelled),
      .composite(id: .finished),
    ],
  ),
);
