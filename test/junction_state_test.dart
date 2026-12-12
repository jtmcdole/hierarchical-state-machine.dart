import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

void main() {
  group('JunctionBlueprint & static compound-transition lookahead', () {
    test('Junction 001: initial -> junction runs S1.entry before T1.1/T1.2 and '
        'evaluates guard once', () async {
      final trace = <String>[];
      var guardChecks = 0;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'wait',
          children: [
            .composite(
              id: 'wait',
              on: {'Start': .to(target: 'S1')},
            ),
            .composite(
              id: 'S1',
              entry: () => trace.add('S1(entry)'),
              exit: () => trace.add('S1(exit)'),
              initial: 'J',
              initialAction: () => trace.add('T1.1(effect)'),
              completion: [.to(target: 'end')],
              children: [
                .junction(
                  id: 'J',
                  transitions: [
                    .to(
                      target: 'S1.1',
                      guard: (_, _) {
                        guardChecks++;
                        return true;
                      },
                      action: (_, _) => trace.add('T1.2(effect)'),
                    ),
                    .to(
                      target: 'S1.2',
                      guard: (_, _) => false,
                      action: (_, _) => trace.add('T1.3(effect)'),
                    ),
                  ],
                ),
                .composite(
                  id: 'S1.1',
                  completion: [.to(target: 'S1.final')],
                ),
                .composite(
                  id: 'S1.2',
                  completion: [.to(target: 'S1.final')],
                ),
                .finish(id: 'S1.final'),
              ],
            ),
            .finish(id: 'end'),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(await machine.handle('Start'), isTrue);
      expect(guardChecks, 1);
      expect(trace, ['S1(entry)', 'T1.1(effect)', 'T1.2(effect)', 'S1(exit)']);
      expect(machine.isRunning, isFalse);
    });

    test('Junction 002: all guards false disables transition without exiting '
        'source and lets event bubble', () async {
      final trace = <String>[];
      var bubbled = false;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'container',
          children: [
            .composite(
              id: 'container',
              initial: 'wait',
              on: {'Start': .to(action: (_, _) => bubbled = true)},
              children: [
                .composite(
                  id: 'wait',
                  exit: () => trace.add('wait(exit)'),
                  on: {
                    'Start': .to(
                      target: 'S1',
                      action: (_, _) => trace.add('T2(effect)'),
                    ),
                    'DirectDead': .to(
                      target: 'J_direct',
                      action: (_, _) => trace.add('direct(effect)'),
                    ),
                    'Continue': .to(
                      target: 'S2',
                      action: (_, _) => trace.add('T3(effect)'),
                    ),
                  },
                ),
                .junction(
                  id: 'J_direct',
                  transitions: [.to(target: 'S2', guard: (_, _) => false)],
                ),
                .composite(
                  id: 'S1',
                  entry: () => trace.add('S1(entry)'),
                  initial: 'J_init',
                  initialAction: () => trace.add('T1.1(effect)'),
                  children: [
                    .junction(
                      id: 'J_init',
                      transitions: [
                        .to(target: 'S1.1', guard: (_, _) => false),
                        .to(target: 'S1.2', guard: (_, _) => false),
                      ],
                    ),
                    .composite(id: 'S1.1'),
                    .composite(id: 'S1.2'),
                  ],
                ),
                .composite(id: 'S2'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      // Direct dead-end junction leaves wait active and returns unhandled.
      expect(await machine.handle('DirectDead'), isFalse);
      expect(machine.getState('wait')!.isActive, isTrue);
      expect(trace, isEmpty);

      // S1's dead-end initial junction disables wait -> S1 so Start bubbles
      // up to container without exiting wait or entering S1.
      expect(await machine.handle('Start'), isTrue);
      expect(bubbled, isTrue);
      expect(machine.getState('wait')!.isActive, isTrue);
      expect(trace, isEmpty);

      // Continue still works normally.
      expect(await machine.handle('Continue'), isTrue);
      expect(machine.getState('S2')!.isActive, isTrue);
      expect(trace, ['wait(exit)', 'T3(effect)']);
    });

    test(
      'Junction 003: completion-triggered chained junctions with backtracking',
      () async {
        final trace = <String>[];

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                on: {'Start': .to(target: 'S1')},
              ),
              .composite(
                id: 'S1',
                initial: 'S1.1',
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'S1.1',
                    completion: [.to(target: 'J1')],
                  ),
                  .junction(
                    id: 'J1',
                    transitions: [
                      .any([
                        // First branch passes guard, enters J2 -> J2_dead
                        // which has only false guards -> must backtrack!
                        .to(
                          target: 'J2',
                          guard: (_, _) => true,
                          action: (_, _) => trace.add('J1->J2'),
                        ),
                        // Second branch reaches J3 -> S1.3 validly.
                        .to(
                          target: 'J3',
                          guard: (_, _) => true,
                          action: (_, _) => trace.add('T1.3(effect)'),
                        ),
                      ]),
                    ],
                  ),
                  .junction(
                    id: 'J2',
                    transitions: [
                      .to(
                        target: 'J2_dead',
                        guard: (_, _) => true,
                        action: (_, _) => trace.add('J2->dead'),
                      ),
                    ],
                  ),
                  .junction(
                    id: 'J2_dead',
                    transitions: [.to(target: 'S1.2', guard: (_, _) => false)],
                  ),
                  .junction(
                    id: 'J3',
                    transitions: [
                      .to(
                        target: 'S1.2',
                        guard: (_, _) => false,
                        action: (_, _) => trace.add('T3.1.1.1'),
                      ),
                      .to(
                        target: 'S1.3',
                        guard: (_, _) => true,
                        action: (_, _) => trace.add('T3.1.1.2(effect)'),
                      ),
                    ],
                  ),
                  .composite(id: 'S1.2'),
                  .composite(
                    id: 'S1.3',
                    completion: [
                      .to(
                        target: 'S1.final',
                        action: () => trace.add('T1.6(effect)'),
                      ),
                    ],
                  ),
                  .finish(id: 'S1.final'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('Start');
        expect(machine.getState('done')!.isActive, isTrue);
        // Dead-end J2 branch actions must NOT have run!
        expect(trace, ['T1.3(effect)', 'T3.1.1.2(effect)', 'T1.6(effect)']);
      },
    );

    test(
      'Junction 004 & 005: static lookahead across ParallelState regions',
      () async {
        var r2Allow = false;
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                on: {'Start': .to(target: 'P')},
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'J1',
                    children: [
                      .junction(
                        id: 'J1',
                        transitions: [
                          .to(target: 'R1.1', guard: (_, _) => true),
                        ],
                      ),
                      .composite(id: 'R1.1'),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'J2',
                    children: [
                      .junction(
                        id: 'J2',
                        transitions: [
                          .to(target: 'R2.1', guard: (_, _) => r2Allow),
                        ],
                      ),
                      .composite(id: 'R2.1'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Junction 004: R2's initial junction fails -> transition into P disabled.
        expect(await machine.handle('Start'), isFalse);
        expect(machine.getState('wait')!.isActive, isTrue);
        expect(machine.getState('P')!.isActive, isFalse);

        // Junction 005: once R2 allows, transition enters P[R1.1, R2.1].
        r2Allow = true;
        expect(await machine.handle('Start'), isTrue);
        expect(machine.getState('R1.1')!.isActive, isTrue);
        expect(machine.getState('R2.1')!.isActive, isTrue);
      },
    );

    test('after: timer targeting JunctionState respects static lookahead', () {
      fakeAsync((async) {
        var allow = false;
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                on: {'retry': .to(target: 'wait')},
                after: [.to(duration: const Duration(seconds: 2), target: 'J')],
              ),
              .junction(
                id: 'J',
                transitions: [.to(target: 'expired', guard: (_, _) => allow)],
              ),
              .composite(id: 'expired'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Guard false: timer fires, junction dead-ends, wait stays active.
        async.elapse(const Duration(seconds: 2));
        async.resolve(machine.settled);
        expect(machine.getState('wait')!.isActive, isTrue);

        // Restart timer with allow = true -> transitions to expired.
        allow = true;
        async.resolve(machine.handle('retry'));
        async.elapse(const Duration(seconds: 2));
        async.resolve(machine.settled);
        expect(machine.getState('expired')!.isActive, isTrue);
      });
    });

    test(
      'computes compound exit LCA across container boundaries (UML §14.2.3.9.6) '
      'and detects orthogonal escape conflicts',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'container',
            children: [
              .composite(
                id: 'container',
                initial: 's1',
                exit: () => log.add('container.exit'),
                children: [
                  .composite(
                    id: 's1',
                    exit: () => log.add('s1.exit'),
                    on: {
                      'go': .to(
                        target: 'J',
                        action: (_, _) => log.add('s1->J'),
                      ),
                    },
                  ),
                  .junction(
                    id: 'J',
                    transitions: [
                      .to(
                        target: 'outside',
                        action: (_, _) => log.add('J->outside'),
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside', entry: () => log.add('outside.enter')),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('go');

        expect(machine.getState('outside')!.isActive, isTrue);
        // Both s1 AND container exit BEFORE s1->J and J->outside actions run!
        expect(log, [
          's1.exit',
          'container.exit',
          's1->J',
          'J->outside',
          'outside.enter',
        ]);

        // Orthogonal escape conflict: r1/a -> J(in r1) -> outside escapes p,
        // so r1 (declared first) wins and r2's transition does NOT fire.
        var r2Handled = false;
        final bpPar = MachineBlueprint<String, String>(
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
                        on: {'ev': .to(target: 'J')},
                      ),
                      .junction(
                        id: 'J',
                        transitions: [.to(target: 'outside')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    on: {'ev': .to(action: (_, _) => r2Handled = true)},
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (mPar, ePar) = bpPar.compile();
        expect(ePar, isEmpty);
        mPar!.start();
        await mPar.handle('ev');
        expect(mPar.getState('outside')!.isActive, isTrue);
        expect(r2Handled, isFalse);
      },
    );

    test(
      'supports fan-in merge and strict UML [else] defaultTransition semantics',
      () async {
        final log = <String>[];
        var takeFirst = false;
        var nestedAllow = false;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                on: {
                  'merge': .to(target: 'J', action: (_, _) => log.add('a->J')),
                  'toB': .to(target: 'b'),
                },
              ),
              .composite(
                id: 'b',
                on: {
                  'merge': .to(target: 'J', action: (_, _) => log.add('b->J')),
                },
              ),
              .junction(
                id: 'J',
                transitions: [
                  .to(
                    target: 'J_nested',
                    guard: (_, _) => takeFirst,
                    action: (_, _) => log.add('J->nested'),
                  ),
                ],
                defaultTransition: .to(
                  target: 'fallback',
                  action: (_, _) => log.add('J->else'),
                ),
              ),
              .junction(
                id: 'J_nested',
                transitions: [
                  .to(
                    target: 'target1',
                    guard: (_, _) => nestedAllow,
                    action: (_, _) => log.add('nested->target1'),
                  ),
                ],
              ),
              .composite(id: 'target1'),
              .composite(id: 'fallback'),
            ],
          ),
        );

        // 1. All non-default guards false -> takes [else] defaultTransition.
        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('merge'), isTrue);
        expect(m1.getState('fallback')!.isActive, isTrue);
        expect(log, ['a->J', 'J->else']);

        // 2. Non-default guard true, downstream dead-ends -> UML [else] MUST
        // NOT fire because a non-default guard evaluated to true!
        log.clear();
        takeFirst = true;
        nestedAllow = false;
        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        await m2.handle('toB');
        expect(await m2.handle('merge'), isFalse);
        expect(m2.getState('b')!.isActive, isTrue);
        expect(log, isEmpty);

        // 3. Fan-in from b with nestedAllow = true succeeds.
        nestedAllow = true;
        expect(await m2.handle('merge'), isTrue);
        expect(m2.getState('target1')!.isActive, isTrue);
        expect(log, ['b->J', 'J->nested', 'nested->target1']);
      },
    );

    test(
      'Choice vs Junction ordering contrast (PSSM Choice 005) and guard stop()',
      () async {
        // Choice runs incoming action BEFORE evaluating Choice guard -> true.
        var xChoice = 0;
        final bpChoice = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'C', action: (_, _) => xChoice = 1)},
              ),
              .choice(
                id: 'C',
                transitions: [
                  .to(target: 'yes', guard: (_, _) => xChoice == 1),
                ],
                defaultTransition: .to(target: 'no'),
              ),
              .composite(id: 'yes'),
              .composite(id: 'no'),
            ],
          ),
        );
        final (mChoice, eC) = bpChoice.compile();
        expect(eC, isEmpty);
        mChoice!.start();
        await mChoice.handle('go');
        expect(mChoice.getState('yes')!.isActive, isTrue);

        // Junction evaluates guard BEFORE running incoming action -> false!
        var xJunction = 0;
        final bpJunction = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'J', action: (_, _) => xJunction = 1)},
              ),
              .junction(
                id: 'J',
                transitions: [
                  .to(target: 'yes', guard: (_, _) => xJunction == 1),
                ],
              ),
              .composite(id: 'yes'),
            ],
          ),
        );
        final (mJunction, eJ) = bpJunction.compile();
        expect(eJ, isEmpty);
        mJunction!.start();
        expect(await mJunction.handle('go'), isFalse);
        expect(mJunction.getState('s1')!.isActive, isTrue);
        expect(xJunction, 0);

        // Guard calling stop() during Phase 1 aborts immediately.
        late Machine<String, String> mStop;
        var secondGuardRan = false;
        final bpStop = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'J')},
              ),
              .junction(
                id: 'J',
                transitions: [
                  .to(
                    target: 's2',
                    guard: (_, _) {
                      mStop.stop();
                      return false;
                    },
                  ),
                  .to(
                    target: 's2',
                    guard: (_, _) {
                      secondGuardRan = true;
                      return true;
                    },
                  ),
                ],
              ),
              .composite(id: 's2'),
            ],
          ),
        );
        final (compiledStop, eStop) = bpStop.compile();
        expect(eStop, isEmpty);
        mStop = compiledStop!;
        mStop.start();
        expect(await mStop.handle('go'), isFalse);
        expect(mStop.isRunning, isFalse);
        expect(secondGuardRan, isFalse);
      },
    );

    test(
      'validates empty junctions, null targets, missing targets, and cycles',
      () {
        // 1. Empty junction (no transitions and no defaultTransition).
        final (mEmpty, eEmpty) = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [.junction(id: 'J')],
          ),
        ).compile();
        expect(mEmpty, isNull);
        expect(eEmpty, contains(isA<TransitionError<String>>()));

        // 2. Null target in junction transition.
        final (mNull, eNull) = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .junction(id: 'J', transitions: [.to()]),
            ],
          ),
        ).compile();
        expect(mNull, isNull);
        expect(eNull, contains(isA<TransitionError<String>>()));

        // 3. Missing target in junction transition and defaultTransition.
        final (mMiss, eMiss) = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .junction(
                id: 'J',
                transitions: [.to(target: 'ghost1')],
                defaultTransition: .to(target: 'ghost2'),
              ),
            ],
          ),
        ).compile();
        expect(mMiss, isNull);
        expect(eMiss.whereType<MissingStateError<String>>(), hasLength(2));

        // 4. Junction cycles (self, mutual, and mixed Junction <-> Choice).
        final (mCycle, eCycle) = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .junction(
                id: 'J1',
                transitions: [.to(target: 'J2')],
              ),
              .junction(
                id: 'J2',
                transitions: [.to(target: 'J1')],
              ),
            ],
          ),
        ).compile();
        expect(mCycle, isNull);
        expect(eCycle, contains(isA<TransitionError<String>>()));

        final (mMixed, eMixed) = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .junction(
                id: 'J',
                transitions: [.to(target: 'C')],
              ),
              .choice(
                id: 'C',
                defaultTransition: .to(target: 'J'),
              ),
            ],
          ),
        ).compile();
        expect(mMixed, isNull);
        expect(eMixed, contains(isA<TransitionError<String>>()));
      },
    );

    test(
      'supports helpers, copyWith, and PlantUmlEncoder <<junction>> rendering',
      () {
        final BasicBlueprint<String, String> node = .junction(
          id: 'J',
          transitions: [
            .to(target: 'a', guard: (_, _) => true, action: (_, _) {}),
          ],
          defaultTransition: .to(target: 'b'),
        );
        expect(node.isJunction, isTrue);
        final updated = node.asJunction.copyWith(
          id: 'J2',
          defaultTransition: (to: null),
        );
        expect(updated.id, 'J2');
        expect(updated.defaultTransition, isNull);

        final uml = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'J')},
              ),
              node,
              .composite(id: 'a'),
              .composite(id: 'b'),
            ],
          ),
        ).toPlantUml();

        expect(uml, contains('state J <<junction>>'));
        expect(uml, contains('J --> a : [Guard()] / Action()'));
        expect(uml, contains('J --> b : [else]'));
      },
    );

    test('external fan-in junction across ParallelState regions exits and '
        're-enters ParallelState cleanly', () async {
      final log = <String>[];
      var r2Handled = false;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              entry: () => log.add('P.enter'),
              exit: () => log.add('P.exit'),
              children: [
                .composite(
                  id: 'R1',
                  initial: 'r1a',
                  exit: () => log.add('R1.exit'),
                  children: [
                    .composite(
                      id: 'r1a',
                      entry: () => log.add('r1a.enter'),
                      exit: () => log.add('r1a.exit'),
                      on: {'toR1b': .to(target: 'r1b')},
                    ),
                    .composite(
                      id: 'r1b',
                      exit: () => log.add('r1b.exit'),
                      on: {
                        'cross': .to(
                          target: 'J_ext',
                          action: (_, _) => log.add('r1b->J'),
                        ),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 'r2a',
                  exit: () => log.add('R2.exit'),
                  children: [
                    .composite(
                      id: 'r2a',
                      exit: () => log.add('r2a.exit'),
                      on: {'cross': .to(action: (_, _) => r2Handled = true)},
                    ),
                    .composite(id: 'r2b', entry: () => log.add('r2b.enter')),
                  ],
                ),
              ],
            ),
            .junction(
              id: 'J_ext',
              transitions: [
                .to(target: 'r2b', action: (_, _) => log.add('J->r2b')),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();
      await machine.handle('toR1b');
      log.clear();

      await machine.handle('cross');
      // Entire ParallelState exited (both regions), actions ran, then P
      // re-entered with R1 at default (r1a) and R2 at explicit target (r2b).
      expect(r2Handled, isFalse);
      expect(machine.getState('r1a')!.isActive, isTrue);
      expect(machine.getState('r1b')!.isActive, isFalse);
      expect(machine.getState('r2b')!.isActive, isTrue);
      expect(machine.getState('r2a')!.isActive, isFalse);
      expect(log, [
        'r1b.exit',
        'R1.exit',
        'r2a.exit',
        'R2.exit',
        'P.exit',
        'r1b->J',
        'J->r2b',
        'P.enter',
        'r1a.enter',
        'r2b.enter',
      ]);
    });

    test('upward local transition s12 -> J -> s1 succeeds even when '
        's1 initial junction guard is false', () async {
      var initAllowed = true;
      var initGuardChecks = 0;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 's1',
          children: [
            .composite(
              id: 's1',
              initial: 'J_init',
              completion: [.to(target: 'done')],
              children: [
                .junction(
                  id: 'J_init',
                  transitions: [
                    .to(
                      target: 's12',
                      guard: (_, _) {
                        initGuardChecks++;
                        return initAllowed;
                      },
                    ),
                  ],
                ),
                .composite(
                  id: 's12',
                  on: {'up': .to(target: 'J_up')},
                ),
                .junction(
                  id: 'J_up',
                  transitions: [.to(target: 's1', kind: .local)],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();
      expect(machine.getState('s12')!.isActive, isTrue);
      expect(initGuardChecks, 1);

      // Disable s1's initial junction; upward local s12 -> J_up -> s1 does
      // not re-enter s1.initial, so it must succeed and complete s1 -> done.
      initAllowed = false;
      expect(await machine.handle('up'), isTrue);
      expect(initGuardChecks, 1);
      expect(machine.getState('done')!.isActive, isTrue);
    });

    test('explicit parallel descendant entry and junction backtracking probe '
        'untargeted sibling region initial junctions', () async {
      var r2Allowed = false;
      var r2GuardChecks = 0;
      var idleExited = false;

      final bpDirect = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              exit: () => idleExited = true,
              on: {'go': .to(target: 'r1a')},
            ),
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1_default',
                  children: [
                    .composite(id: 'r1_default'),
                    .composite(id: 'r1a'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'j2',
                  children: [
                    .junction(
                      id: 'j2',
                      transitions: [
                        .to(
                          target: 'r2a',
                          guard: (_, _) {
                            r2GuardChecks++;
                            return r2Allowed;
                          },
                        ),
                      ],
                    ),
                    .composite(id: 'r2a'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (m1, e1) = bpDirect.compile();
      expect(e1, isEmpty);
      m1!.start();

      expect(await m1.handle('go'), isFalse);
      expect(idleExited, isFalse);
      expect(m1.getState('idle')!.isActive, isTrue);
      expect(m1.getState('p')!.isActive, isFalse);
      expect(r2GuardChecks, 1);

      // Once j2 allows entry, go succeeds and evaluates j2's guard once.
      r2Allowed = true;
      r2GuardChecks = 0;
      expect(await m1.handle('go'), isTrue);
      expect(r2GuardChecks, 1);
      expect(m1.getState('r1a')!.isActive, isTrue);
      expect(m1.getState('r2a')!.isActive, isTrue);

      // Junction backtracking: idle -> j_entry -> [r1b, fallback] falls back
      // to fallback when r2.initial = j2 fails.
      r2Allowed = false;
      final bpBacktrack = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'j_entry')},
            ),
            .junction(
              id: 'j_entry',
              transitions: [
                .to(target: 'r1b'),
                .to(target: 'fallback'),
              ],
            ),
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1b',
                  children: [.composite(id: 'r1b')],
                ),
                .composite(
                  id: 'r2',
                  initial: 'j2',
                  children: [
                    .junction(
                      id: 'j2',
                      transitions: [
                        .to(target: 'r2a', guard: (_, _) => r2Allowed),
                      ],
                    ),
                    .composite(id: 'r2a'),
                  ],
                ),
              ],
            ),
            .composite(id: 'fallback'),
          ],
        ),
      );

      final (m2, e2) = bpBacktrack.compile();
      expect(e2, isEmpty);
      m2!.start();
      expect(await m2.handle('go'), isTrue);
      expect(m2.getState('fallback')!.isActive, isTrue);
      expect(m2.getState('p')!.isActive, isFalse);
    });

    test(
      'composite deep initial targeting parallel descendant probes untargeted '
      'sibling region initial junctions',
      () async {
        var r2Allowed = false;
        var idleExited = false;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                exit: () => idleExited = true,
                on: {'go': .to(target: 'outer')},
              ),
              .composite(
                id: 'outer',
                initial: 'r1a',
                children: [
                  .parallel(
                    id: 'p',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'r1_default',
                        children: [
                          .composite(id: 'r1_default'),
                          .composite(id: 'r1a'),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'j2',
                        children: [
                          .junction(
                            id: 'j2',
                            transitions: [
                              .to(target: 'r2a', guard: (_, _) => r2Allowed),
                            ],
                          ),
                          .composite(id: 'r2a'),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();

        expect(await m1.handle('go'), isFalse);
        expect(idleExited, isFalse);
        expect(m1.getState('idle')!.isActive, isTrue);
        expect(m1.getState('outer')!.isActive, isFalse);
        expect(m1.getState('p')!.isActive, isFalse);
        expect(m1.getState('r2')!.isActive, isFalse);

        r2Allowed = true;
        expect(await m1.handle('go'), isTrue);
        expect(m1.getState('outer')!.isActive, isTrue);
        expect(m1.getState('r1a')!.isActive, isTrue);
        expect(m1.getState('r2a')!.isActive, isTrue);
      },
    );

    test(
      'ForkState static lookahead probes branch targets, untargeted regions, '
      'Join -> Fork, and Fork -> Junction without double-evaluating guards',
      () async {
        // 1. Fork -> [S1(initial: J_dead), R2_a] disabled before idle exits.
        var idleExited = false;
        final bpDeadBranchInit = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                exit: () => idleExited = true,
                on: {'go': .to(target: 'F')},
              ),
              .fork(
                id: 'F',
                transitions: [
                  .to(target: 'S1'),
                  .to(target: 'R2_a'),
                ],
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'S1',
                    children: [
                      .composite(
                        id: 'S1',
                        initial: 'J_dead',
                        children: [
                          .junction(
                            id: 'J_dead',
                            transitions: [
                              .to(target: 'S1_leaf', guard: (_, _) => false),
                            ],
                          ),
                          .composite(id: 'S1_leaf'),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'R2_a',
                    children: [.composite(id: 'R2_a')],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m1, e1) = bpDeadBranchInit.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('go'), isFalse);
        expect(idleExited, isFalse);
        expect(m1.getState('idle')!.isActive, isTrue);

        // 2. Fork with failing untargeted 3rd region R3 disabled before exit.
        var idle3Exited = false;
        final bpUntargetedR3 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                exit: () => idle3Exited = true,
                on: {'go': .to(target: 'F')},
              ),
              .fork(
                id: 'F',
                transitions: [
                  .to(target: 'R1_a'),
                  .to(target: 'R2_a'),
                ],
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'R1_a',
                    children: [.composite(id: 'R1_a')],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'R2_a',
                    children: [.composite(id: 'R2_a')],
                  ),
                  .composite(
                    id: 'R3',
                    initial: 'J_r3',
                    children: [
                      .junction(
                        id: 'J_r3',
                        transitions: [
                          .to(target: 'R3_a', guard: (_, _) => false),
                        ],
                      ),
                      .composite(id: 'R3_a'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m2, e2) = bpUntargetedR3.compile();
        expect(e2, isEmpty);
        m2!.start();
        expect(await m2.handle('go'), isFalse);
        expect(idle3Exited, isFalse);
        expect(m2.getState('idle')!.isActive, isTrue);

        // 3. Join -> Fork(dead J) keeps final arriving region active.
        final bpJoinFork = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'P_src',
            children: [
              .parallel(
                id: 'P_src',
                children: [
                  .composite(
                    id: 'SR1',
                    initial: 'sr1a',
                    children: [
                      .composite(
                        id: 'sr1a',
                        completion: [.to(target: 'Join1')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'SR2',
                    initial: 'sr2_wait',
                    children: [
                      .composite(
                        id: 'sr2_wait',
                        on: {'done2': .to(target: 'sr2a')},
                      ),
                      .composite(
                        id: 'sr2a',
                        completion: [.to(target: 'Join1')],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'Join1',
                transitions: [.to(target: 'F_dst')],
              ),
              .fork(
                id: 'F_dst',
                transitions: [
                  .to(target: 'DR1_j'),
                  .to(target: 'DR2_a'),
                ],
              ),
              .parallel(
                id: 'P_dst',
                children: [
                  .composite(
                    id: 'DR1',
                    initial: 'DR1_a',
                    children: [
                      .junction(
                        id: 'DR1_j',
                        transitions: [
                          .to(target: 'DR1_a', guard: (_, _) => false),
                        ],
                      ),
                      .composite(id: 'DR1_a'),
                    ],
                  ),
                  .composite(
                    id: 'DR2',
                    initial: 'DR2_a',
                    children: [.composite(id: 'DR2_a')],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m3, e3) = bpJoinFork.compile();
        expect(e3, isEmpty);
        m3!.start();
        await m3.handle('done2');
        expect(m3.getState('P_src')!.isActive, isTrue);
        expect(m3.getState('sr2a')!.isActive, isTrue);
        expect(m3.getState('P_dst')!.isActive, isFalse);

        // 4. Fork -> [J1, R2_a]: fails cleanly before exit when J1 guard is
        // false, and evaluates J1 guard only once when true. Also verifies
        // Fork -> [J_up -> R1 (.local), R2_a] completes R1 without double-exit.
        var j1Allowed = false;
        var j1Checks = 0;
        var idle4Exited = false;
        final bpForkJ = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                exit: () => idle4Exited = true,
                on: {'go': .to(target: 'F')},
              ),
              .fork(
                id: 'F',
                transitions: [
                  .to(target: 'J1'),
                  .to(target: 'R2_a'),
                ],
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'R1_default',
                    children: [
                      .composite(id: 'R1_default'),
                      .junction(
                        id: 'J1',
                        transitions: [
                          .to(
                            target: 'R1_target',
                            guard: (_, _) {
                              j1Checks++;
                              return j1Allowed;
                            },
                          ),
                        ],
                      ),
                      .composite(id: 'R1_target'),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'R2_a',
                    children: [.composite(id: 'R2_a')],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m4, e4) = bpForkJ.compile();
        expect(e4, isEmpty);
        m4!.start();
        expect(await m4.handle('go'), isFalse);
        expect(idle4Exited, isFalse);
        expect(j1Checks, 1);

        j1Allowed = true;
        j1Checks = 0;
        expect(await m4.handle('go'), isTrue);
        expect(j1Checks, 1);
        expect(m4.getState('R1_target')!.isActive, isTrue);
        expect(m4.getState('R2_a')!.isActive, isTrue);

        // Upward-local branch from Fork -> J_up -> R1 completes R1 without exit.
        var r1ExitCount = 0;
        var r1Done = false;
        final bpForkUpLocal = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'F')},
              ),
              .fork(
                id: 'F',
                transitions: [
                  .to(target: 'J_up'),
                  .to(target: 'R2_a'),
                ],
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'R1_init',
                    exit: () => r1ExitCount++,
                    completion: [.to(action: () => r1Done = true)],
                    children: [
                      .composite(id: 'R1_init'),
                      .junction(
                        id: 'J_up',
                        transitions: [.to(target: 'R1', kind: .local)],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'R2_a',
                    children: [.composite(id: 'R2_a')],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m5, e5) = bpForkUpLocal.compile();
        expect(e5, isEmpty);
        m5!.start();
        expect(await m5.handle('go'), isTrue);
        expect(r1ExitCount, 0);
        expect(r1Done, isTrue);
        expect(m5.getState('R1')!.isActive, isTrue);
        expect(m5.getState('R1_init')!.isActive, isFalse);
      },
    );

    test(
      'Choice -> dead-end Junction throws StateError instead of stranding',
      () async {
        // 1. Default transition dead-ends at Junction.
        final bpDefaultDead = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'C')},
              ),
              .choice(
                id: 'C',
                transitions: [.to(target: 'ok', guard: (_, _) => false)],
                defaultTransition: .to(target: 'J_dead'),
              ),
              .junction(
                id: 'J_dead',
                transitions: [.to(target: 'ok', guard: (_, _) => false)],
              ),
              .composite(id: 'ok'),
            ],
          ),
        );
        final (m1, e1) = bpDefaultDead.compile();
        expect(e1, isEmpty);
        m1!.start();
        await expectLater(
          m1.handle('go'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains(
                  'ChoiceState(C) defaultTransition to JunctionState(J_dead)',
                ),
                contains('downstream JunctionBlueprint'),
                contains('Add a defaultTransition'),
              ),
            ),
          ),
        );

        // 2. Guarded transition passes then dead-ends at Junction: does not
        // silently run defaultTransition or strand in root.
        final bpGuardedDead = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {'go': .to(target: 'C')},
              ),
              .choice(
                id: 'C',
                transitions: [.to(target: 'J_dead', guard: (_, _) => true)],
                defaultTransition: .to(target: 'fallback'),
              ),
              .junction(
                id: 'J_dead',
                transitions: [.to(target: 'ok', guard: (_, _) => false)],
              ),
              .composite(id: 'ok'),
              .composite(id: 'fallback'),
            ],
          ),
        );
        final (m2, e2) = bpGuardedDead.compile();
        expect(e2, isEmpty);
        m2!.start();
        await expectLater(
          m2.handle('go'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains(
                  'ChoiceState(C) matched a guarded transition to JunctionState(J_dead)',
                ),
                contains('downstream JunctionBlueprint'),
                contains('Add a defaultTransition'),
              ),
            ),
          ),
        );
        expect(m2.getState('fallback')!.isActive, isFalse);
      },
    );

    test('local downward reopen into an emptied ParallelState runs static '
        'lookahead on inactive sibling initial junctions', () async {
      var allowR2 = true;
      var j2Checks = 0;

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
                  on: {'reopen': .to(target: 'r1', kind: .local)},
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'r1a',
                      children: [
                        .composite(
                          id: 'r1a',
                          on: {
                            'empty_inner': .to(target: 'outerP', kind: .local),
                          },
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'j2',
                      children: [
                        .junction(
                          id: 'j2',
                          transitions: [
                            .to(
                              target: 'r2a',
                              guard: (_, _) {
                                j2Checks++;
                                return allowR2;
                              },
                            ),
                          ],
                        ),
                        .composite(id: 'r2a'),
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

      // Empty innerP via upward .local to outerP.
      expect(await machine.handle('empty_inner'), isTrue);
      expect(machine.getState('innerP')!.isActive, isTrue);
      expect(machine.getState('r1')!.isActive, isFalse);
      expect(machine.getState('r2')!.isActive, isFalse);

      // Failing initial junction on inactive sibling r2 disables reopen.
      allowR2 = false;
      j2Checks = 0;
      expect(await machine.handle('reopen'), isFalse);
      expect(j2Checks, 1);
      expect(machine.getState('innerP')!.isActive, isTrue);
      expect(machine.getState('r1')!.isActive, isFalse);
      expect(machine.getState('r2')!.isActive, isFalse);

      // Passing guard re-enters both r1 and r2 while evaluating j2 once.
      allowR2 = true;
      j2Checks = 0;
      expect(await machine.handle('reopen'), isTrue);
      expect(j2Checks, 1);
      expect(machine.getState('r1a')!.isActive, isTrue);
      expect(machine.getState('r2a')!.isActive, isTrue);
    });
  });
}
