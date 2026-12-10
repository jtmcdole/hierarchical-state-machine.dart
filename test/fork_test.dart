// ignore_for_file: constant_identifier_names, non_constant_identifier_names

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'test_observer.dart';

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

        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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

      final (machine, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
        expect(
          log,
          containsAllInOrder([
            'enter:outerP',
            'enter:outerR2',
            'enter:outerR2a',
            'enter:outerR1',
            'enter:innerP',
          ]),
        );
      },
    );

    test(
      'Fork targeting root parallel state exits root before re-entering',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<_PssmForkStates, _PssmForkEvents>(
          root: .parallel(
            id: _PssmForkStates.root,
            exit: () => log.add('exit:root'),
            children: [
              .composite(
                id: _PssmForkStates.innerR1,
                initial: _PssmForkStates.innerR1a,
                children: [
                  .composite(
                    id: _PssmForkStates.innerR1a,
                    exit: () => log.add('exit:r1a'),
                    on: {
                      _PssmForkEvents.start: .to(target: _PssmForkStates.fork),
                    },
                  ),
                  .composite(id: _PssmForkStates.innerR1b),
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
                ],
              ),
              .composite(
                id: _PssmForkStates.innerR2,
                initial: _PssmForkStates.innerR2a,
                children: [
                  .composite(
                    id: _PssmForkStates.innerR2a,
                    exit: () => log.add('exit:r2a'),
                  ),
                  .composite(id: _PssmForkStates.innerR2b),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.root)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR1a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR2a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR1b)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR2b)!.isActive, isTrue);
        expect(log, [
          'exit:r1a',
          'exit:r2a',
          'exit:root',
          'forkAction:r1',
          'forkAction:r2',
        ]);
      },
    );

    test(
      'Fork targeting direct parallel child of outer parallel exits only that region',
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
                  .parallel(
                    id: _PssmForkStates.innerP,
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
                          .composite(
                            id: _PssmForkStates.innerR2a,
                            exit: () => log.add('exit:innerR2a'),
                          ),
                          .composite(id: _PssmForkStates.innerR2b),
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

        await machine.handle(_PssmForkEvents.start);

        expect(machine.getState(_PssmForkStates.outerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.outerR2a)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerP)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR1a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR2a)!.isActive, isFalse);
        expect(machine.getState(_PssmForkStates.innerR1b)!.isActive, isTrue);
        expect(machine.getState(_PssmForkStates.innerR2b)!.isActive, isTrue);
        expect(log, ['exit:innerR1a', 'exit:innerR2a', 'exit:innerP']);
      },
    );
  });
}
