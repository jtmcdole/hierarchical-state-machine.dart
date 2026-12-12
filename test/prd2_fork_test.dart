import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'test_observer.dart';

enum States {
  s,
  s1,
  s2,
  s21,
  s211,
  s212,
  s22,
  s221,
  s222,
  s3,
  s31,
  s32,
  fork,
  fork2,
  invalidFork,
}

enum Events { fork, fork2, invalidFork }

void main() {
  group('ForkState Semantics', () {
    test(
      'ForkState enters multiple orthogonal regions at specified states',
      () async {
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.s,
            initial: States.s1,
            children: [
              .composite(
                id: States.s1,
                on: {Events.fork: .to(target: States.fork)},
              ),
              .parallel(
                id: States.s2,
                children: [
                  .composite(
                    id: States.s21,
                    initial: States.s211,
                    children: [
                      .composite(id: States.s211),
                      .composite(id: States.s212),
                    ],
                  ),
                  .composite(
                    id: States.s22,
                    initial: States.s221,
                    children: [
                      .composite(id: States.s221),
                      .composite(id: States.s222),
                    ],
                  ),
                ],
              ),
              .fork(
                id: States.fork,
                transitions: [
                  .to(target: States.s212),
                  .to(target: States.s222),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        expect(machine, isNotNull);

        machine!.start();
        expect(
          machine.stateString,
          contains('State(States.s)/State(States.s1)'),
        );

        await machine.handle(Events.fork);

        // Should be in S2 and its orthogonal regions
        expect(machine.stateString, contains('ParallelState(States.s2)'));
        expect(
          machine.stateString,
          contains('State(States.s21)/State(States.s212)'),
        );
        expect(
          machine.stateString,
          contains('State(States.s22)/State(States.s222)'),
        );
      },
    );

    test('ForkState does not have to be parent to LCA', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.s,
          initial: States.s1,
          children: [
            .composite(
              id: States.s1,
              on: {Events.fork: .to(target: States.fork)},
              children: [
                .fork(
                  id: States.fork,
                  transitions: [
                    .to(target: States.s212),
                    .to(target: States.s222),
                  ],
                ),
              ],
            ),
            .parallel(
              id: States.s2,
              children: [
                .composite(
                  id: States.s21,
                  initial: States.s211,
                  children: [
                    .composite(id: States.s211),
                    .composite(id: States.s212),
                  ],
                ),
                .composite(
                  id: States.s22,
                  initial: States.s221,
                  children: [
                    .composite(id: States.s221),
                    .composite(id: States.s222),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      expect(errors, isEmpty);
      expect(machine, isNotNull);

      machine!.start();
      expect(machine.stateString, contains('State(States.s)/State(States.s1)'));

      await machine.handle(Events.fork);

      // Should be in S2 and its orthogonal regions
      expect(machine.stateString, contains('ParallelState(States.s2)'));
      expect(
        machine.stateString,
        contains('State(States.s21)/State(States.s212)'),
      );
      expect(
        machine.stateString,
        contains('State(States.s22)/State(States.s222)'),
      );
    });

    test(
      'Invalid fork (less than 2 targets) returns compilation error',
      () async {
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.s,
            children: [
              .parallel(
                id: States.s2,
                children: [.composite(id: States.s21)],
              ),
              .fork(
                id: States.invalidFork,
                transitions: [.to(target: States.s21)],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors.any(
            (e) =>
                e is ForkValidationError &&
                e.message.contains('at least two target transitions'),
          ),
          isTrue,
        );
      },
    );

    test(
      'Invalid fork (targets in same region) returns compilation error',
      () async {
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.s,
            children: [
              .parallel(
                id: States.s2,
                children: [
                  .composite(
                    id: States.s21,
                    children: [
                      .composite(id: States.s211),
                      .composite(id: States.s212),
                    ],
                  ),
                  .composite(
                    id: States.s22,
                    children: [.composite(id: States.s221)],
                  ),
                ],
              ),
              .fork(
                id: States.invalidFork,
                transitions: [
                  .to(target: States.s211),
                  .to(target: States.s212),
                  .to(target: States.s221),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors.any(
            (e) =>
                e is ForkValidationError &&
                e.message.contains(
                  'Multiple targets detected for the same orthogonal region',
                ),
          ),
          isTrue,
        );
      },
    );

    test('Invalid fork (LCA not Parallel) returns compilation error', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.s,
          children: [
            .composite(id: States.s1),
            .composite(id: States.s2),
            .fork(
              id: States.invalidFork,
              transitions: [
                .to(target: States.s1),
                .to(target: States.s2),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(machine, isNull);
      expect(errors, isNotEmpty);
      expect(
        errors.any(
          (e) =>
              e is ForkValidationError &&
              e.message.contains(
                'The Lowest Common Ancestor of all fork targets must be a ParallelState. Found:',
              ),
        ),
        isTrue,
      );
    });

    test('Nested Fork works correctly', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.s,
          initial: States.s1,
          children: [
            .composite(
              id: States.s1,
              on: {Events.fork: .to(target: States.fork)},
            ),
            .parallel(
              id: States.s2,
              children: [
                .composite(
                  id: States.s21,
                  initial: States.s211,
                  children: [.composite(id: States.s211)],
                ),
                .composite(
                  id: States.s22,
                  initial: States.s3,
                  children: [
                    .parallel(
                      id: States.s3,
                      children: [
                        .composite(id: States.s31),
                        .composite(id: States.s32),
                      ],
                    ),
                    .fork(
                      id: States.fork2,
                      transitions: [
                        .to(target: States.s31),
                        .to(target: States.s32),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .fork(
              id: States.fork,
              transitions: [
                .to(target: States.s211),
                .to(target: States.fork2),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      expect(errors, isEmpty);
      expect(machine, isNotNull);

      machine!.start();
      await machine.handle(Events.fork);

      // Verify states
      expect(machine.stateString, contains('ParallelState(States.s2)'));
      expect(
        machine.stateString,
        contains('State(States.s21)/State(States.s211)'),
      );
      expect(
        machine.stateString,
        contains('State(States.s22)/ParallelState(States.s3)'),
      );
      expect(machine.stateString, contains('State(States.s31)'));
      expect(machine.stateString, contains('State(States.s32)'));
    });

    test(
      'Cross-region fork targeting parallel state in sibling region returns compilation error',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                children: [
                  .composite(
                    id: 'outerR1',
                    initial: 'outerR1a',
                    children: [
                      .composite(
                        id: 'outerR1a',
                        on: {'go': .to(target: 'fork')},
                      ),
                      .fork(
                        id: 'fork',
                        transitions: [
                          .to(target: 'innerR1b'),
                          .to(target: 'innerR2b'),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'innerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'innerR1',
                            initial: 'innerR1a',
                            children: [
                              .composite(id: 'innerR1a'),
                              .composite(id: 'innerR1b'),
                            ],
                          ),
                          .composite(
                            id: 'innerR2',
                            initial: 'innerR2a',
                            children: [
                              .composite(id: 'innerR2a'),
                              .composite(id: 'innerR2b'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(machine, isNull);
        expect(
          errors,
          contains(
            isA<TransitionError<String>>()
                .having((e) => e.baseId, 'baseId', 'fork')
                .having((e) => e.targetId, 'targetId', 'innerP'),
          ),
        );
      },
    );

    test(
      'Same-region nested fork targeting parallel state in same region compiles and runs',
      () async {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                children: [
                  .composite(
                    id: 'outerR1',
                    initial: 'outerR1a',
                    children: [
                      .composite(
                        id: 'outerR1a',
                        on: {'go': .to(target: 'fork')},
                      ),
                      .fork(
                        id: 'fork',
                        transitions: [
                          .to(target: 'innerR1b'),
                          .to(target: 'innerR2b'),
                        ],
                      ),
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'innerR1',
                            initial: 'innerR1a',
                            children: [
                              .composite(id: 'innerR1a'),
                              .composite(id: 'innerR1b'),
                            ],
                          ),
                          .composite(
                            id: 'innerR2',
                            initial: 'innerR2a',
                            children: [
                              .composite(id: 'innerR2a'),
                              .composite(id: 'innerR2b'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'outerR2a',
                    children: [.composite(id: 'outerR2a')],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        expect(machine, isNotNull);

        machine!.start();
        await machine.handle('go');

        expect(machine.getState('outerP')!.isActive, isTrue);
        expect(machine.getState('outerR1')!.isActive, isTrue);
        expect(machine.getState('outerR1a')!.isActive, isFalse);
        expect(machine.getState('outerR2')!.isActive, isTrue);
        expect(machine.getState('outerR2a')!.isActive, isTrue);
        expect(machine.getState('innerP')!.isActive, isTrue);
        expect(machine.getState('innerR1b')!.isActive, isTrue);
        expect(machine.getState('innerR2b')!.isActive, isTrue);
      },
    );

    test(
      'Fork targeting terminate state in earlier region stops before entering later region',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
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
                  .to(target: 'term'),
                  .to(target: 'r2_a'),
                ],
              ),
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    children: [.terminate(id: 'term')],
                  ),
                  .composite(
                    id: 'r2',
                    entry: () => log.add('enter:r2'),
                    exit: () => log.add('exit:r2'),
                    children: [
                      .composite(
                        id: 'r2_a',
                        entry: () => log.add('enter:r2_a'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('go');

        expect(machine.isRunning, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r2')!.isActive, isFalse);
        expect(machine.getState('r2_a')!.isActive, isFalse);
        expect(log, isEmpty);
      },
    );

    test(
      'Fork into nested parallel stops entering remaining outer siblings and inner parallel when earlier outer sibling exits',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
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
                  .to(target: 'innerR1a'),
                  .to(target: 'innerR2a'),
                ],
              ),
              .parallel(
                id: 'outerP',
                children: [
                  .composite(
                    id: 'outerR0',
                    initial: 'outerR0_f',
                    completion: [.to(target: 'outside')],
                    children: [.finish(id: 'outerR0_f')],
                  ),
                  .composite(
                    id: 'outerR1',
                    entry: () => log.add('enter:outerR1'),
                    children: [
                      .parallel(
                        id: 'innerP',
                        entry: () => log.add('enter:innerP'),
                        children: [
                          .composite(
                            id: 'innerR1',
                            children: [.composite(id: 'innerR1a')],
                          ),
                          .composite(
                            id: 'innerR2',
                            children: [.composite(id: 'innerR2a')],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    entry: () => log.add('enter:outerR2'),
                    exit: () => log.add('exit:outerR2'),
                  ),
                ],
              ),
              .composite(id: 'outside', entry: () => log.add('enter:outside')),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('go');

        expect(machine.getState('outerP')!.isActive, isFalse);
        expect(machine.getState('outside')!.isActive, isTrue);
        expect(machine.getState('outerR1')!.isActive, isFalse);
        expect(machine.getState('innerP')!.isActive, isFalse);
        expect(machine.getState('outerR2')!.isActive, isFalse);
        expect(log, ['enter:outside']);
      },
    );

    test(
      'Fork into nested parallel stops entering later outer siblings when earlier fork target terminates',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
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
                  .to(target: 'innerTerm'),
                  .to(target: 'innerR2a'),
                ],
              ),
              .parallel(
                id: 'outerP',
                entry: () => log.add('enter:outerP'),
                children: [
                  .composite(
                    id: 'outerR1',
                    entry: () => log.add('enter:outerR1'),
                    children: [
                      .parallel(
                        id: 'innerP',
                        entry: () => log.add('enter:innerP'),
                        children: [
                          .composite(
                            id: 'innerR1',
                            children: [.terminate(id: 'innerTerm')],
                          ),
                          .composite(
                            id: 'innerR2',
                            children: [
                              .composite(
                                id: 'innerR2a',
                                entry: () => log.add('enter:innerR2a'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    entry: () => log.add('enter:outerR2'),
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('go');

        expect(machine.isRunning, isFalse);
        expect(log, ['enter:outerP', 'enter:outerR1', 'enter:innerP']);
      },
    );

    test(
      'stop called inside fork branch action skips remaining branch actions and target entry',
      () async {
        final log = <String>[];
        late Machine<String, String> machine;
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            exit: () => log.add('root:exit'),
            children: [
              .composite(
                id: 'idle',
                exit: () => log.add('idle:exit'),
                on: {'go': .to(target: 'fork')},
              ),
              .fork(
                id: 'fork',
                transitions: [
                  .to(
                    target: 'r1b',
                    action: (_, _) {
                      log.add('fork:branch1');
                      expect(machine.stop(), isTrue);
                    },
                  ),
                  .to(target: 'r2b', action: (_, _) => log.add('fork:branch2')),
                ],
              ),
              .parallel(
                id: 'p',
                entry: () => log.add('p:enter'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1a',
                    entry: () => log.add('r1:enter'),
                    children: [
                      .composite(id: 'r1a'),
                      .composite(id: 'r1b', entry: () => log.add('r1b:enter')),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2a',
                    entry: () => log.add('r2:enter'),
                    children: [
                      .composite(id: 'r2a'),
                      .composite(id: 'r2b', entry: () => log.add('r2b:enter')),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle('go'), isTrue);
        await machine.settled.timeout(const Duration(seconds: 1));

        expect(machine.isRunning, isFalse);
        expect(machine.root.isActive, isFalse);
        expect(machine.getState('idle')!.isActive, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r1')!.isActive, isFalse);
        expect(machine.getState('r1b')!.isActive, isFalse);
        expect(machine.getState('r2')!.isActive, isFalse);
        expect(machine.getState('r2b')!.isActive, isFalse);
        expect(log, ['idle:exit', 'fork:branch1', 'root:exit']);
      },
    );

    test(
      'stop called inside exit callback during fork transition skips branch actions and target entry',
      () async {
        final log = <String>[];
        late Machine<String, String> machine;
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            exit: () => log.add('root:exit'),
            children: [
              .composite(
                id: 'idle',
                exit: () {
                  log.add('idle:exit');
                  expect(machine.stop(), isTrue);
                },
                on: {'go': .to(target: 'fork')},
                children: [
                  .fork(
                    id: 'fork',
                    transitions: [
                      .to(
                        target: 'r1b',
                        action: (_, _) => log.add('fork:branch1'),
                      ),
                      .to(
                        target: 'r2b',
                        action: (_, _) => log.add('fork:branch2'),
                      ),
                    ],
                  ),
                ],
              ),
              .parallel(
                id: 'p',
                entry: () => log.add('p:enter'),
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1a',
                    children: [
                      .composite(id: 'r1a'),
                      .composite(id: 'r1b', entry: () => log.add('r1b:enter')),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2a',
                    children: [
                      .composite(id: 'r2a'),
                      .composite(id: 'r2b', entry: () => log.add('r2b:enter')),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle('go'), isTrue);
        await machine.settled.timeout(const Duration(seconds: 1));

        expect(machine.isRunning, isFalse);
        expect(machine.root.isActive, isFalse);
        expect(machine.getState('idle')!.isActive, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('r1b')!.isActive, isFalse);
        expect(machine.getState('r2b')!.isActive, isFalse);
        expect(log, ['idle:exit', 'root:exit']);
      },
    );
  });
}
