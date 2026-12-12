import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

final class _RecordingObserver extends MachineObserver<String, String> {
  final List<String> log;

  const _RecordingObserver(this.log);

  @override
  void onStateEnter(HsmState<String, String> state) {
    log.add('observer:enter:${state.id}');
  }

  @override
  void onStateExit(HsmState<String, String> state) {
    log.add('observer:exit:${state.id}');
  }
}

void main() {
  group('ParallelState lifecycle invariants', () {
    test(
      'normal entry sets isActive, records parent history, and fires observer before onEnter',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelNormalEntry',
          root: .composite(
            id: 'root',
            initial: 'container',
            children: [
              .composite(
                id: 'container',
                initial: 'other',
                on: {'leave': .to(target: 'outside')},
                children: [
                  .composite(
                    id: 'other',
                    on: {'enter_p': .to(target: 'p')},
                  ),
                  .parallel(
                    id: 'p',
                    entry: () => log.add('callback:enter:p'),
                    exit: () => log.add('callback:exit:p'),
                    children: [
                      .composite(id: 'r1'),
                      .composite(id: 'r2'),
                    ],
                  ),
                ],
              ),
              .composite(
                id: 'outside',
                on: {
                  'return_shallow': .to(target: 'container', history: .shallow),
                },
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile(
          observer: _RecordingObserver(log),
        );
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('enter_p');

        expect(machine.getState('p')!.isActive, isTrue);
        final observerIndex = log.indexOf('observer:enter:p');
        final callbackIndex = log.indexOf('callback:enter:p');
        expect(observerIndex, isNonNegative);
        expect(callbackIndex, isNonNegative);
        expect(observerIndex, lessThan(callbackIndex));

        await machine.handle('leave');
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.stateString, 'State(root)/State(outside)');

        await machine.handle('return_shallow');
        expect(
          machine.stateString,
          'State(root)/State(container)/ParallelState(p)/(State(r1),State(r2))',
        );
        expect(machine.getState('p')!.isActive, isTrue);
      },
    );

    test(
      'serializer encode and decode awaken ParallelState and call onEnter',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelSerializerWakeup',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('callback:enter:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [.composite(id: 'r1_a')],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [.composite(id: 'r2_a')],
                  ),
                ],
              ),
            ],
          ),
        );

        final (m1, errors1) = blueprint.compile();
        expect(errors1, isEmpty);
        m1!.start();
        expect(m1.getState('p')!.isActive, isTrue);

        final encoded = await m1.serializer.encode(m1);

        log.clear();
        final (m2, errors2) = blueprint.compile(
          observer: _RecordingObserver(log),
        );
        expect(errors2, isEmpty);

        await m2!.serializer.decode(
          m2,
          encoded,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );

        expect(m2.getState('p')!.isActive, isTrue);
        final observerIndex = log.indexOf('observer:enter:p');
        final callbackIndex = log.indexOf('callback:enter:p');
        expect(observerIndex, isNonNegative);
        expect(callbackIndex, isNonNegative);
        expect(observerIndex, lessThan(callbackIndex));
      },
    );

    test('exiting a forked ParallelState clears isActive', () async {
      final blueprint = MachineBlueprint<String, String>(
        name: 'ForkedParallelExit',
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'fork')},
            ),
            .fork(
              id: 'fork',
              transitions: [
                .to(target: 'r1_b'),
                .to(target: 'r2_b'),
              ],
            ),
            .parallel(
              id: 'p',
              on: {'leave': .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1_a',
                  children: [
                    .composite(id: 'r1_a'),
                    .composite(id: 'r1_b'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2_a',
                  children: [
                    .composite(id: 'r2_a'),
                    .composite(id: 'r2_b'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();
      expect(errors, isEmpty);
      machine!.start();

      await machine.handle('go');
      expect(machine.getState('p')!.isActive, isTrue);
      expect(
        machine.stateString,
        'State(root)/ParallelState(p)/(State(r1)/State(r1_b),State(r2)/State(r2_b))',
      );

      await machine.handle('leave');
      expect(machine.stateString, 'State(root)/State(done)');
      expect(machine.getState('p')!.isActive, isFalse);
    });

    test(
      'immediate completion on normal entry exits ParallelState and transitions to done',
      () {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelImmediateCompletion',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('p:enter'),
                exit: () => log.add('p:exit'),
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'f1',
                    children: [.finish(id: 'f1')],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'f2',
                    children: [.finish(id: 'f2')],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => log.add('done:enter')),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.stateString, 'State(root)/State(done)');
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('done')!.isActive, isTrue);
        expect(log, ['p:enter', 'p:exit', 'done:enter']);
      },
    );

    test(
      'immediate completion on fork entry exits ParallelState and transitions to done',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ForkImmediateCompletion',
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'fork')},
              ),
              .fork(
                id: 'fork',
                transitions: [
                  .to(target: 'f1'),
                  .to(target: 'f2'),
                ],
              ),
              .parallel(
                id: 'p',
                entry: () => log.add('p:enter'),
                exit: () => log.add('p:exit'),
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(id: 'r1_a'),
                      .finish(id: 'f1'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(id: 'r2_a'),
                      .finish(id: 'f2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => log.add('done:enter')),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('go');

        expect(machine.stateString, 'State(root)/State(done)');
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('done')!.isActive, isTrue);
        expect(log, ['p:enter', 'p:exit', 'done:enter']);
      },
    );

    test(
      'fork enterWith fires observer.onStateEnter before ParallelState.onEnter',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ForkObserverOrder',
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'fork')},
              ),
              .fork(
                id: 'fork',
                transitions: [
                  .to(target: 'r1_b'),
                  .to(target: 'r2_b'),
                ],
              ),
              .parallel(
                id: 'p',
                entry: () => log.add('callback:enter:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(id: 'r1_a'),
                      .composite(id: 'r1_b'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(id: 'r2_a'),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile(
          observer: _RecordingObserver(log),
        );
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('go');

        final observerIndex = log.indexOf('observer:enter:p');
        final callbackIndex = log.indexOf('callback:enter:p');
        expect(observerIndex, isNonNegative);
        expect(callbackIndex, isNonNegative);
        expect(observerIndex, lessThan(callbackIndex));
      },
    );

    test(
      'stops dispatching to later regions after an earlier region exits the parallel state',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionExitConflict',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    on: {
                      'go': .to(
                        target: 'outside',
                        action: (_, _) => log.add('r1:go'),
                      ),
                    },
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    on: {
                      'go': .to(
                        target: 'r2_b',
                        action: (_, _) => log.add('r2:go'),
                      ),
                    },
                    children: [
                      .composite(id: 'r2_a'),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('go');

        expect(log, ['r1:go']);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r2_b')!.isActive, isFalse);
        expect(machine.getState('outside')!.isActive, isTrue);
        expect(machine.stateString, 'State(root)/State(outside)');
      },
    );

    test(
      'stops dispatching to later regions after an earlier region enters a terminate state',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionTerminateConflict',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {
                          'kill': .to(
                            target: 'term',
                            action: (_, _) => log.add('r1:kill'),
                          ),
                        },
                      ),
                      .terminate(id: 'term'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    on: {
                      'kill': .to(
                        target: 'r2_b',
                        action: (_, _) => log.add('r2:kill'),
                      ),
                    },
                    children: [
                      .composite(id: 'r2_a'),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('kill');

        expect(log, ['r1:kill']);
        expect(machine.isRunning, isFalse);
        expect(machine.getState('r2_b')!.isActive, isFalse);
      },
    );

    test(
      'dispatches to all regions when transitions do not exit the parallel state',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelSimultaneousTransitions',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {
                          'step': .to(
                            target: 'r1_b',
                            action: (_, _) => log.add('r1:step'),
                          ),
                        },
                      ),
                      .composite(id: 'r1_b'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(
                        id: 'r2_a',
                        on: {
                          'step': .to(
                            target: 'r2_b',
                            action: (_, _) => log.add('r2:step'),
                          ),
                        },
                      ),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('step');

        expect(log, ['r1:step', 'r2:step']);
        expect(machine.getState('r1_b')!.isActive, isTrue);
        expect(machine.getState('r2_b')!.isActive, isTrue);
        expect(
          machine.stateString,
          'State(root)/ParallelState(p)/(State(r1)/State(r1_b),State(r2)/State(r2_b))',
        );
      },
    );

    test(
      'local transition from ParallelState to region descendant exits only the target region',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelLocalDownward',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                on: {
                  'jump': .to(
                    target: 'r1_b',
                    kind: .local,
                    action: (_, _) => log.add('action'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    children: [
                      .composite(
                        id: 'r1_a',
                        entry: () => log.add('enter:r1_a'),
                        exit: () => log.add('exit:r1_a'),
                      ),
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('enter:r1_b'),
                        exit: () => log.add('exit:r1_b'),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                        exit: () => log.add('exit:r2_a'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        log.clear();

        expect(await machine.handle('jump'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1')!.isActive, isTrue);
        expect(machine.getState('r1_a')!.isActive, isFalse);
        expect(machine.getState('r1_b')!.isActive, isTrue);
        expect(machine.getState('r2')!.isActive, isTrue);
        expect(machine.getState('r2_a')!.isActive, isTrue);
        expect(
          machine.stateString,
          'State(root)/ParallelState(p)/(State(r1)/State(r1_b),State(r2)/State(r2_a))',
        );
        expect(log, [
          'exit:r1_a',
          'exit:r1',
          'action',
          'enter:r1',
          'enter:r1_b',
        ]);
      },
    );

    test(
      'external transition from ParallelState to region descendant exits ParallelState and all regions',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelExternalDownward',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                on: {
                  'jump': .to(
                    target: 'r1_b',
                    kind: .external,
                    action: (_, _) => log.add('action'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    children: [
                      .composite(
                        id: 'r1_a',
                        entry: () => log.add('enter:r1_a'),
                        exit: () => log.add('exit:r1_a'),
                      ),
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('enter:r1_b'),
                        exit: () => log.add('exit:r1_b'),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                        exit: () => log.add('exit:r2_a'),
                      ),
                      .composite(
                        id: 'r2_b',
                        entry: () => log.add('enter:r2_b'),
                        exit: () => log.add('exit:r2_b'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        log.clear();

        expect(await machine.handle('jump'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1_a')!.isActive, isFalse);
        expect(machine.getState('r1_b')!.isActive, isTrue);
        expect(machine.getState('r2_a')!.isActive, isTrue);
        expect(
          machine.stateString,
          'State(root)/ParallelState(p)/(State(r1)/State(r1_b),State(r2)/State(r2_a))',
        );
        expect(log, [
          'exit:r1_a',
          'exit:r1',
          'exit:r2_a',
          'exit:r2',
          'exit:p',
          'action',
          'enter:p',
          'enter:r1',
          'enter:r1_b',
          'enter:r2',
          'enter:r2_a',
        ]);
      },
    );

    test(
      'upward local transition from region descendant to ParallelState completes only that region without resetting sibling',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelLocalUpward',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    children: [
                      .composite(
                        id: 'r1_a',
                        entry: () => log.add('enter:r1_a'),
                        exit: () => log.add('exit:r1_a'),
                        on: {'step': .to(target: 'r1_b')},
                      ),
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('enter:r1_b'),
                        exit: () => log.add('exit:r1_b'),
                        on: {
                          'complete_r1': .to(
                            target: 'p',
                            kind: .local,
                            action: (_, _) => log.add('action:local'),
                          ),
                          'reset_ext': .to(
                            target: 'p',
                            kind: .external,
                            action: (_, _) => log.add('action:ext'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                        exit: () => log.add('exit:r2_a'),
                        on: {'step': .to(target: 'r2_b')},
                      ),
                      .composite(
                        id: 'r2_b',
                        entry: () => log.add('enter:r2_b'),
                        exit: () => log.add('exit:r2_b'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('step');
        expect(machine.getState('r1_b')!.isActive, isTrue);
        expect(machine.getState('r2_b')!.isActive, isTrue);
        log.clear();

        // Upward .local to p exits only r1_b, keeps r1 active and
        // completed, and leaves sibling r2 untouched in r2_b.
        expect(await machine.handle('complete_r1'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1')!.isActive, isTrue);
        expect(machine.getState('r1_b')!.isActive, isFalse);
        expect(machine.getState('r1_a')!.isActive, isFalse);
        expect(machine.getState('r2')!.isActive, isTrue);
        expect(machine.getState('r2_b')!.isActive, isTrue);
        expect(log, ['exit:r1_b', 'action:local']);

        // External transition r1_b -> p exits and restarts all regions.
        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        m2!.start();
        await m2.handle('step');
        log.clear();
        expect(await m2.handle('reset_ext'), isTrue);
        expect(m2.getState('r1_a')!.isActive, isTrue);
        expect(m2.getState('r2_a')!.isActive, isTrue);
        expect(log, [
          'exit:r1_b',
          'exit:r1',
          'exit:r2_b',
          'exit:r2',
          'exit:p',
          'action:ext',
          'enter:p',
          'enter:r1',
          'enter:r1_a',
          'enter:r2',
          'enter:r2_a',
        ]);
      },
    );

    test(
      'self-transition on ParallelState runs as external per UML 2.5.1 even with default kind: .local',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelSelfExternal',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                on: {
                  'reset': .to(
                    target: 'p',
                    kind: .local,
                    action: (_, _) => log.add('action'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    children: [
                      .composite(
                        id: 'r1_a',
                        entry: () => log.add('enter:r1_a'),
                        exit: () => log.add('exit:r1_a'),
                        on: {'step': .to(target: 'r1_b')},
                      ),
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('enter:r1_b'),
                        exit: () => log.add('exit:r1_b'),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                        exit: () => log.add('exit:r2_a'),
                        on: {'step': .to(target: 'r2_b')},
                      ),
                      .composite(
                        id: 'r2_b',
                        entry: () => log.add('enter:r2_b'),
                        exit: () => log.add('exit:r2_b'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('step');
        log.clear();

        expect(await machine.handle('reset'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1_b')!.isActive, isFalse);
        expect(machine.getState('r2_b')!.isActive, isFalse);
        expect(machine.getState('r1_a')!.isActive, isTrue);
        expect(machine.getState('r2_a')!.isActive, isTrue);
        expect(log, [
          'exit:r1_b',
          'exit:r1',
          'exit:r2_b',
          'exit:r2',
          'exit:p',
          'action',
          'enter:p',
          'enter:r1',
          'enter:r1_a',
          'enter:r2',
          'enter:r2_a',
        ]);
      },
    );

    test(
      'stops dispatching to later regions after an earlier region externally resets the parallel state',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionExternalResetConflict',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {'step': .to(target: 'r1_b')},
                      ),
                      .composite(
                        id: 'r1_b',
                        on: {
                          'reset': .to(
                            target: 'p',
                            kind: .external,
                            action: (_, _) => log.add('r1_b:reset'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(
                        id: 'r2_a',
                        on: {
                          'reset': .to(
                            target: 'r2_b',
                            action: (_, _) => log.add('r2_a:reset'),
                          ),
                        },
                      ),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('step');
        log.clear();

        expect(await machine.handle('reset'), isTrue);

        expect(log, ['exit:p', 'r1_b:reset', 'enter:p']);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1_a')!.isActive, isTrue);
        expect(machine.getState('r2_a')!.isActive, isTrue);
        expect(machine.getState('r2_b')!.isActive, isFalse);
        expect(
          machine.stateString,
          'State(root)/ParallelState(p)/(State(r1)/State(r1_a),State(r2)/State(r2_a))',
        );
      },
    );

    test(
      'upward local transition in r1 does not conflict with r2 while external reset blocks r2',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionLocalResetConflict',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {'step': .to(target: 'r1_b')},
                      ),
                      .composite(
                        id: 'r1_b',
                        on: {
                          'local_up': .to(
                            target: 'p',
                            kind: .local,
                            action: (_, _) => log.add('r1_b:local_up'),
                          ),
                          'ext_reset': .to(
                            target: 'p',
                            kind: .external,
                            action: (_, _) => log.add('r1_b:ext_reset'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(
                        id: 'r2_a',
                        on: {
                          'local_up': .to(
                            target: 'r2_b',
                            action: (_, _) => log.add('r2_a:local_up'),
                          ),
                          'ext_reset': .to(
                            target: 'r2_b',
                            action: (_, _) => log.add('r2_a:ext_reset'),
                          ),
                        },
                      ),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('step');
        log.clear();

        // Upward .local is intra-region, so both r1 and r2 fire.
        expect(await machine.handle('local_up'), isTrue);
        expect(log, ['r1_b:local_up', 'r2_a:local_up']);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1')!.isActive, isTrue);
        expect(machine.getState('r1_b')!.isActive, isFalse);
        expect(machine.getState('r2_b')!.isActive, isTrue);

        // External upward transition escapes p and beats r2 in declaration order.
        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        m2!.start();
        await m2.handle('step');
        log.clear();
        expect(await m2.handle('ext_reset'), isTrue);
        expect(log, ['exit:p', 'r1_b:ext_reset', 'enter:p']);
        expect(m2.getState('r1_a')!.isActive, isTrue);
        expect(m2.getState('r2_a')!.isActive, isTrue);
        expect(m2.getState('r2_b')!.isActive, isFalse);
      },
    );

    test(
      'stops dispatching to later regions after an earlier region re-enters the parallel state via fork',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionForkReentryConflict',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .fork(
                id: 'reenter_fork',
                transitions: [
                  .to(target: 'r1_a'),
                  .to(target: 'r2_a'),
                ],
              ),
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {'step': .to(target: 'r1_b')},
                      ),
                      .composite(
                        id: 'r1_b',
                        on: {
                          'reset': .to(
                            target: 'reenter_fork',
                            action: (_, _) => log.add('r1_b:reset'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    children: [
                      .composite(
                        id: 'r2_a',
                        on: {
                          'reset': .to(
                            target: 'r2_b',
                            action: (_, _) => log.add('r2_a:reset'),
                          ),
                        },
                      ),
                      .composite(id: 'r2_b'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('step');
        log.clear();

        expect(await machine.handle('reset'), isTrue);

        expect(log, ['exit:p', 'r1_b:reset', 'enter:p']);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1_a')!.isActive, isTrue);
        expect(machine.getState('r2_a')!.isActive, isTrue);
        expect(machine.getState('r2_b')!.isActive, isFalse);
      },
    );

    test(
      'pooled completion allows r2 to finish entering before r1 initial FinalState completion exits p',
      () {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelMidEntryExit',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_f',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    completion: [.to(target: 'outside')],
                    children: [.finish(id: 'r1_f')],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_a',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                        exit: () => log.add('exit:r2_a'),
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside', entry: () => log.add('enter:outside')),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('outside')!.isActive, isTrue);
        expect(machine.getState('r2')!.isActive, isFalse);
        expect(machine.getState('r2_a')!.isActive, isFalse);
        expect(machine.stateString, 'State(root)/State(outside)');
        expect(log, [
          'enter:p',
          'enter:r1',
          'enter:r2',
          'enter:r2_a',
          'exit:r1',
          'exit:r2_a',
          'exit:r2',
          'exit:p',
          'enter:outside',
        ]);
      },
    );

    test('terminating machine during r1 entry stops before entering r2', () {
      final log = <String>[];
      final blueprint = MachineBlueprint<String, String>(
        name: 'ParallelMidEntryTerminate',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'term',
                  children: [.terminate(id: 'term')],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2_a',
                  entry: () => log.add('enter:r2'),
                  exit: () => log.add('exit:r2'),
                  children: [
                    .composite(id: 'r2_a', entry: () => log.add('enter:r2_a')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(machine.isRunning, isFalse);
      expect(machine.getState('p')!.isActive, isFalse);
      expect(machine.getState('r1')!.isActive, isFalse);
      expect(machine.getState('r2')!.isActive, isFalse);
      expect(machine.getState('r2_a')!.isActive, isFalse);
      expect(log, isEmpty);
    });

    test(
      'stopping machine inside ParallelState.onEnter skips region entries',
      () {
        final log = <String>[];
        late final Machine<String, String> machine;
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelStopInOnEnter',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () {
                  log.add('enter:p');
                  machine.stop();
                },
                children: [
                  .composite(
                    id: 'r1',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                  ),
                  .composite(
                    id: 'r2',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                  ),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(machine.isRunning, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r1')!.isActive, isFalse);
        expect(machine.getState('r2')!.isActive, isFalse);
        expect(log, ['enter:p']);
      },
    );

    test(
      'pooled completion lets r2 enter before r1 completion resets ParallelState cleanly',
      () {
        final log = <String>[];
        var resetOnce = true;
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelMidEntryReset',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                entry: () => log.add('enter:p'),
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_f',
                    entry: () => log.add('enter:r1'),
                    exit: () => log.add('exit:r1'),
                    completion: [
                      .to(
                        target: 'p',
                        kind: .external,
                        guard: () {
                          if (!resetOnce) return false;
                          resetOnce = false;
                          return true;
                        },
                        action: () => log.add('reset:action'),
                      ),
                    ],
                    children: [.finish(id: 'r1_f')],
                  ),
                  .composite(
                    id: 'r2',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r1')!.isActive, isTrue);
        expect(machine.getState('r2')!.isActive, isTrue);
        expect(log, [
          'enter:p',
          'enter:r1',
          'enter:r2',
          'exit:r1',
          'exit:r2',
          'exit:p',
          'reset:action',
          'enter:p',
          'enter:r1',
          'enter:r2',
        ]);
      },
    );

    test(
      'stop inside parallel region guard skips deferrals and enclosing parallel handlers',
      () async {
        final log = <String>[];
        late Machine<String, String> machine;
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionGuardStop',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                on: {'go': .to(action: (_, _) => log.add('p:go'))},
                children: [
                  .composite(id: 'r1', defer: {'go'}),
                  .composite(
                    id: 'r2',
                    on: {
                      'go': .to(
                        guard: (_, _) {
                          log.add('r2:guard');
                          expect(machine.stop(), isTrue);
                          return false;
                        },
                        action: (_, _) => log.add('r2:go'),
                      ),
                    },
                  ),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle('go'), isFalse);
        expect(machine.isRunning, isFalse);
        expect(log, ['r2:guard']);
      },
    );

    test(
      'stop inside parallel region onExit during upward external transition halts remaining exits cleanly',
      () async {
        final log = <String>[];
        late Machine<String, String> machine;
        final blueprint = MachineBlueprint<String, String>(
          name: 'ParallelRegionExitStop',
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exit: () => log.add('exit:p'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_a',
                    exit: () {
                      log.add('exit:r1');
                      expect(machine.stop(), isTrue);
                    },
                    children: [
                      .composite(
                        id: 'r1_a',
                        on: {
                          'up': .to(
                            target: 'p',
                            kind: .external,
                            action: (_, _) => log.add('up:action'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                  ),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();
        log.clear();

        expect(await machine.handle('up'), isTrue);
        expect(machine.isRunning, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r1')!.isActive, isFalse);
        expect(machine.getState('r2')!.isActive, isFalse);
        expect(log, ['exit:r1', 'exit:r2', 'exit:p']);
      },
    );

    group(
      'Two-phase orthogonal dispatch, conflict resolution, and parallel deferral',
      () {
        test(
          'R1 intra-region transition beats conflicting R2 escaping transition (declaration order)',
          () async {
            final log = <String>[];
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    exit: () => log.add('exit:p'),
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a',
                        children: [
                          .composite(
                            id: 'a',
                            exit: () => log.add('exit:a'),
                            on: {
                              'go': .to(
                                target: 'c',
                                action: (_, _) => log.add('t1:a->c'),
                              ),
                            },
                          ),
                          .composite(id: 'c', entry: () => log.add('enter:c')),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'x',
                        children: [
                          .composite(
                            id: 'x',
                            exit: () => log.add('exit:x'),
                            on: {
                              'go': .to(
                                target: 'outside',
                                action: (_, _) => log.add('t2:x->outside'),
                              ),
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outside',
                    entry: () => log.add('enter:outside'),
                  ),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine!.start();
            log.clear();

            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('p')!.isActive, isTrue);
            expect(machine.getState('c')!.isActive, isTrue);
            expect(machine.getState('x')!.isActive, isTrue);
            expect(machine.getState('outside')!.isActive, isFalse);
            expect(log, ['exit:a', 't1:a->c', 'enter:c']);
          },
        );

        test(
          'R1 escaping transition beats conflicting R2 intra-region transition',
          () async {
            final log = <String>[];
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    exit: () => log.add('exit:p'),
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a',
                        children: [
                          .composite(
                            id: 'a',
                            exit: () => log.add('exit:a'),
                            on: {
                              'go': .to(
                                target: 'outside',
                                action: (_, _) => log.add('t1:a->outside'),
                              ),
                            },
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'x',
                        children: [
                          .composite(
                            id: 'x',
                            exit: () => log.add('exit:x'),
                            on: {
                              'go': .to(
                                target: 'y',
                                action: (_, _) => log.add('t2:x->y'),
                              ),
                            },
                          ),
                          .composite(id: 'y', entry: () => log.add('enter:y')),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outside',
                    entry: () => log.add('enter:outside'),
                  ),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine!.start();
            log.clear();

            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('p')!.isActive, isFalse);
            expect(machine.getState('outside')!.isActive, isTrue);
            expect(machine.getState('y')!.isActive, isFalse);
            expect(log, [
              'exit:a',
              'exit:x',
              'exit:p',
              't1:a->outside',
              'enter:outside',
            ]);
          },
        );

        test(
          'R2 deferral beats R1 escaping transition (PSSM Deferred 004-B)',
          () async {
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a',
                        children: [
                          .composite(
                            id: 'a',
                            on: {'go': .to(target: 'outside')},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'x',
                        children: [
                          .composite(
                            id: 'x',
                            defer: {'go'},
                            on: {'unlock': .to(target: 'y')},
                          ),
                          .composite(id: 'y'),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'outside'),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('p')!.isActive, isTrue);
            expect(machine.getState('outside')!.isActive, isFalse);

            // Once R2 leaves x, deferred 'go' replays and R1 escapes to outside.
            expect(await machine.handle('unlock'), isTrue);
            await machine.settled;
            expect(machine.getState('outside')!.isActive, isTrue);
            expect(machine.getState('p')!.isActive, isFalse);
          },
        );

        test(
          'cross-region guard in R2 observes pre-step active state before R1 fires',
          () async {
            late Machine<String, String> machine;
            bool? sawR1aActiveInR2Guard;

            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'r1a',
                        children: [
                          .composite(
                            id: 'r1a',
                            on: {'tick': .to(target: 'r1b')},
                          ),
                          .composite(id: 'r1b'),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'r2a',
                        children: [
                          .composite(
                            id: 'r2a',
                            on: {
                              'tick': .to(
                                target: 'r2b',
                                guard: (_, _) {
                                  sawR1aActiveInR2Guard = machine
                                      .getState('r1a')!
                                      .isActive;
                                  return sawR1aActiveInR2Guard!;
                                },
                              ),
                            },
                          ),
                          .composite(id: 'r2b'),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            );

            final (compiled, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(await machine.handle('tick'), isTrue);
            expect(sawR1aActiveInR2Guard, isTrue);
            expect(machine.getState('r1b')!.isActive, isTrue);
            expect(machine.getState('r2b')!.isActive, isTrue);
          },
        );

        test(
          'nested ParallelState conflict resolution keeps non-conflicting sibling transitions and drops conflicting escapes',
          () async {
            final log = <String>[];
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'outerP',
                children: [
                  .parallel(
                    id: 'outerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'ir1',
                            initial: 'ir1a',
                            children: [
                              .composite(
                                id: 'ir1a',
                                on: {
                                  'ev': .to(
                                    target: 'ir1b',
                                    action: (_, _) => log.add('ir1'),
                                  ),
                                },
                              ),
                              .composite(id: 'ir1b'),
                            ],
                          ),
                          .composite(
                            id: 'ir2',
                            initial: 'ir2a',
                            children: [
                              .composite(
                                id: 'ir2a',
                                on: {
                                  'ev': .to(
                                    target: 'outside',
                                    action: (_, _) => log.add('ir2_escape'),
                                  ),
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'r2a',
                        children: [
                          .composite(
                            id: 'r2a',
                            on: {
                              'ev': .to(
                                target: 'r2b',
                                action: (_, _) => log.add('r2'),
                              ),
                            },
                          ),
                          .composite(id: 'r2b'),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'outside'),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('ev'), isTrue);
            // ir1 beats ir2's escape inside innerP, so both ir1 and r2 fire.
            expect(log, ['ir1', 'r2']);
            expect(machine.getState('ir1b')!.isActive, isTrue);
            expect(machine.getState('ir2a')!.isActive, isTrue);
            expect(machine.getState('r2b')!.isActive, isTrue);
            expect(machine.getState('outside')!.isActive, isFalse);
          },
        );

        test(
          'dynamic ChoiceState escaping ParallelState during Phase 2 halts R2 transition',
          () async {
            final log = <String>[];
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'r1a',
                        children: [
                          .composite(
                            id: 'r1a',
                            on: {
                              'go': .to(
                                target: 'c1',
                                action: (_, _) => log.add('r1->c1'),
                              ),
                            },
                          ),
                          .choice(
                            id: 'c1',
                            defaultTransition: .to(
                              target: 'outside',
                              action: (_, _) => log.add('c1->outside'),
                            ),
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'r2a',
                        children: [
                          .composite(
                            id: 'r2a',
                            on: {
                              'go': .to(
                                target: 'r2b',
                                action: (_, _) => log.add('r2->r2b'),
                              ),
                            },
                          ),
                          .composite(id: 'r2b'),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'outside'),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile();
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('outside')!.isActive, isTrue);
            expect(machine.getState('r2b')!.isActive, isFalse);
            expect(log, ['r1->c1', 'c1->outside']);
          },
        );

        test(
          'ParallelBlueprint.defer copies via copyWith and renders in PlantUML',
          () {
            final p = ParallelBlueprint<String, String>(
              id: 'p',
              defer: {'hold'},
              children: [
                .composite(id: 'r1'),
                .composite(id: 'r2'),
              ],
            );
            final copied = p.copyWith(defer: {'hold', 'wait'});
            expect(copied.defer, {'hold', 'wait'});

            final uml = MachineBlueprint<String, String>(
              root: copied,
            ).toPlantUml();
            expect(uml, contains(r'  p : defer:\l  hold,\l  wait,'));
          },
        );

        test('earlier intra-region transition blocks later region escaping via '
            'local ForkState or Junction -> ForkState', () async {
          for (final viaJunction in [false, true]) {
            final bp = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'p1',
                children: [
                  .parallel(
                    id: 'p1',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'r1a',
                        children: [
                          .composite(
                            id: 'r1a',
                            on: {'go': .to(target: 'r1b')},
                          ),
                          .composite(id: 'r1b'),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'r2a',
                        children: [
                          .composite(
                            id: 'r2a',
                            on: {
                              'go': .to(
                                target: viaJunction ? 'j_to_fork' : 'f_out',
                              ),
                            },
                          ),
                          if (viaJunction)
                            .junction(
                              id: 'j_to_fork',
                              transitions: [.to(target: 'f_out')],
                            ),
                          .fork(
                            id: 'f_out',
                            transitions: [
                              .to(target: 'p2_r1'),
                              .to(target: 'p2_r2'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .parallel(
                    id: 'p2',
                    children: [
                      .composite(id: 'p2_r1'),
                      .composite(id: 'p2_r2'),
                    ],
                  ),
                ],
              ),
            );

            final (machine, errors) = bp.compile();
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('p1')!.isActive, isTrue);
            expect(machine.getState('r1b')!.isActive, isTrue);
            expect(machine.getState('r2a')!.isActive, isTrue);
            expect(machine.getState('p2')!.isActive, isFalse);
          }
        });

        test(
          'local downward transition into an emptied nested ParallelState '
          're-enters inactive sibling regions without re-entering active ones',
          () async {
            for (final viaJunction in [false, true]) {
              final log = <String>[];
              final bp = MachineBlueprint<String, String>(
                root: .composite(
                  id: 'root',
                  initial: 'outerP',
                  children: [
                    .parallel(
                      id: 'outerP',
                      children: [
                        .parallel(
                          id: 'innerP',
                          on: {
                            'reopen_r1': .to(
                              target: viaJunction ? 'j_reopen' : 'r1',
                              kind: .local,
                            ),
                          },
                          children: [
                            .composite(
                              id: 'r1',
                              initial: 'r1a',
                              entry: () => log.add('enter:r1'),
                              exit: () => log.add('exit:r1'),
                              children: [
                                .composite(
                                  id: 'r1a',
                                  entry: () => log.add('enter:r1a'),
                                  on: {
                                    'up_outer': .to(
                                      target: 'outerP',
                                      kind: .local,
                                    ),
                                  },
                                ),
                                if (viaJunction)
                                  .junction(
                                    id: 'j_reopen',
                                    transitions: [.to(target: 'r1')],
                                  ),
                              ],
                            ),
                            .composite(
                              id: 'r2',
                              initial: 'r2a',
                              entry: () => log.add('enter:r2'),
                              exit: () => log.add('exit:r2'),
                              children: [
                                .composite(
                                  id: 'r2a',
                                  entry: () => log.add('enter:r2a'),
                                  on: {'ping_r2': .to(target: 'r2b')},
                                ),
                                .composite(id: 'r2b'),
                              ],
                            ),
                          ],
                        ),
                        .composite(id: 'outerR2'),
                      ],
                    ),
                  ],
                ),
              );

              final (machine, errors) = bp.compile();
              expect(errors, isEmpty);
              machine!.start();

              // Upward .local to outerP empties innerP's regions while keeping
              // innerP active.
              expect(await machine.handle('up_outer'), isTrue);
              expect(machine.getState('innerP')!.isActive, isTrue);
              expect(machine.getState('r1')!.isActive, isFalse);
              expect(machine.getState('r2')!.isActive, isFalse);

              // Reopening innerP locally to r1 must also re-enter inactive r2.
              log.clear();
              expect(await machine.handle('reopen_r1'), isTrue);
              expect(machine.getState('r1a')!.isActive, isTrue);
              expect(machine.getState('r2a')!.isActive, isTrue);
              expect(log, ['enter:r1', 'enter:r1a', 'enter:r2', 'enter:r2a']);

              // r2 must handle events normally after re-entry.
              expect(await machine.handle('ping_r2'), isTrue);
              expect(machine.getState('r2b')!.isActive, isTrue);

              // Reopening r1 again while r2 is active must NOT re-enter r2.
              log.clear();
              expect(await machine.handle('reopen_r1'), isTrue);
              expect(machine.getState('r1a')!.isActive, isTrue);
              expect(machine.getState('r2b')!.isActive, isTrue);
              expect(log, ['exit:r1', 'enter:r1', 'enter:r1a']);
            }
          },
        );

        test('earlier intra-region transition blocks later region escaping via '
            'target initial junction chain', () async {
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'P',
              children: [
                .parallel(
                  id: 'P',
                  children: [
                    .composite(
                      id: 'R1',
                      initial: 'r1a',
                      children: [
                        .composite(
                          id: 'r1a',
                          on: {'go': .to(target: 'r1b')},
                        ),
                        .composite(id: 'r1b'),
                      ],
                    ),
                    .composite(
                      id: 'R2',
                      initial: 'r2a',
                      children: [
                        .composite(
                          id: 'r2a',
                          on: {'go': .to(target: 'sub')},
                        ),
                        .composite(
                          id: 'sub',
                          initial: 'j_escape',
                          children: [
                            .junction(
                              id: 'j_escape',
                              transitions: [.to(target: 'outside')],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'outside'),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(await machine.handle('go'), isTrue);
          expect(machine.getState('P')!.isActive, isTrue);
          expect(machine.getState('r1b')!.isActive, isTrue);
          expect(machine.getState('r2a')!.isActive, isTrue);
          expect(machine.getState('sub')!.isActive, isFalse);
          expect(machine.getState('outside')!.isActive, isFalse);
        });

        test(
          'earlier intra-region transition blocks emptied nested ParallelState '
          'reopen whose inactive sibling initial junction escapes outer parallel',
          () async {
            var escapeOnReopen = false;
            final bp = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'outerP',
                children: [
                  .parallel(
                    id: 'outerP',
                    children: [
                      .composite(
                        id: 'outerR1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'go': .to(target: 'a2')},
                          ),
                          .composite(id: 'a2'),
                        ],
                      ),
                      .parallel(
                        id: 'innerP',
                        on: {'go': .to(target: 'r1', kind: .local)},
                        children: [
                          .composite(
                            id: 'r1',
                            initial: 'r1a',
                            children: [
                              .composite(
                                id: 'r1a',
                                on: {
                                  'empty_inner': .to(
                                    target: 'outerP',
                                    kind: .local,
                                  ),
                                },
                              ),
                            ],
                          ),
                          .composite(
                            id: 'r2',
                            initial: 'j_escape',
                            children: [
                              .junction(
                                id: 'j_escape',
                                transitions: [
                                  .to(
                                    target: 'outside',
                                    guard: (_, _) => escapeOnReopen,
                                  ),
                                  .to(target: 'r2a'),
                                ],
                              ),
                              .composite(id: 'r2a'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'outside'),
                ],
              ),
            );

            final (machine, errors) = bp.compile();
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('empty_inner'), isTrue);
            expect(machine.getState('innerP')!.isActive, isTrue);
            expect(machine.getState('r1')!.isActive, isFalse);
            expect(machine.getState('r2')!.isActive, isFalse);

            escapeOnReopen = true;
            expect(await machine.handle('go'), isTrue);
            expect(machine.getState('outerP')!.isActive, isTrue);
            expect(machine.getState('a2')!.isActive, isTrue);
            expect(machine.getState('innerP')!.isActive, isTrue);
            expect(machine.getState('r1')!.isActive, isFalse);
            expect(machine.getState('r2')!.isActive, isFalse);
            expect(machine.getState('outside')!.isActive, isFalse);
          },
        );

        test(
          'stop() isolates throwing onExit so sibling regions and ancestors '
          'exit cleanly, cancels timers and tokens, and notifies stop/settled',
          () {
            fakeAsync((async) {
              final log = <String>[];
              var r1TokenCancelled = false;
              var r2TokenCancelled = false;
              var pTokenCancelled = false;
              var anyTimerFired = false;
              var stoppedNotified = false;
              var settledEmitted = false;
              var settledClosed = false;

              final bp = MachineBlueprint<String, String>(
                root: .composite(
                  id: 'root',
                  initial: 'p',
                  exit: () => log.add('exit:root'),
                  children: [
                    .parallel(
                      id: 'p',
                      exit: () => log.add('exit:p'),
                      doActivity: (token) {
                        token.whenCancelled(() => pTokenCancelled = true);
                        return Completer<void>().future;
                      },
                      after: [
                        .to(
                          duration: const Duration(seconds: 5),
                          action: () => anyTimerFired = true,
                        ),
                      ],
                      children: [
                        .composite(
                          id: 'r1',
                          doActivity: (token) {
                            token.whenCancelled(() => r1TokenCancelled = true);
                            return Completer<void>().future;
                          },
                          after: [
                            .to(
                              duration: const Duration(seconds: 5),
                              action: () => anyTimerFired = true,
                            ),
                          ],
                          exit: () {
                            log.add('exit:r1');
                            throw StateError('r1 exit boom');
                          },
                        ),
                        .composite(
                          id: 'r2',
                          doActivity: (token) {
                            token.whenCancelled(() => r2TokenCancelled = true);
                            return Completer<void>().future;
                          },
                          after: [
                            .to(
                              duration: const Duration(seconds: 5),
                              action: () => anyTimerFired = true,
                            ),
                          ],
                          exit: () => log.add('exit:r2'),
                        ),
                      ],
                    ),
                  ],
                ),
              );

              final (machine, errors) = bp.compile(
                observer: _StopTrackingObserver(() => stoppedNotified = true),
              );
              expect(errors, isEmpty);
              machine!.onSettled.listen(
                (_) => settledEmitted = true,
                onDone: () => settledClosed = true,
              );
              machine.start();
              settledEmitted = false;

              expect(
                () => machine.stop(),
                throwsA(
                  isA<StateError>().having(
                    (e) => e.message,
                    'message',
                    'r1 exit boom',
                  ),
                ),
              );
              async.flushMicrotasks();

              expect(log, ['exit:r1', 'exit:r2', 'exit:p', 'exit:root']);
              expect(machine.isRunning, isFalse);
              expect(machine.getState('r1')!.isActive, isFalse);
              expect(machine.getState('r2')!.isActive, isFalse);
              expect(machine.getState('p')!.isActive, isFalse);
              expect(machine.getState('root')!.isActive, isFalse);
              expect(r1TokenCancelled, isTrue);
              expect(r2TokenCancelled, isTrue);
              expect(pTokenCancelled, isTrue);
              expect(stoppedNotified, isTrue);
              expect(settledEmitted, isTrue);
              expect(settledClosed, isTrue);
              expect(async.pendingTimers, isEmpty);

              async.elapse(const Duration(seconds: 10));
              expect(anyTimerFired, isFalse);
            });
          },
        );
      },
    );
  });
}

final class _StopTrackingObserver extends MachineObserver<String, String> {
  final void Function() onStopped;

  const _StopTrackingObserver(this.onStopped);

  @override
  void onMachineStopped(Machine<String, String> machine) => onStopped();
}
