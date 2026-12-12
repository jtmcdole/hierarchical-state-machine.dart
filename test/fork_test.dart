// ignore_for_file: constant_identifier_names, non_constant_identifier_names

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

enum _ForkStates {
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

enum _ForkEvents { fork }

enum _PssmForkStates {
  root,
  wait,
  s1,
  // Region 1
  s1_r1,
  s1_1,
  // Region 2
  s1_r2,
  s1_2,
  // Region 3
  s1_r3,
  s1_3,

  // Fork 002
  s1_1_nested,
  s1_1_rA,
  s1_1_1,
  s1_1_rB,
  s1_2_1,

  // Intermediate composite container and outer parallel tests
  container,
  outerP,
  outerR1,
  outerR2,
  outerR2a,
  innerP,
  innerR1,
  innerR1a,
  innerR1b,
  innerR2,
  innerR2a,
  innerR2b,

  fork,
}

enum _PssmForkEvents { start }

void main() {
  group('ForkState Semantics', () {
    test(
      'ForkState enters multiple orthogonal regions at specified states',
      () async {
        final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
          root: .composite(
            id: _ForkStates.s,
            initial: _ForkStates.s1,
            children: [
              .composite(
                id: _ForkStates.s1,
                on: {_ForkEvents.fork: .to(target: _ForkStates.fork)},
              ),
              .parallel(
                id: _ForkStates.s2,
                children: [
                  .composite(
                    id: _ForkStates.s21,
                    initial: _ForkStates.s211,
                    children: [
                      .composite(id: _ForkStates.s211),
                      .composite(id: _ForkStates.s212),
                    ],
                  ),
                  .composite(
                    id: _ForkStates.s22,
                    initial: _ForkStates.s221,
                    children: [
                      .composite(id: _ForkStates.s221),
                      .composite(id: _ForkStates.s222),
                    ],
                  ),
                ],
              ),
              .fork(
                id: _ForkStates.fork,
                transitions: [
                  .to(target: _ForkStates.s212),
                  .to(target: _ForkStates.s222),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        expect(machine, isNotNull);

        machine!.start();
        expect(
          machine.stateString,
          contains('State(_ForkStates.s)/State(_ForkStates.s1)'),
        );

        await machine.handle(_ForkEvents.fork);

        // Should be in S2 and its orthogonal regions
        expect(machine.stateString, contains('ParallelState(_ForkStates.s2)'));
        expect(
          machine.stateString,
          contains('State(_ForkStates.s21)/State(_ForkStates.s212)'),
        );
        expect(
          machine.stateString,
          contains('State(_ForkStates.s22)/State(_ForkStates.s222)'),
        );
      },
    );

    test('ForkState does not have to be parent to LCA', () async {
      final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
        root: .composite(
          id: _ForkStates.s,
          initial: _ForkStates.s1,
          children: [
            .composite(
              id: _ForkStates.s1,
              on: {_ForkEvents.fork: .to(target: _ForkStates.fork)},
              children: [
                .fork(
                  id: _ForkStates.fork,
                  transitions: [
                    .to(target: _ForkStates.s212),
                    .to(target: _ForkStates.s222),
                  ],
                ),
              ],
            ),
            .parallel(
              id: _ForkStates.s2,
              children: [
                .composite(
                  id: _ForkStates.s21,
                  initial: _ForkStates.s211,
                  children: [
                    .composite(id: _ForkStates.s211),
                    .composite(id: _ForkStates.s212),
                  ],
                ),
                .composite(
                  id: _ForkStates.s22,
                  initial: _ForkStates.s221,
                  children: [
                    .composite(id: _ForkStates.s221),
                    .composite(id: _ForkStates.s222),
                  ],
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
      expect(
        machine.stateString,
        contains('State(_ForkStates.s)/State(_ForkStates.s1)'),
      );

      await machine.handle(_ForkEvents.fork);

      // Should be in S2 and its orthogonal regions
      expect(machine.stateString, contains('ParallelState(_ForkStates.s2)'));
      expect(
        machine.stateString,
        contains('State(_ForkStates.s21)/State(_ForkStates.s212)'),
      );
      expect(
        machine.stateString,
        contains('State(_ForkStates.s22)/State(_ForkStates.s222)'),
      );
    });

    test(
      'Invalid fork (less than 2 targets) returns compilation error',
      () async {
        final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
          root: .composite(
            id: _ForkStates.s,
            children: [
              .parallel(
                id: _ForkStates.s2,
                children: [.composite(id: _ForkStates.s21)],
              ),
              .fork(
                id: _ForkStates.invalidFork,
                transitions: [.to(target: _ForkStates.s21)],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors,
          contains(
            isA<ForkValidationError<_ForkStates>>()
                .having((e) => e.forkId, 'forkId', _ForkStates.invalidFork)
                .having(
                  (e) => e.message,
                  'message',
                  contains('at least two target transitions'),
                ),
          ),
        );
      },
    );

    test(
      'Invalid fork (targets in same region) returns compilation error',
      () async {
        final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
          root: .composite(
            id: _ForkStates.s,
            children: [
              .parallel(
                id: _ForkStates.s2,
                children: [
                  .composite(
                    id: _ForkStates.s21,
                    children: [
                      .composite(id: _ForkStates.s211),
                      .composite(id: _ForkStates.s212),
                    ],
                  ),
                  .composite(
                    id: _ForkStates.s22,
                    children: [.composite(id: _ForkStates.s221)],
                  ),
                ],
              ),
              .fork(
                id: _ForkStates.invalidFork,
                transitions: [
                  .to(target: _ForkStates.s211),
                  .to(target: _ForkStates.s212),
                  .to(target: _ForkStates.s221),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors,
          contains(
            isA<ForkValidationError<_ForkStates>>()
                .having((e) => e.forkId, 'forkId', _ForkStates.invalidFork)
                .having(
                  (e) => e.message,
                  'message',
                  contains('exceeds the number of orthogonal regions'),
                ),
          ),
        );
        expect(
          errors,
          contains(
            isA<ForkValidationError<_ForkStates>>()
                .having((e) => e.forkId, 'forkId', _ForkStates.invalidFork)
                .having(
                  (e) => e.message,
                  'message',
                  contains(
                    'Multiple targets detected for the same orthogonal region',
                  ),
                ),
          ),
        );
      },
    );

    test('Invalid fork (LCA not Parallel) returns compilation error', () async {
      final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
        root: .composite(
          id: _ForkStates.s,
          children: [
            .composite(id: _ForkStates.s1),
            .composite(id: _ForkStates.s2),
            .fork(
              id: _ForkStates.invalidFork,
              transitions: [
                .to(target: _ForkStates.s1),
                .to(target: _ForkStates.s2),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(machine, isNull);
      expect(errors, isNotEmpty);
      expect(
        errors,
        contains(
          isA<ForkValidationError<_ForkStates>>()
              .having((e) => e.forkId, 'forkId', _ForkStates.invalidFork)
              .having(
                (e) => e.message,
                'message',
                contains(
                  'The Lowest Common Ancestor of all fork targets must be a ParallelState. Found:',
                ),
              ),
        ),
      );
    });

    test('Nested Fork works correctly', () async {
      final machineDef = MachineBlueprint<_ForkStates, _ForkEvents>(
        root: .composite(
          id: _ForkStates.s,
          initial: _ForkStates.s1,
          children: [
            .composite(
              id: _ForkStates.s1,
              on: {_ForkEvents.fork: .to(target: _ForkStates.fork)},
            ),
            .parallel(
              id: _ForkStates.s2,
              children: [
                .composite(
                  id: _ForkStates.s21,
                  initial: _ForkStates.s211,
                  children: [.composite(id: _ForkStates.s211)],
                ),
                .composite(
                  id: _ForkStates.s22,
                  initial: _ForkStates.s3,
                  children: [
                    .parallel(
                      id: _ForkStates.s3,
                      children: [
                        .composite(id: _ForkStates.s31),
                        .composite(id: _ForkStates.s32),
                      ],
                    ),
                    .fork(
                      id: _ForkStates.fork2,
                      transitions: [
                        .to(target: _ForkStates.s31),
                        .to(target: _ForkStates.s32),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .fork(
              id: _ForkStates.fork,
              transitions: [
                .to(target: _ForkStates.s211),
                .to(target: _ForkStates.fork2),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      expect(machine, isNotNull);

      machine!.start();
      await machine.handle(_ForkEvents.fork);

      // Verify states
      expect(machine.stateString, contains('ParallelState(_ForkStates.s2)'));
      expect(
        machine.stateString,
        contains('State(_ForkStates.s21)/State(_ForkStates.s211)'),
      );
      expect(
        machine.stateString,
        contains('State(_ForkStates.s22)/ParallelState(_ForkStates.s3)'),
      );
      expect(machine.stateString, contains('State(_ForkStates.s31)'));
      expect(machine.stateString, contains('State(_ForkStates.s32)'));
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
      'Fork into nested parallel lets outerR1/outerR2 enter before pooled outerR0 initial FinalState completion exits outerP (A4)',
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
        expect(log, [
          'enter:outerR1',
          'enter:innerP',
          'enter:outerR2',
          'exit:outerR2',
          'enter:outside',
        ]);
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
      () {
        fakeAsync((async) {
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
                    .to(
                      target: 'r2b',
                      action: (_, _) => log.add('fork:branch2'),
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
                      entry: () => log.add('r1:enter'),
                      children: [
                        .composite(id: 'r1a'),
                        .composite(
                          id: 'r1b',
                          entry: () => log.add('r1b:enter'),
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2a',
                      entry: () => log.add('r2:enter'),
                      children: [
                        .composite(id: 'r2a'),
                        .composite(
                          id: 'r2b',
                          entry: () => log.add('r2b:enter'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          );

          final (compiled, errors) = machineDef.compile();
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(async.resolve(machine.handle('go')), isTrue);
          async.resolve(machine.settled);

          expect(machine.isRunning, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('idle')!.isActive, isFalse);
          expect(machine.getState('p')!.isActive, isFalse);
          expect(machine.getState('r1')!.isActive, isFalse);
          expect(machine.getState('r1b')!.isActive, isFalse);
          expect(machine.getState('r2')!.isActive, isFalse);
          expect(machine.getState('r2b')!.isActive, isFalse);
          expect(log, ['idle:exit', 'fork:branch1', 'root:exit']);
        });
      },
    );

    test(
      'stop called inside exit callback during fork transition skips branch actions and target entry',
      () {
        fakeAsync((async) {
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
                        .composite(
                          id: 'r1b',
                          entry: () => log.add('r1b:enter'),
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2a',
                      children: [
                        .composite(id: 'r2a'),
                        .composite(
                          id: 'r2b',
                          entry: () => log.add('r2b:enter'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          );

          final (compiled, errors) = machineDef.compile();
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(async.resolve(machine.handle('go')), isTrue);
          async.resolve(machine.settled);

          expect(machine.isRunning, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('idle')!.isActive, isFalse);
          expect(machine.getState('p')!.isActive, isFalse);
          expect(machine.getState('r1b')!.isActive, isFalse);
          expect(machine.getState('r2b')!.isActive, isFalse);
          expect(log, ['idle:exit', 'root:exit']);
        });
      },
    );
  });

  group('PSSM Fork Tests', () {
    test('Fork 001: Mixed Explicit and Default Entry', () async {
      final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
        root: .composite(
          id: _PssmForkStates.root,
          initial: _PssmForkStates.wait,
          children: [
            .composite(
              id: _PssmForkStates.wait,
              on: {_PssmForkEvents.start: .to(target: _PssmForkStates.fork)},
            ),
            .parallel(
              id: _PssmForkStates.s1,
              children: [
                .composite(
                  id: _PssmForkStates.s1_r1,
                  children: [.composite(id: _PssmForkStates.s1_1)],
                ),
                .composite(
                  id: _PssmForkStates.s1_r2,
                  children: [.composite(id: _PssmForkStates.s1_2)],
                ),
                .composite(
                  id: _PssmForkStates.s1_r3,
                  initial: _PssmForkStates.s1_3,
                  children: [.composite(id: _PssmForkStates.s1_3)],
                ),
              ],
            ),
            .fork(
              id: _PssmForkStates.fork,
              transitions: [
                .to(target: _PssmForkStates.s1_1),
                .to(target: _PssmForkStates.s1_2),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      await machine.handle(_PssmForkEvents.start);

      expect(machine.stateString, contains('State(_PssmForkStates.s1_1)'));
      expect(machine.stateString, contains('State(_PssmForkStates.s1_2)'));
      expect(machine.stateString, contains('State(_PssmForkStates.s1_3)'));
      expect(
        machine.stateString,
        contains('ParallelState(_PssmForkStates.s1)'),
      );
    });

    test('Fork 002: Deeply Nested Fork Targets', () async {
      final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
        root: .composite(
          id: _PssmForkStates.root,
          initial: _PssmForkStates.wait,
          children: [
            .composite(
              id: _PssmForkStates.wait,
              on: {_PssmForkEvents.start: .to(target: _PssmForkStates.fork)},
            ),
            .composite(
              id: _PssmForkStates.s1,
              initial: _PssmForkStates.s1_1_nested,
              children: [
                .parallel(
                  id: _PssmForkStates.s1_1_nested,
                  children: [
                    .composite(
                      id: _PssmForkStates.s1_1_rA,
                      children: [.composite(id: _PssmForkStates.s1_1_1)],
                    ),
                    .composite(
                      id: _PssmForkStates.s1_1_rB,
                      children: [.composite(id: _PssmForkStates.s1_2_1)],
                    ),
                  ],
                ),
                .fork(
                  id: _PssmForkStates.fork,
                  transitions: [
                    .to(target: _PssmForkStates.s1_1_1),
                    .to(target: _PssmForkStates.s1_2_1),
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

      await machine.handle(_PssmForkEvents.start);

      expect(machine.getState(_PssmForkStates.wait)!.isActive, isFalse);
      expect(
        machine.stateString,
        contains('ParallelState(_PssmForkStates.s1_1_nested)'),
      );
      expect(machine.stateString, contains('State(_PssmForkStates.s1_1_1)'));
      expect(machine.stateString, contains('State(_PssmForkStates.s1_2_1)'));
    });

    test(
      'Fork outside composite container activates container and runs actions before entry',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
          root: .composite(
            id: _PssmForkStates.root,
            initial: _PssmForkStates.wait,
            children: [
              .composite(
                id: _PssmForkStates.wait,
                on: {_PssmForkEvents.start: .to(target: _PssmForkStates.fork)},
              ),
              .composite(
                id: _PssmForkStates.container,
                entry: () => log.add('enter:container'),
                children: [
                  .parallel(
                    id: _PssmForkStates.s1,
                    entry: () => log.add('enter:p'),
                    children: [
                      .composite(
                        id: _PssmForkStates.s1_r1,
                        entry: () => log.add('enter:r1'),
                        children: [
                          .composite(
                            id: _PssmForkStates.s1_1,
                            entry: () => log.add('enter:r1a'),
                          ),
                        ],
                      ),
                      .composite(
                        id: _PssmForkStates.s1_r2,
                        entry: () => log.add('enter:r2'),
                        children: [
                          .composite(
                            id: _PssmForkStates.s1_2,
                            entry: () => log.add('enter:r2a'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .fork(
                id: _PssmForkStates.fork,
                transitions: [
                  .to(
                    target: _PssmForkStates.s1_1,
                    action: (_, _) => log.add('forkAction:r1'),
                  ),
                  .to(
                    target: _PssmForkStates.s1_2,
                    action: (_, _) => log.add('forkAction:r2'),
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.container)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.s1)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.s1_1)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.s1_2)!.isActive, isTrue);
        expect(log, [
          'forkAction:r1',
          'forkAction:r2',
          'enter:container',
          'enter:p',
          'enter:r1',
          'enter:r1a',
          'enter:r2',
          'enter:r2a',
        ]);
      },
    );

    test(
      'Fork inside inactive composite runs parent entry before fork actions and parallel entry after',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
          root: .composite(
            id: _PssmForkStates.root,
            initial: _PssmForkStates.wait,
            children: [
              .composite(
                id: _PssmForkStates.wait,
                on: {_PssmForkEvents.start: .to(target: _PssmForkStates.fork)},
              ),
              .composite(
                id: _PssmForkStates.s1,
                entry: () => log.add('enter:s1'),
                initial: _PssmForkStates.s1_1_nested,
                children: [
                  .parallel(
                    id: _PssmForkStates.s1_1_nested,
                    entry: () => log.add('enter:p'),
                    children: [
                      .composite(
                        id: _PssmForkStates.s1_1_rA,
                        entry: () => log.add('enter:rA'),
                        children: [
                          .composite(
                            id: _PssmForkStates.s1_1_1,
                            entry: () => log.add('enter:rAa'),
                          ),
                        ],
                      ),
                      .composite(
                        id: _PssmForkStates.s1_1_rB,
                        entry: () => log.add('enter:rB'),
                        children: [
                          .composite(
                            id: _PssmForkStates.s1_2_1,
                            entry: () => log.add('enter:rBa'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .fork(
                    id: _PssmForkStates.fork,
                    transitions: [
                      .to(
                        target: _PssmForkStates.s1_1_1,
                        action: (_, _) => log.add('forkAction:r1'),
                      ),
                      .to(
                        target: _PssmForkStates.s1_2_1,
                        action: (_, _) => log.add('forkAction:r2'),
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

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.s1)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.s1_1_nested)!.isActive, isTrue);
        expect(log, [
          'enter:s1',
          'forkAction:r1',
          'forkAction:r2',
          'enter:p',
          'enter:rA',
          'enter:rAa',
          'enter:rB',
          'enter:rBa',
        ]);
      },
    );

    test(
      'Fork into nested parallel activates outer parallel and default-enters sibling region',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
          root: .composite(
            id: _PssmForkStates.root,
            initial: _PssmForkStates.wait,
            children: [
              .composite(
                id: _PssmForkStates.wait,
                on: {_PssmForkEvents.start: .to(target: _PssmForkStates.fork)},
              ),
              .parallel(
                id: _PssmForkStates.outerP,
                entry: () => log.add('enter:outerP'),
                children: [
                  .composite(
                    id: _PssmForkStates.outerR1,
                    entry: () => log.add('enter:outerR1'),
                    children: [
                      .parallel(
                        id: _PssmForkStates.innerP,
                        entry: () => log.add('enter:innerP'),
                        children: [
                          .composite(
                            id: _PssmForkStates.innerR1,
                            children: [
                              .composite(id: _PssmForkStates.innerR1a),
                            ],
                          ),
                          .composite(
                            id: _PssmForkStates.innerR2,
                            children: [
                              .composite(id: _PssmForkStates.innerR2a),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: _PssmForkStates.outerR2,
                    initial: _PssmForkStates.outerR2a,
                    entry: () => log.add('enter:outerR2'),
                    children: [
                      .composite(
                        id: _PssmForkStates.outerR2a,
                        entry: () => log.add('enter:outerR2a'),
                      ),
                    ],
                  ),
                ],
              ),
              .fork(
                id: _PssmForkStates.fork,
                transitions: [
                  .to(target: _PssmForkStates.innerR1a),
                  .to(target: _PssmForkStates.innerR2a),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.outerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR1)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2a)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR1a)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR2a)!.isActive, isTrue);
        expect(log, [
          'enter:outerP',
          'enter:outerR1',
          'enter:innerP',
          'enter:outerR2',
          'enter:outerR2a',
        ]);
      },
    );

    test(
      'Fork placed inside its own target parallel state fails compilation with ForkValidationError',
      () {
        final rootParallelDef =
            MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
              root: .parallel(
                id: _PssmForkStates.root,
                children: [
                  .composite(
                    id: _PssmForkStates.innerR1,
                    initial: _PssmForkStates.innerR1a,
                    children: [
                      .composite(
                        id: _PssmForkStates.innerR1a,
                        on: {
                          _PssmForkEvents.start: .to(
                            target: _PssmForkStates.fork,
                          ),
                        },
                      ),
                      .composite(id: _PssmForkStates.innerR1b),
                      .fork(
                        id: _PssmForkStates.fork,
                        transitions: [
                          .to(target: _PssmForkStates.innerR1b),
                          .to(target: _PssmForkStates.innerR2b),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: _PssmForkStates.innerR2,
                    initial: _PssmForkStates.innerR2a,
                    children: [
                      .composite(id: _PssmForkStates.innerR2a),
                      .composite(id: _PssmForkStates.innerR2b),
                    ],
                  ),
                ],
              ),
            );

        final (rootMachine, rootErrors) = rootParallelDef.compile();
        expect(rootMachine, isNull);
        expect(
          rootErrors,
          contains(
            isA<ForkValidationError<_PssmForkStates>>()
                .having((e) => e.forkId, 'forkId', _PssmForkStates.fork)
                .having(
                  (e) => e.details,
                  'details',
                  contains('inside its own target parallel state'),
                ),
          ),
        );

        final nestedParallelDef =
            MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
              root: .composite(
                id: _PssmForkStates.root,
                initial: _PssmForkStates.innerP,
                children: [
                  .parallel(
                    id: _PssmForkStates.innerP,
                    children: [
                      .composite(
                        id: _PssmForkStates.innerR1,
                        initial: _PssmForkStates.innerR1a,
                        children: [
                          .composite(
                            id: _PssmForkStates.innerR1a,
                            on: {
                              _PssmForkEvents.start: .to(
                                target: _PssmForkStates.fork,
                              ),
                            },
                          ),
                          .composite(id: _PssmForkStates.innerR1b),
                          .fork(
                            id: _PssmForkStates.fork,
                            transitions: [
                              .to(target: _PssmForkStates.innerR1b),
                              .to(target: _PssmForkStates.innerR2b),
                            ],
                          ),
                        ],
                      ),
                      .composite(
                        id: _PssmForkStates.innerR2,
                        initial: _PssmForkStates.innerR2a,
                        children: [
                          .composite(id: _PssmForkStates.innerR2a),
                          .composite(id: _PssmForkStates.innerR2b),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            );

        final (nestedMachine, nestedErrors) = nestedParallelDef.compile();
        expect(nestedMachine, isNull);
        expect(
          nestedErrors,
          contains(
            isA<ForkValidationError<_PssmForkStates>>().having(
              (e) => e.forkId,
              'forkId',
              _PssmForkStates.fork,
            ),
          ),
        );
      },
    );

    test(
      'Fork inside outer region targeting nested parallel exits only that region',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
          root: .composite(
            id: _PssmForkStates.root,
            initial: _PssmForkStates.outerP,
            children: [
              .parallel(
                id: _PssmForkStates.outerP,
                exit: () => log.add('exit:outerP'),
                children: [
                  .composite(
                    id: _PssmForkStates.outerR1,
                    initial: _PssmForkStates.innerP,
                    exit: () => log.add('exit:outerR1'),
                    children: [
                      .fork(
                        id: _PssmForkStates.fork,
                        transitions: [
                          .to(
                            target: _PssmForkStates.innerR1b,
                            action: (_, _) => log.add('forkAction:r1'),
                          ),
                          .to(
                            target: _PssmForkStates.innerR2b,
                            action: (_, _) => log.add('forkAction:r2'),
                          ),
                        ],
                      ),
                      .parallel(
                        id: _PssmForkStates.innerP,
                        entry: () => log.add('enter:innerP'),
                        exit: () => log.add('exit:innerP'),
                        children: [
                          .composite(
                            id: _PssmForkStates.innerR1,
                            initial: _PssmForkStates.innerR1a,
                            children: [
                              .composite(
                                id: _PssmForkStates.innerR1a,
                                exit: () => log.add('exit:innerR1a'),
                                on: {
                                  _PssmForkEvents.start: .to(
                                    target: _PssmForkStates.fork,
                                  ),
                                },
                              ),
                              .composite(id: _PssmForkStates.innerR1b),
                            ],
                          ),
                          .composite(
                            id: _PssmForkStates.innerR2,
                            initial: _PssmForkStates.innerR2a,
                            children: [
                              .composite(
                                id: _PssmForkStates.innerR2a,
                                exit: () => log.add('exit:innerR2a'),
                              ),
                              .composite(id: _PssmForkStates.innerR2b),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: _PssmForkStates.outerR2,
                    initial: _PssmForkStates.outerR2a,
                    exit: () => log.add('exit:outerR2'),
                    children: [
                      .composite(
                        id: _PssmForkStates.outerR2a,
                        exit: () => log.add('exit:outerR2a'),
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
        log.clear();

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.outerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2a)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR1a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR2a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR1b)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR2b)!.isActive, isTrue);
        expect(log, [
          'exit:innerR1a',
          'exit:innerR2a',
          'exit:innerP',
          'forkAction:r1',
          'forkAction:r2',
          'enter:innerP',
        ]);
      },
    );

    test(
      'stop() inside observer.onStateEnter for ForkState trips debug assertion',
      () async {
        late Machine<String, String> machine;
        final observer = _ForkStopObserver(
          forkId: 'f',
          onStop: () => machine.stop(),
        );

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'f')},
              ),
              .fork(
                id: 'f',
                transitions: [
                  .to(target: 'r1'),
                  .to(target: 'r2'),
                ],
              ),
              .parallel(
                id: 'p',
                children: [
                  .composite(id: 'r1'),
                  .composite(id: 'r2'),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        await expectLater(machine.handle('go'), throwsA(isA<AssertionError>()));
      },
    );
  });
}

final class _ForkStopObserver extends MachineObserver<String, String> {
  final String forkId;
  final void Function() onStop;

  _ForkStopObserver({required this.forkId, required this.onStop});

  @override
  void onStateEnter(HsmState<String, String> state) {
    if (state.id == forkId) {
      onStop();
    }
  }
}
