import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

enum States {
  root,
  s1,
  s11,
  s12,
  s2,
  s21,
  s22,
  p,
  r1,
  r11,
  r12,
  r2,
  r21,
  r22,
  choice,
  targetA,
  targetB,
  fork,
  r211,
  r212,
  r121,
}

enum Events { e1, e2, toP, toS1, toS2, forkEvent, toRoot }

void main() {
  group('PSSM Compliance Tests', () {
    test('Initial Transition with Action', () async {
      var initialActionCalled = false;
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: .root,
          initial: .s1,
          initialAction: () => initialActionCalled = true,
          children: [.composite(id: .s1)],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(machine.getState(.s1)!.isActive, isTrue);
      expect(initialActionCalled, isTrue);
    });

    test('Initial Transition with Choice Chaining', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: .root,
          initial: .choice,
          on: {.toRoot: .to(target: .root, kind: .external)},
          children: [
            .choice(
              id: .choice,
              defaultTransition: .to(target: .targetA),
              transitions: [.to(target: .targetB, guard: (e, d) => d == 'B')],
            ),
            .composite(id: .targetA),
            .composite(id: .targetB),
          ],
        ),
      );

      // Scenario 1: Default choice
      final (hsm, _) = machineDef.compile();
      hsm!.start();
      expect(hsm.getState(.targetA)!.isActive, isTrue);
      await hsm.handle(.toRoot, 'B');
      expect(hsm.getState(.targetB)!.isActive, isTrue);
    });

    test('Fork with Mixed History (Deep and Shallow)', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: .root,
          initial: .s1,
          children: [
            .composite(
              id: .s1,
              on: {
                .forkEvent: .to(target: .fork),
                .toP: .to(target: .p),
              },
            ),
            .parallel(
              id: .p,
              on: {.toS1: .to(target: .s1)},
              children: [
                .composite(
                  id: .r1,
                  initial: .r11,
                  children: [
                    .composite(
                      id: .r11,
                      on: {.e1: .to(target: .r121)},
                    ),
                    .composite(
                      id: .r12,
                      children: [.composite(id: .r121)],
                    ),
                  ],
                ),
                .composite(
                  id: .r2,
                  initial: .r21,
                  children: [
                    .composite(
                      id: .r21,
                      initial: .r212,
                      children: [
                        .composite(id: .r211),
                        .composite(
                          id: .r212,
                          on: {.e2: .to(target: .r211)},
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .fork(
              id: .fork,
              transitions: [
                .to(target: .r1, history: .shallow),
                .to(target: .r21, history: .deep),
              ],
            ),
          ],
        ),
      );

      final (hsm, errors) = machineDef.compile();
      expect(errors, isEmpty);
      hsm!.start();

      // 1. Setup: move to r12 and r211
      await hsm.handle(.toP);
      await hsm.handle(.e1); // r11 -> r12
      await hsm.handle(.e2); // r212 -> r211
      expect(hsm.getState(.r12)!.isActive, isTrue);
      expect(hsm.getState(.r121)!.isActive, isTrue);
      expect(hsm.getState(.r211)!.isActive, isTrue);

      // 2. Exit parallel state
      await hsm.handle(.toS1);
      expect(hsm.getState(.p)!.isActive, isFalse);

      // 3. Re-enter via Fork with mixed history
      await hsm.handle(.forkEvent);
      expect(hsm.getState(.p)!.isActive, isTrue);
      expect(
        hsm.getState(.r12)!.isActive,
        isTrue,
        reason: 'r1 shallow history should restore r12',
      );
      expect(
        hsm.getState(.r121)!.isActive,
        isFalse,
        reason: 'r1 shallow will not restore r121',
      );

      expect(
        hsm.getState(.r211)!.isActive,
        isTrue,
        reason: 'r21 deep history should restore r211',
      );
    });

    test('Inner vs Outer Transition Priority', () async {
      var innerCalled = false;
      var outerCalled = false;

      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: .root,
          initial: .s1,
          on: {Events.e1: .to(action: (e, d) => outerCalled = true)},
          children: [
            .composite(
              id: .s1,
              on: {Events.e1: .to(action: (e, d) => innerCalled = true)},
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      await machine.handle(Events.e1);

      expect(
        innerCalled,
        isTrue,
        reason: 'Inner handler should take precedence',
      );
      expect(outerCalled, isFalse, reason: 'Outer handler should be shadowed');
    });
  });

  group('PSSM v1.0 Reference Conformance Suite', () {
    test('Deferred 004-A & 004-B: deferral beats sibling handling regardless of '
        'region order', () async {
      // 004-A: Region 1 defers 'sig', Region 2 handles 'sig' -> defer wins.
      var r2HandledA = false;
      var replayedA = false;
      final bpA = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  initial: 's11',
                  children: [
                    .composite(
                      id: 's11',
                      defer: {'sig'},
                      on: {'next': .to(target: 's12')},
                    ),
                    .composite(
                      id: 's12',
                      on: {'sig': .to(action: (_, _) => replayedA = true)},
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  on: {'sig': .to(action: (_, _) => r2HandledA = true)},
                ),
              ],
            ),
          ],
        ),
      );
      final (mA, eA) = bpA.compile();
      expect(eA, isEmpty);
      mA!.start();
      expect(await mA.handle('sig'), isTrue);
      expect(r2HandledA, isFalse);
      await mA.handle('next');
      await mA.settled;
      expect(replayedA, isTrue);

      // 004-B: Region 1 handles 'sig', Region 2 defers 'sig' -> defer still wins.
      var r1HandledB = false;
      var replayedB = false;
      final bpB = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  on: {'sig': .to(action: (_, _) => r1HandledB = true)},
                ),
                .composite(
                  id: 'R2',
                  initial: 's21',
                  children: [
                    .composite(
                      id: 's21',
                      defer: {'sig'},
                      on: {'next': .to(target: 's22')},
                    ),
                    .composite(
                      id: 's22',
                      on: {'sig': .to(action: (_, _) => replayedB = true)},
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (mB, eB) = bpB.compile();
      expect(eB, isEmpty);
      mB!.start();
      expect(await mB.handle('sig'), isTrue);
      expect(r1HandledB, isFalse);
      await mB.handle('next');
      await mB.settled;
      expect(replayedB, isTrue);
    });

    test(
      'Transition 011-C: upward local transition completes enclosing composite '
      'without re-entering initial',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'S1',
            children: [
              .composite(
                id: 'S1',
                entry: () => log.add('S1.enter'),
                exit: () => log.add('S1.exit'),
                initial: 'S1.1',
                completion: [.to(target: 'S2', action: () => log.add('T3'))],
                children: [
                  .composite(
                    id: 'S1.1',
                    entry: () => log.add('S1.1.enter'),
                    exit: () => log.add('S1.1.exit'),
                    on: {
                      'go': .to(
                        target: 'S1',
                        kind: .local,
                        action: (_, _) => log.add('T2'),
                      ),
                    },
                  ),
                ],
              ),
              .composite(id: 'S2', entry: () => log.add('S2.enter')),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();
        log.clear();

        await machine.handle('go');
        expect(machine.getState('S2')!.isActive, isTrue);
        expect(log, ['S1.1.exit', 'T2', 'S1.exit', 'T3', 'S2.enter']);
      },
    );

    test('Final 001 with ParallelState root halts machine cleanly without '
        'running root.exit', () async {
      var rootExited = false;
      final observer = _StopRecordingObserver();

      final bp = MachineBlueprint<String, String>(
        root: .parallel(
          id: 'root',
          exit: () => rootExited = true,
          children: [
            .composite(
              id: 'R1',
              initial: 'r1a',
              children: [
                .composite(
                  id: 'r1a',
                  on: {'f1': .to(target: 'r1f')},
                ),
                .finish(id: 'r1f'),
              ],
            ),
            .composite(
              id: 'R2',
              initial: 'r2a',
              children: [
                .composite(
                  id: 'r2a',
                  on: {'f2': .to(target: 'r2f')},
                ),
                .finish(id: 'r2f'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile(observer: observer);
      expect(errors, isEmpty);
      machine!.start();

      await machine.handle('f1');
      expect(machine.isRunning, isTrue);
      expect(observer.stoppedCount, 0);

      await machine.handle('f2');
      expect(machine.isRunning, isFalse);
      expect(rootExited, isFalse);
      expect(observer.stoppedCount, 1);
    });

    test(
      'History 001-B & 002-D: deep and shallow default history transitions',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            on: {
              'deep': .to(target: 'S1', history: .deep),
              'shallow': .to(target: 'S1', history: .shallow),
              'leave': .to(target: 'idle'),
            },
            children: [
              .composite(id: 'idle'),
              .composite(
                id: 'S1',
                initial: 'S1.1',
                shallowHistoryDefault: .to(
                  target: 'S1.2',
                  action: () => log.add('H.default'),
                ),
                deepHistoryDefault: .to(
                  target: 'S1.3',
                  action: () => log.add('H*.default'),
                ),
                children: [
                  .composite(
                    id: 'S1.1',
                    on: {'fin': .to(target: 'S1.f')},
                  ),
                  .composite(
                    id: 'S1.2',
                    on: {'to1': .to(target: 'S1.1')},
                  ),
                  .composite(
                    id: 'S1.3',
                    initial: 'S1.3a',
                    children: [
                      .composite(
                        id: 'S1.3a',
                        on: {'to3b': .to(target: 'S1.3b')},
                      ),
                      .composite(id: 'S1.3b'),
                    ],
                  ),
                  .finish(id: 'S1.f'),
                ],
              ),
            ],
          ),
        );

        // History 001-B: deep default runs once, second visit restores S1.3b.
        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        await m1.handle('deep');
        expect(m1.getState('S1.3a')!.isActive, isTrue);
        expect(log, ['H*.default']);
        await m1.handle('to3b');
        await m1.handle('leave');
        log.clear();
        await m1.handle('deep');
        expect(m1.getState('S1.3b')!.isActive, isTrue);
        expect(log, isEmpty);

        // History 002-D: shallow default runs on first visit and again after FinalState.
        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        await m2.handle('shallow');
        expect(m2.getState('S1.2')!.isActive, isTrue);
        expect(log, ['H.default']);
        await m2.handle('to1');
        await m2.handle('fin');
        await m2.handle('leave');
        log.clear();
        await m2.handle('shallow');
        expect(m2.getState('S1.2')!.isActive, isTrue);
        expect(log, ['H.default']);
      },
    );

    test(
      'Junction 001, 002, and 003: static initial lookahead, disabled dead-end, '
      'and completion backtracking',
      () async {
        // Junction 001 & 002 combined via toggleable guard.
        var allow = false;
        final trace = <String>[];
        final bp12 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                exit: () => trace.add('wait.exit'),
                on: {'Start': .to(target: 'S1')},
              ),
              .composite(
                id: 'S1',
                entry: () => trace.add('S1.entry'),
                exit: () => trace.add('S1.exit'),
                initial: 'J',
                initialAction: () => trace.add('T1.1'),
                completion: [.to(target: 'end')],
                children: [
                  .junction(
                    id: 'J',
                    transitions: [
                      .to(
                        target: 'S1.1',
                        guard: (_, _) => allow,
                        action: (_, _) => trace.add('T1.2'),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'S1.1',
                    completion: [.to(target: 'S1.f')],
                  ),
                  .finish(id: 'S1.f'),
                ],
              ),
              .finish(id: 'end'),
            ],
          ),
        );

        final (m12, e12) = bp12.compile();
        expect(e12, isEmpty);
        m12!.start();
        // Junction 002: guard false leaves wait active without exit.
        expect(await m12.handle('Start'), isFalse);
        expect(m12.getState('wait')!.isActive, isTrue);
        expect(trace, isEmpty);

        // Junction 001: guard true runs exact trace.
        allow = true;
        expect(await m12.handle('Start'), isTrue);
        expect(trace, ['wait.exit', 'S1.entry', 'T1.1', 'T1.2', 'S1.exit']);
        expect(m12.isRunning, isFalse);

        // Junction 003: completion-triggered chained junctions with backtracking.
        final trace3 = <String>[];
        final bp3 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'S1.1',
            children: [
              .composite(
                id: 'S1.1',
                completion: [.to(target: 'J1')],
              ),
              .junction(
                id: 'J1',
                transitions: [
                  .to(
                    target: 'J_dead',
                    guard: (_, _) => true,
                    action: (_, _) => trace3.add('dead'),
                  ),
                  .to(
                    target: 'J_live',
                    guard: (_, _) => true,
                    action: (_, _) => trace3.add('T1.3'),
                  ),
                ],
              ),
              .junction(
                id: 'J_dead',
                transitions: [.to(target: 'S2', guard: (_, _) => false)],
              ),
              .junction(
                id: 'J_live',
                transitions: [
                  .to(
                    target: 'S2',
                    guard: (_, _) => true,
                    action: (_, _) => trace3.add('T3.1.1.2'),
                  ),
                ],
              ),
              .composite(id: 'S2'),
            ],
          ),
        );
        final (m3, e3) = bp3.compile();
        expect(e3, isEmpty);
        m3!.start();
        expect(m3.getState('S2')!.isActive, isTrue);
        expect(trace3, ['T1.3', 'T3.1.1.2']);
      },
    );

    test(
      'Join 001, 002, and 003: synchronization, nested exit, and outgoing guard',
      () async {
        final trace = <String>[];
        var allowOut = false;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'S1',
            children: [
              .parallel(
                id: 'S1',
                exit: () => trace.add('S1.exit'),
                on: {
                  'abort': .to(target: 'S3', action: (_, _) => trace.add('T5')),
                },
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'S1.1',
                    children: [
                      .composite(
                        id: 'S1.1',
                        initial: 'S1.1.1',
                        exit: () => trace.add('S1.1.exit'),
                        children: [
                          .composite(
                            id: 'S1.1.1',
                            exit: () => trace.add('S1.1.1.exit'),
                            completion: [
                              .to(target: 'J', action: () => trace.add('T1.2')),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'S1.2',
                    children: [
                      .composite(
                        id: 'S1.2',
                        exit: () => trace.add('S1.2.exit'),
                        completion: [
                          .to(target: 'J', action: () => trace.add('T1.4')),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'J',
                transitions: [
                  .to(
                    target: 'S2',
                    guard: () => allowOut,
                    action: () => trace.add('T3'),
                  ),
                ],
              ),
              .composite(id: 'S2', entry: () => trace.add('S2.entry')),
              .composite(
                id: 'S3',
                on: {'retry': .to(target: 'S1')},
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Join 002 + 003: S1.1.1 exits up through S1.1 to R1, then S1.2 sees
        // allowOut == false and stays active.
        expect(machine.getState('S1.1')!.isActive, isFalse);
        expect(machine.getState('S1.2')!.isActive, isTrue);
        expect(trace, ['S1.1.1.exit', 'S1.1.exit', 'T1.2']);

        // Abort clears arrived set; re-entering with allowOut == true runs Join 001/002.
        await machine.handle('abort');
        trace.clear();
        allowOut = true;
        await machine.handle('retry');
        expect(machine.getState('S2')!.isActive, isTrue);
        expect(trace, [
          'S1.1.1.exit',
          'S1.1.exit',
          'T1.2',
          'S1.2.exit',
          'S1.exit',
          'T1.4',
          'T3',
          'S2.entry',
        ]);
      },
    );

    test('Behavior 003-A, Exiting 002, and Terminate 002: doActivity gating and '
        'cancellation on exit and terminate', () {
      fakeAsync((async) {
        // Behavior 003-A: simple state waits for doActivity then completes.
        final gate1 = Completer<void>();
        final bp1 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'working',
            children: [
              .composite(
                id: 'working',
                doActivity: (_) => gate1.future,
                completion: [.to(target: 'done')],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m1, e1) = bp1.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(m1.getState('working')!.isActive, isTrue);
        gate1.complete();
        async.flushMicrotasks();
        async.resolve(m1.settled);
        expect(m1.getState('done')!.isActive, isTrue);

        // Exiting 002: exit cancels doActivity synchronously before onExit.
        final log = <String>[];
        final bp2 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                doActivity: (token) {
                  token.whenCancelled(() => log.add('activity.cancelled'));
                  return Completer<void>().future;
                },
                exit: () => log.add('busy.exit'),
                on: {'cancel': .to(target: 'idle')},
              ),
              .composite(id: 'idle'),
            ],
          ),
        );
        final (m2, e2) = bp2.compile();
        expect(e2, isEmpty);
        m2!.start();
        async.resolve(m2.handle('cancel'));
        expect(log, ['activity.cancelled', 'busy.exit']);

        // Terminate 002: TerminateState cancels doActivity and skips ancestor exit.
        var containerExited = false;
        late CancellationToken termToken;
        final bp3 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'container',
            children: [
              .composite(
                id: 'container',
                initial: 'active',
                exit: () => containerExited = true,
                children: [
                  .composite(
                    id: 'active',
                    doActivity: (token) {
                      termToken = token;
                      return Completer<void>().future;
                    },
                    on: {'halt': .to(target: 'term')},
                  ),
                  .terminate(id: 'term'),
                ],
              ),
            ],
          ),
        );
        final (m3, e3) = bp3.compile();
        expect(e3, isEmpty);
        m3!.start();
        async.resolve(m3.handle('halt'));
        expect(m3.isRunning, isFalse);
        expect(termToken.isCancelled, isTrue);
        expect(containerExited, isFalse);
      });
    });

    test(
      'Terminate 003: transition into nested TerminateState enters enclosing '
      'composite before terminating',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                on: {
                  'Start': .to(
                    target: 'term',
                    action: (_, _) => log.add('T2(effect)'),
                  ),
                },
              ),
              .composite(
                id: 'S1',
                entry: () => log.add('S1(entry)'),
                children: [.terminate(id: 'term')],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile(
          onTerminated: () => log.add('terminated'),
        );
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle('Start'), isTrue);
        expect(machine.isRunning, isFalse);
        expect(log, ['T2(effect)', 'S1(entry)', 'terminated']);
      },
    );

    test(
      'Junction 006: event-data guard and [else] fallback across initial and '
      'completion junctions',
      () async {
        MachineBlueprint<String, String> buildBlueprint(List<String> log) =>
            MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'wait',
                children: [
                  .composite(
                    id: 'wait',
                    on: {'Data': .to(target: 'S1')},
                  ),
                  .composite(
                    id: 'S1',
                    initial: 'J1',
                    initialAction: () => log.add('T1.1(effect)'),
                    completion: [
                      .to(target: 'end', action: () => log.add('T3(testEnd)')),
                    ],
                    children: [
                      .junction(
                        id: 'J1',
                        transitions: [
                          .to(
                            target: 'S1.3',
                            guard: (_, data) => data == true,
                            action: (_, _) => log.add('T1.3(effect)'),
                          ),
                        ],
                        defaultTransition: .to(
                          target: 'S1.2',
                          action: (_, _) => log.add('T1.2(effect)'),
                        ),
                      ),
                      .composite(id: 'S1.2'),
                      .composite(
                        id: 'S1.3',
                        completion: [.to(target: 'J2')],
                      ),
                      .junction(
                        id: 'J2',
                        transitions: [
                          .to(
                            target: 'S1.2',
                            guard: (_, _) => false,
                            action: (_, _) => log.add('T1.6(effect)'),
                          ),
                        ],
                        defaultTransition: .to(
                          target: 'S1.final',
                          action: (_, _) => log.add('T1.7(effect)'),
                        ),
                      ),
                      .finish(id: 'S1.final'),
                    ],
                  ),
                  .finish(id: 'end'),
                ],
              ),
            );

        // Data(true) takes guarded T1.3, then S1.3 completes through [else]
        // T1.7 and halts the machine.
        final logTrue = <String>[];
        final (mTrue, eTrue) = buildBlueprint(logTrue).compile();
        expect(eTrue, isEmpty);
        mTrue!.start();
        expect(await mTrue.handle('Data', true), isTrue);
        expect(mTrue.isRunning, isFalse);
        expect(logTrue, [
          'T1.1(effect)',
          'T1.3(effect)',
          'T1.7(effect)',
          'T3(testEnd)',
        ]);

        // Data(false) falls back to [else] T1.2 -> S1.2.
        final logFalse = <String>[];
        final (mFalse, eFalse) = buildBlueprint(logFalse).compile();
        expect(eFalse, isEmpty);
        mFalse!.start();
        expect(await mFalse.handle('Data', false), isTrue);
        expect(mFalse.isRunning, isTrue);
        expect(mFalse.getState('S1.2')!.isActive, isTrue);
        expect(logFalse, ['T1.1(effect)', 'T1.2(effect)']);
      },
    );

    test(
      'Transition 023: static lookahead disables unguarded-else dead-end '
      'completion and event junctions across fork into parallel state',
      () async {
        final log = <String>[];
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
                entry: () => log.add('S1(entry)'),
                exit: () => log.add('S1(exit)'),
                initial: 'S1.1',
                children: [
                  .composite(
                    id: 'S1.1',
                    entry: () => log.add('S1.1(entry)'),
                    exit: () => log.add('S1.1(exit)'),
                    completion: [.to(target: 'J_s1')],
                    on: {
                      'Continue': .to(
                        target: 'F_s2',
                        action: (_, _) => log.add('T1.3(effect)'),
                      ),
                    },
                  ),
                  .junction(
                    id: 'J_s1',
                    transitions: [.to(target: 'end', guard: (_, _) => false)],
                  ),
                ],
              ),
              .fork(
                id: 'F_s2',
                transitions: [
                  .to(target: 'S2.1'),
                  .to(target: 'S2.3'),
                ],
              ),
              .parallel(
                id: 'S2',
                entry: () => log.add('S2(entry)'),
                exit: () => log.add('S2(exit)'),
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'S2.1',
                    children: [
                      .composite(
                        id: 'S2.1',
                        entry: () => log.add('S2.1(entry)'),
                        on: {
                          'IntegerData': .to(
                            target: 'J_s2',
                            action: (_, d) => log.add('T2.1(effect)[in=$d]'),
                          ),
                        },
                      ),
                      .composite(
                        id: 'S2.2',
                        entry: () => log.add('S2.2(entry)'),
                      ),
                      .junction(
                        id: 'J_s2',
                        transitions: [
                          .to(
                            target: 'end',
                            guard: (_, d) => d == 5,
                            action: (_, d) => log.add('T2.2(effect)[in=$d]'),
                          ),
                          .to(
                            target: 'S2.2',
                            guard: (_, d) => d == 10,
                            action: (_, d) => log.add('T2.3(effect)[in=$d]'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'S2.3',
                    children: [
                      .composite(
                        id: 'S2.3',
                        entry: () => log.add('S2.3(entry)'),
                        completion: [.to(target: 'R2.final')],
                      ),
                      .finish(id: 'R2.final'),
                    ],
                  ),
                ],
              ),
              .composite(
                id: 'end',
                completion: [
                  .to(
                    target: 'root_final',
                    action: () => log.add('T6(testEnd)'),
                  ),
                ],
              ),
              .finish(id: 'root_final'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Start enters S1 -> S1.1; completion T1.2 -> J_s1 is disabled by
        // guard [false], so S1.1 remains active.
        expect(await machine.handle('Start'), isTrue);
        expect(machine.getState('S1.1')!.isActive, isTrue);

        // Continue forks into S2[S2.1, S2.3]; S2.3 completes immediately into
        // R2.final.
        expect(await machine.handle('Continue'), isTrue);
        expect(machine.getState('S2')!.isActive, isTrue);
        expect(machine.getState('S2.1')!.isActive, isTrue);
        expect(machine.getState('R2.final')!.isActive, isTrue);

        // IntegerData(20) fails both junction guards with no [else]: transition
        // is disabled before exit/action, leaving S2 and S2.1 active.
        final traceBefore20 = List<String>.of(log);
        expect(await machine.handle('IntegerData', 20), isFalse);
        expect(machine.getState('S2')!.isActive, isTrue);
        expect(machine.getState('S2.1')!.isActive, isTrue);
        expect(log, traceBefore20);

        // IntegerData(5) passes T2.2, exits S2 atomically before compound
        // actions, enters end, and halts the machine.
        expect(await machine.handle('IntegerData', 5), isTrue);
        expect(machine.isRunning, isFalse);
        expect(log, [
          'S1(entry)',
          'S1.1(entry)',
          'S1.1(exit)',
          'S1(exit)',
          'T1.3(effect)',
          'S2(entry)',
          'S2.1(entry)',
          'S2.3(entry)',
          'S2(exit)',
          'T2.1(effect)[in=5]',
          'T2.2(effect)[in=5]',
          'T6(testEnd)',
        ]);
      },
    );

    test(
      'History 001-C: deep history targeting one orthogonal region restores '
      'only that region while sibling region takes default initial entry',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                on: {'Start': .to(target: 'S1')},
              ),
              .parallel(
                id: 'S1',
                entry: () => log.add('S1(entry)'),
                exit: () => log.add('S1(exit)'),
                on: {'AnotherSignal': .to(target: 'S2')},
                completion: [
                  .to(
                    target: 'root_final',
                    action: () => log.add('T5(testEnd)'),
                  ),
                ],
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'S1.1',
                    children: [
                      .composite(
                        id: 'S1.1',
                        exit: () => log.add('S1.1(exit)'),
                        completion: [.to(target: 'S1.2')],
                      ),
                      .composite(
                        id: 'S1.2',
                        entry: () => log.add('S1.2(entry)'),
                        on: {'Continue': .to(target: 'R1_final')},
                      ),
                      .finish(id: 'R1_final'),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'S2.1',
                    children: [
                      .composite(
                        id: 'S2.1',
                        completion: [.to(target: 'S2.2')],
                      ),
                      .composite(
                        id: 'S2.2',
                        entry: () => log.add('S2.2(entry)'),
                        initial: 'S2.2.1',
                        completion: [.to(target: 'R2_final')],
                        children: [
                          .composite(
                            id: 'S2.2.1',
                            exit: () => log.add('S2.2.1(exit)'),
                            completion: [.to(target: 'S2.2.2')],
                          ),
                          .composite(
                            id: 'S2.2.2',
                            entry: () => log.add('S2.2.2(entry)'),
                            on: {'Continue': .to(target: 'S2.2_final')},
                          ),
                          .finish(id: 'S2.2_final'),
                        ],
                      ),
                      .finish(id: 'R2_final'),
                    ],
                  ),
                ],
              ),
              .composite(
                id: 'S2',
                completion: [.to(target: 'R2', history: .deep)],
              ),
              .finish(id: 'root_final'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Start enters S1 and settles in S1[S1.2, S2.2[S2.2.2]].
        expect(await machine.handle('Start'), isTrue);
        expect(machine.getState('S1.2')!.isActive, isTrue);
        expect(machine.getState('S2.2.2')!.isActive, isTrue);

        // AnotherSignal exits S1 to S2, whose completion re-enters R2 with deep
        // history (restoring S2.2 -> S2.2.2 directly without S2.1/S2.2.1) while
        // R1 takes default entry S1.1 -> S1.2.
        expect(await machine.handle('AnotherSignal'), isTrue);
        expect(machine.getState('S1.2')!.isActive, isTrue);
        expect(machine.getState('S2.2.2')!.isActive, isTrue);

        // Continue completes both regions and fires S1's completion T5.
        expect(await machine.handle('Continue'), isTrue);
        expect(machine.isRunning, isFalse);
        expect(log, [
          'S1(entry)',
          'S1.1(exit)',
          'S1.2(entry)',
          'S2.2(entry)',
          'S2.2.1(exit)',
          'S2.2.2(entry)',
          'S1(exit)',
          'S1(entry)',
          'S2.2(entry)',
          'S2.2.2(entry)',
          'S1.1(exit)',
          'S1.2(entry)',
          'S1(exit)',
          'T5(testEnd)',
        ]);
      },
    );
  });
}

final class _StopRecordingObserver extends MachineObserver<String, String> {
  int stoppedCount = 0;

  @override
  void onMachineStopped(Machine<String, String> machine) {
    stoppedCount++;
  }
}
