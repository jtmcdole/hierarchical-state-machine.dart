// ignore_for_file: constant_identifier_names, non_constant_identifier_names

import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'test_observer.dart';

enum States {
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

enum Events { start }

void main() {
  group('PSSM Fork Tests', () {
    test('Fork 001: Mixed Explicit and Default Entry', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.root,
          initial: States.wait,
          children: [
            .composite(
              id: States.wait,
              on: {Events.start: .to(target: States.fork)},
            ),
            .parallel(
              id: States.s1,
              children: [
                .composite(
                  id: States.s1_r1,
                  children: [.composite(id: States.s1_1)],
                ),
                .composite(
                  id: States.s1_r2,
                  children: [.composite(id: States.s1_2)],
                ),
                .composite(
                  id: States.s1_r3,
                  initial: States.s1_3,
                  children: [.composite(id: States.s1_3)],
                ),
              ],
            ),
            .fork(
              id: States.fork,
              transitions: [
                .to(target: States.s1_1),
                .to(target: States.s1_2),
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

      await machine.handle(Events.start);

      // Assert
      expect(machine.stateString, contains('State(States.s1_1)'));
      expect(machine.stateString, contains('State(States.s1_2)'));
      expect(machine.stateString, contains('State(States.s1_3)'));
      expect(machine.stateString, contains('ParallelState(States.s1)'));
    });

    test('Fork 002: Deeply Nested Fork Targets', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.root,
          initial: States.wait,
          children: [
            .composite(
              id: States.wait,
              on: {Events.start: .to(target: States.fork)},
            ),
            .composite(
              id: States.s1,
              initial: States.s1_1_nested,
              children: [
                .parallel(
                  id: States.s1_1_nested,
                  children: [
                    .composite(
                      id: States.s1_1_rA,
                      children: [.composite(id: States.s1_1_1)],
                    ),
                    .composite(
                      id: States.s1_1_rB,
                      children: [.composite(id: States.s1_2_1)],
                    ),
                  ],
                ),
                .fork(
                  id: States.fork,
                  transitions: [
                    .to(target: States.s1_1_1),
                    .to(target: States.s1_2_1),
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

      await machine.handle(Events.start);

      // Assert
      expect(machine.getState(States.wait)!.isActive, isFalse);
      expect(
        machine.stateString,
        contains('ParallelState(States.s1_1_nested)'),
      );
      expect(machine.stateString, contains('State(States.s1_1_1)'));
      expect(machine.stateString, contains('State(States.s1_2_1)'));
    });

    test(
      'Fork outside composite container activates container and runs actions before entry',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.wait,
            children: [
              .composite(
                id: States.wait,
                on: {Events.start: .to(target: States.fork)},
              ),
              .composite(
                id: States.container,
                entry: () => log.add('enter:container'),
                children: [
                  .parallel(
                    id: States.s1,
                    entry: () => log.add('enter:p'),
                    children: [
                      .composite(
                        id: States.s1_r1,
                        entry: () => log.add('enter:r1'),
                        children: [
                          .composite(
                            id: States.s1_1,
                            entry: () => log.add('enter:r1a'),
                          ),
                        ],
                      ),
                      .composite(
                        id: States.s1_r2,
                        entry: () => log.add('enter:r2'),
                        children: [
                          .composite(
                            id: States.s1_2,
                            entry: () => log.add('enter:r2a'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .fork(
                id: States.fork,
                transitions: [
                  .to(
                    target: States.s1_1,
                    action: (_, _) => log.add('forkAction:r1'),
                  ),
                  .to(
                    target: States.s1_2,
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

        await machine.handle(Events.start);

        expect(machine.getState(States.container)!.isActive, isTrue);
        expect(machine.getState(States.s1)!.isActive, isTrue);
        expect(machine.getState(States.s1_1)!.isActive, isTrue);
        expect(machine.getState(States.s1_2)!.isActive, isTrue);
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
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.wait,
            children: [
              .composite(
                id: States.wait,
                on: {Events.start: .to(target: States.fork)},
              ),
              .composite(
                id: States.s1,
                entry: () => log.add('enter:s1'),
                initial: States.s1_1_nested,
                children: [
                  .parallel(
                    id: States.s1_1_nested,
                    entry: () => log.add('enter:p'),
                    children: [
                      .composite(
                        id: States.s1_1_rA,
                        entry: () => log.add('enter:rA'),
                        children: [
                          .composite(
                            id: States.s1_1_1,
                            entry: () => log.add('enter:rAa'),
                          ),
                        ],
                      ),
                      .composite(
                        id: States.s1_1_rB,
                        entry: () => log.add('enter:rB'),
                        children: [
                          .composite(
                            id: States.s1_2_1,
                            entry: () => log.add('enter:rBa'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .fork(
                    id: States.fork,
                    transitions: [
                      .to(
                        target: States.s1_1_1,
                        action: (_, _) => log.add('forkAction:r1'),
                      ),
                      .to(
                        target: States.s1_2_1,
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

        await machine.handle(Events.start);

        expect(machine.getState(States.s1)!.isActive, isTrue);
        expect(machine.getState(States.s1_1_nested)!.isActive, isTrue);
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
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.wait,
            children: [
              .composite(
                id: States.wait,
                on: {Events.start: .to(target: States.fork)},
              ),
              .parallel(
                id: States.outerP,
                entry: () => log.add('enter:outerP'),
                children: [
                  .composite(
                    id: States.outerR1,
                    entry: () => log.add('enter:outerR1'),
                    children: [
                      .parallel(
                        id: States.innerP,
                        entry: () => log.add('enter:innerP'),
                        children: [
                          .composite(
                            id: States.innerR1,
                            children: [.composite(id: States.innerR1a)],
                          ),
                          .composite(
                            id: States.innerR2,
                            children: [.composite(id: States.innerR2a)],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: States.outerR2,
                    initial: States.outerR2a,
                    entry: () => log.add('enter:outerR2'),
                    children: [
                      .composite(
                        id: States.outerR2a,
                        entry: () => log.add('enter:outerR2a'),
                      ),
                    ],
                  ),
                ],
              ),
              .fork(
                id: States.fork,
                transitions: [
                  .to(target: States.innerR1a),
                  .to(target: States.innerR2a),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle(Events.start);

        expect(machine.getState(States.outerP)!.isActive, isTrue);
        expect(machine.getState(States.outerR1)!.isActive, isTrue);
        expect(machine.getState(States.outerR2)!.isActive, isTrue);
        expect(machine.getState(States.outerR2a)!.isActive, isTrue);
        expect(machine.getState(States.innerP)!.isActive, isTrue);
        expect(machine.getState(States.innerR1a)!.isActive, isTrue);
        expect(machine.getState(States.innerR2a)!.isActive, isTrue);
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
        final rootParallelDef = MachineBlueprint<States, Events>(
          root: .parallel(
            id: States.root,
            children: [
              .composite(
                id: States.innerR1,
                initial: States.innerR1a,
                children: [
                  .composite(
                    id: States.innerR1a,
                    on: {Events.start: .to(target: States.fork)},
                  ),
                  .composite(id: States.innerR1b),
                  .fork(
                    id: States.fork,
                    transitions: [
                      .to(target: States.innerR1b),
                      .to(target: States.innerR2b),
                    ],
                  ),
                ],
              ),
              .composite(
                id: States.innerR2,
                initial: States.innerR2a,
                children: [
                  .composite(id: States.innerR2a),
                  .composite(id: States.innerR2b),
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
            isA<ForkValidationError<States>>()
                .having((e) => e.forkId, 'forkId', States.fork)
                .having(
                  (e) => e.details,
                  'details',
                  contains('inside its own target parallel state'),
                ),
          ),
        );

        final nestedParallelDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.innerP,
            children: [
              .parallel(
                id: States.innerP,
                children: [
                  .composite(
                    id: States.innerR1,
                    initial: States.innerR1a,
                    children: [
                      .composite(
                        id: States.innerR1a,
                        on: {Events.start: .to(target: States.fork)},
                      ),
                      .composite(id: States.innerR1b),
                      .fork(
                        id: States.fork,
                        transitions: [
                          .to(target: States.innerR1b),
                          .to(target: States.innerR2b),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: States.innerR2,
                    initial: States.innerR2a,
                    children: [
                      .composite(id: States.innerR2a),
                      .composite(id: States.innerR2b),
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
            isA<ForkValidationError<States>>().having(
              (e) => e.forkId,
              'forkId',
              States.fork,
            ),
          ),
        );
      },
    );

    test(
      'Fork inside outer region targeting nested parallel exits only that region',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.outerP,
            children: [
              .parallel(
                id: States.outerP,
                exit: () => log.add('exit:outerP'),
                children: [
                  .composite(
                    id: States.outerR1,
                    initial: States.innerP,
                    exit: () => log.add('exit:outerR1'),
                    children: [
                      .fork(
                        id: States.fork,
                        transitions: [
                          .to(
                            target: States.innerR1b,
                            action: (_, _) => log.add('forkAction:r1'),
                          ),
                          .to(
                            target: States.innerR2b,
                            action: (_, _) => log.add('forkAction:r2'),
                          ),
                        ],
                      ),
                      .parallel(
                        id: States.innerP,
                        entry: () => log.add('enter:innerP'),
                        exit: () => log.add('exit:innerP'),
                        children: [
                          .composite(
                            id: States.innerR1,
                            initial: States.innerR1a,
                            children: [
                              .composite(
                                id: States.innerR1a,
                                exit: () => log.add('exit:innerR1a'),
                                on: {Events.start: .to(target: States.fork)},
                              ),
                              .composite(id: States.innerR1b),
                            ],
                          ),
                          .composite(
                            id: States.innerR2,
                            initial: States.innerR2a,
                            children: [
                              .composite(
                                id: States.innerR2a,
                                exit: () => log.add('exit:innerR2a'),
                              ),
                              .composite(id: States.innerR2b),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: States.outerR2,
                    initial: States.outerR2a,
                    exit: () => log.add('exit:outerR2'),
                    children: [
                      .composite(
                        id: States.outerR2a,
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

        await machine.handle(Events.start);

        expect(machine.getState(States.outerP)!.isActive, isTrue);
        expect(machine.getState(States.outerR2)!.isActive, isTrue);
        expect(machine.getState(States.outerR2a)!.isActive, isTrue);
        expect(machine.getState(States.innerP)!.isActive, isTrue);
        expect(machine.getState(States.innerR1a)!.isActive, isFalse);
        expect(machine.getState(States.innerR2a)!.isActive, isFalse);
        expect(machine.getState(States.innerR1b)!.isActive, isTrue);
        expect(machine.getState(States.innerR2b)!.isActive, isTrue);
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
  });
}
