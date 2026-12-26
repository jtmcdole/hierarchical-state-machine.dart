import 'dart:async';

import 'package:test/test.dart';
import 'package:hierarchical_state_machine/src/machine.dart';

enum States {
  root,
  sub,
  choice,
  junction,
  fork,
  join,
  parallel,
  region1,
  region2,
  ending,
  term,
  missing,
}

enum Events { next, alt }

class TestObserver<S, E> extends MachineObserver<S, E> {}

Machine<States, Events> createTestMachine() {
  final blueprint = MachineBlueprint<States, Events>(
    root: .composite(
      id: States.root,
      children: [
        .composite(id: States.sub),
        .parallel(
          id: States.parallel,
          children: [
            .composite(id: States.region1),
            .composite(id: States.region2),
          ],
        ),
      ],
    ),
  );
  final (compiled, errors) = blueprint.compile();
  expect(errors, isEmpty);
  return compiled!;
}

void main() {
  group('Validation Errors', () {
    test('InvalidRootError formatting and properties', () {
      final error = InvalidRootError();
      expect(error.message, 'Root must be a State or ParallelState');
      expect(
        error.toString(),
        'ValidationError: Root must be a State or ParallelState',
      );
    });

    test('compile() rejects non-State root with InvalidRootError', () {
      final blueprint = MachineBlueprint<States, Events>(
        root: .terminate(id: States.term),
      );

      final (machine, errors) = blueprint.compile();
      expect(machine, isNull);
      expect(errors, [isA<InvalidRootError>()]);
    });

    test(
      'compile() rejects missing completion target with MissingStateError',
      () {
        final blueprint = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            completion: [.to(target: States.missing)],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(machine, isNull);
        expect(
          errors,
          contains(
            isA<MissingStateError<States>>()
                .having((e) => e.id, 'id', States.missing)
                .having((e) => e.sourceId, 'sourceId', States.root)
                .having((e) => e.context, 'context', 'completion handler'),
          ),
        );
      },
    );

    test(
      'compile() rejects choice option without target with TransitionError',
      () {
        final blueprint = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            children: [
              .composite(id: States.sub),
              .choice(
                id: States.choice,
                defaultTransition: .to(target: States.sub),
                transitions: [.to(action: (_, _) {})],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(machine, isNull);
        expect(
          errors,
          contains(
            isA<TransitionError<States>>()
                .having((e) => e.baseId, 'baseId', States.choice)
                .having((e) => e.targetId, 'targetId', isNull)
                .having(
                  (e) => e.details,
                  'details',
                  'choice option must specify a target state',
                ),
          ),
        );
      },
    );
  });

  group('HsmState runtime metadata', () {
    test(
      'exposes StateType for every state kind and inactive pseudostates',
      () {
        final blueprint = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.sub,
            children: [
              .composite(id: States.sub),
              .parallel(
                id: States.parallel,
                children: [
                  .composite(
                    id: States.region1,
                    completion: [.to(target: States.join)],
                  ),
                  .composite(
                    id: States.region2,
                    completion: [.to(target: States.join)],
                  ),
                ],
              ),
              .choice(
                id: States.choice,
                defaultTransition: .to(target: States.sub),
              ),
              .junction(
                id: States.junction,
                transitions: [.to(target: States.sub)],
              ),
              .fork(
                id: States.fork,
                transitions: [
                  .to(target: States.region1),
                  .to(target: States.region2),
                ],
              ),
              .join(
                id: States.join,
                transitions: [.to(target: States.sub)],
              ),
              .finish(id: States.ending),
              .terminate(id: States.term),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState(States.root)!.type, StateType.composite);
        expect(machine.getState(States.parallel)!.type, StateType.parallel);
        expect(machine.getState(States.choice)!.type, StateType.choice);
        expect(machine.getState(States.junction)!.type, StateType.junction);
        expect(machine.getState(States.fork)!.type, StateType.fork);
        expect(machine.getState(States.join)!.type, StateType.join);
        expect(machine.getState(States.ending)!.type, StateType.finish);
        expect(machine.getState(States.term)!.type, StateType.terminate);

        expect(machine.getState(States.sub)!.isActive, isTrue);
        expect(machine.getState(States.choice)!.isActive, isFalse);
        expect(machine.getState(States.junction)!.isActive, isFalse);
        expect(machine.getState(States.fork)!.isActive, isFalse);
        expect(machine.getState(States.join)!.isActive, isFalse);
        expect(machine.getState(States.term)!.isActive, isFalse);
      },
    );

    test('HsmState.path is unmodifiable', () {
      final machine = createTestMachine();
      final sub = machine.getState(States.sub)!;

      expect(() => sub.path.clear(), throwsUnsupportedError);
      expect(() => sub.path.add(machine.root), throwsUnsupportedError);
      expect([for (final s in sub.path) s.id], [States.root, States.sub]);
    });
  });

  group('toString() representations', () {
    test('EventHandler.toString() internal and external', () {
      final machine = createTestMachine();
      final targetState =
          machine.getState(States.sub) as BaseState<States, Events>;

      final handlerInternal = EventHandler<States, Events>(
        guard: (e, d) => true,
        action: (e, d) {},
      );
      expect(handlerInternal.toString(), contains('internal'));

      final handlerExternal = EventHandler<States, Events>(
        target: targetState,
        kind: TransitionKind.external,
      );
      expect(handlerExternal.toString(), contains('TransitionKind.external'));
    });

    test('ForkTransition.toString()', () {
      final machine = createTestMachine();
      final targetState =
          machine.getState(States.region1) as BaseState<States, Events>;
      final transition = ForkTransition<States, Events>(
        target: targetState,
        history: HistoryType.shallow,
      );
      expect(transition.toString(), contains('ForkTransition'));
      expect(transition.toString(), contains('shallow'));
    });
  });

  group('MachineObserver Default Methods', () {
    test('Base MachineObserver empty callbacks invoke cleanly', () {
      final observer = TestObserver<States, Events>();
      final machine = createTestMachine();
      final st = machine.getState(States.root) as BaseState<States, Events>;

      expect(() {
        observer.onMachineStarting(machine);
        observer.onMachineStarted(machine);
        observer.onMachineStopped(machine);
        observer.onMachineTerminated(machine);
        observer.onEventQueued(machine, Events.next, null);
        observer.onEventHandling(machine, Events.next, null);
        observer.onEventHandled(st, Events.next, null);
        observer.onEventUnhandled(st, Events.next, null);
        observer.onEventDeferred(st, Events.next, null);
        observer.onEventError(
          machine,
          Events.next,
          null,
          Exception('test'),
          StackTrace.current,
        );
        observer.onAsyncError(st, Exception('activity'), StackTrace.current);
        observer.onStateEnter(st);
        observer.onStateExit(st);
        observer.onTransition(st, st, Events.next, null, TransitionKind.local);
        observer.onInternalTransition(st, Events.next, null);
      }, returnsNormally);
    });

    test('const PrintObserver uses default formatter', () async {
      final blueprint = MachineBlueprint<States, Events>(
        name: 'ObsTest',
        root: .composite(
          id: States.root,
          initial: States.sub,
          children: [
            .composite(
              id: States.sub,
              on: {Events.next: .to(target: States.ending)},
            ),
            .finish(id: States.ending),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile(
        observer: const PrintObserver<States, Events>(),
      );
      expect(errors, isEmpty);

      final output = <String>[];
      await runZoned(
        () async {
          machine!.start();
          await machine.handle(Events.next);
          // Root FinalState halted automatically via _completeMachine(); stop() is a no-op.
          expect(machine.isRunning, isFalse);
          expect(machine.stop(), isFalse);
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => output.add(line),
        ),
      );

      expect(output, [
        'Machine(ObsTest): starting',
        'State(States.root): enter',
        'State(States.root): internal transition',
        'State(States.root): transition to State(States.sub) (local)',
        'State(States.sub): enter',
        'Machine(ObsTest): started',
        'Machine(ObsTest): queueing event Events.next data: null',
        'Machine(ObsTest): handling event Events.next data: null',
        'State(States.sub): handled event Events.next',
        'State(States.sub): transition to FinalState(States.ending) (external)',
        'State(States.sub): exit',
        'FinalState(States.ending): enter',
        'Machine(ObsTest): stopped',
      ]);
    });

    test(
      'PrintObserver formats all 16 callbacks with default and custom formatters',
      () {
        final machine = createTestMachine();
        final root = machine.getState(States.root)!;
        final sub = machine.getState(States.sub)!;
        final stack = StackTrace.fromString('trace-line');
        final error = StateError('boom');

        List<String> captureAll(PrintObserver<States, Events> observer) {
          final lines = <String>[];
          runZoned(
            () {
              observer.onMachineStarting(machine);
              observer.onMachineStarted(machine);
              observer.onMachineStopped(machine);
              observer.onMachineTerminated(machine);
              observer.onEventQueued(machine, Events.next, 'payload');
              observer.onEventHandling(machine, Events.next, 'payload');
              observer.onEventHandled(root, Events.next, 'payload');
              observer.onEventUnhandled(root, Events.alt, null);
              observer.onEventDeferred(root, Events.alt, null);
              observer.onEventError(
                machine,
                Events.next,
                'payload',
                error,
                stack,
              );
              observer.onAsyncError(root, error, stack);
              observer.onStateEnter(root);
              observer.onStateExit(root);
              observer.onTransition(
                root,
                sub,
                Events.next,
                'payload',
                TransitionKind.external,
              );
              observer.onInternalTransition(root, Events.next, 'payload');
              observer.onTransitionConflict(root, sub, Events.next, 'payload');
              observer.onTransitionConflict(root, sub, null, null);
            },
            zoneSpecification: ZoneSpecification(
              print: (_, _, _, line) => lines.add(line),
            ),
          );
          return lines;
        }

        const expected = [
          'Machine(): starting',
          'Machine(): started',
          'Machine(): stopped',
          'Machine(): terminated',
          'Machine(): queueing event Events.next data: payload',
          'Machine(): handling event Events.next data: payload',
          'State(States.root): handled event Events.next',
          'State(States.root): unhandled event Events.alt',
          'State(States.root): deferring event Events.alt',
          'Machine(): error handling Events.next: Bad state: boom\ntrace-line',
          'State(States.root): async error: Bad state: boom\ntrace-line',
          'State(States.root): enter',
          'State(States.root): exit',
          'State(States.root): transition to State(States.sub) (external)',
          'State(States.root): internal transition',
          'State(States.root): suppressed conflicting transition from '
              'State(States.sub) on Events.next',
          'State(States.root): suppressed conflicting transition from '
              'State(States.sub)',
        ];

        final defaultLines = captureAll(const PrintObserver<States, Events>());
        expect(defaultLines, expected);

        final customLines = captureAll(
          PrintObserver<States, Events>(formatter: (msg) => '[HSM] $msg'),
        );
        expect(customLines, [for (final line in expected) '[HSM] $line']);
      },
    );

    test(
      'stopping a ParallelState root inside onEventHandling resolves handle() '
      'to false without invoking root guards',
      () async {
        var guardCalled = false;
        final bp = MachineBlueprint<States, Events>(
          root: .parallel(
            id: States.parallel,
            on: {
              Events.next: .to(
                guard: (_, _) {
                  guardCalled = true;
                  return true;
                },
              ),
            },
            children: [
              .composite(id: States.region1),
              .composite(id: States.region2),
            ],
          ),
        );

        final (machine, errors) = bp.compile(
          observer: _StopOnHandlingObserver<States, Events>(),
        );
        expect(errors, isEmpty);
        machine!.start();

        final handled = await machine.handle(Events.next);
        expect(handled, isFalse);
        expect(guardCalled, isFalse);
        expect(machine.isRunning, isFalse);
        expect(machine.isHandlingEvent, isFalse);
      },
    );
  });

  group('MachineObserver.onTransitionConflict', () {
    test(
      'reports suppressed local sibling before winning escape executes',
      () async {
        final trace = <String>[];
        final observer = _ConflictRecorder<String, String>(
          onConflict: (parallel, suppressed, event, data) {
            expect(parallel.isActive, isTrue);
            expect(suppressed.isActive, isTrue);
            trace.add('conflict:${parallel.id}:${suppressed.id}:$event:$data');
          },
          onTransitionLog: (source, target) =>
              trace.add('transition:${source.id}->${target.id}'),
        );

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(target: 'outside')},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'go': .to(target: 'b2')},
                      ),
                      .composite(id: 'b2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();
        trace.clear();

        expect(await machine.handle('go', 'payload'), isTrue);
        expect(machine.getState('outside')!.isActive, isTrue);
        expect(trace, ['conflict:p:b1:go:payload', 'transition:a1->outside']);
      },
    );

    test(
      'reports suppressed later escape when earlier region stays local',
      () async {
        final conflicts = <(String, String, String?, Object?)>[];
        final observer = _ConflictRecorder<String, String>(
          onConflict: (parallel, suppressed, event, data) {
            conflicts.add((parallel.id, suppressed.id, event, data));
          },
        );

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(target: 'a2')},
                      ),
                      .composite(id: 'a2'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'go': .to(target: 'outside')},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r3',
                    initial: 'c1',
                    children: [
                      .composite(
                        id: 'c1',
                        on: {'go': .to(target: 'c2')},
                      ),
                      .composite(id: 'c2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle('go'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('a2')!.isActive, isTrue);
        expect(machine.getState('b1')!.isActive, isTrue);
        expect(machine.getState('c2')!.isActive, isTrue);
        expect(conflicts, [('p', 'b1', 'go', null)]);
      },
    );

    test(
      'reports second escaping region when two regions compete to exit',
      () async {
        final conflicts = <(String, String, String?)>[];
        final observer = _ConflictRecorder<String, String>(
          onConflict: (parallel, suppressed, event, _) {
            conflicts.add((parallel.id, suppressed.id, event));
          },
        );

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(target: 'outsideA')},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'go': .to(target: 'outsideB')},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outsideA'),
              .composite(id: 'outsideB'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle('go'), isTrue);
        expect(machine.getState('outsideA')!.isActive, isTrue);
        expect(conflicts, [('p', 'b1', 'go')]);
      },
    );

    test('does not report synchronized ExitPoint completion as conflict, '
        'but reports a conflicting third region', () async {
      final conflicts = <(String, String, String?)>[];
      final observer = _ConflictRecorder<String, String>(
        onConflict: (parallel, suppressed, event, _) {
          conflicts.add((parallel.id, suppressed.id, event));
        },
      );

      final bp = PortMachineBlueprint<String, String, Never, _ConflictExit>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {.done: .to(target: 'after')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'go': .to(exit: .done)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'go': .to(exit: .done)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r3',
                  initial: 'c1',
                  children: [
                    .composite(
                      id: 'c1',
                      on: {'go': .to(target: 'c2')},
                    ),
                    .composite(id: 'c2'),
                  ],
                ),
              ],
            ),
            .composite(id: 'after'),
          ],
        ),
      );

      final (machine, errors) = bp.compile(observer: observer);
      expect(errors, isEmpty);
      machine!.start();

      expect(await machine.handle('go'), isTrue);
      expect(machine.getState('after')!.isActive, isTrue);
      // Only r3 (c1 -> c2) conflicted; r1 and r2 synchronized cleanly on done.
      expect(conflicts, [('p', 'c1', 'go')]);
    });

    test(
      'reports competing barrier completion suppressed by higher-priority park',
      () async {
        final conflicts = <(String, String, String?)>[];
        final observer = _ConflictRecorder<String, String>(
          onConflict: (parallel, suppressed, event, _) {
            conflicts.add((parallel.id, suppressed.id, event));
          },
        );

        final bp = PortMachineBlueprint<String, String, Never, _ConflictExit>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {
                  .done: .to(target: 'doneState'),
                  .abort: .to(target: 'abortState'),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(exit: .done)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {
                          'finish': .to(exit: .done),
                          'go': .to(exit: .abort),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r3',
                    initial: 'c1',
                    children: [
                      .composite(
                        id: 'c1',
                        on: {'park': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'doneState'),
              .composite(id: 'abortState'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        // Park r3 at abort (requires r2 + r3).
        expect(await machine.handle('park'), isTrue);
        expect(conflicts, isEmpty);

        // On 'go', r1 parks at done while r2 tries to complete abort.
        expect(await machine.handle('go'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(conflicts, [('p', 'b1', 'go')]);
      },
    );

    test(
      'does not fire when a sibling region defers the event (PSSM Deferred 004)',
      () async {
        final conflicts = <(String, String)>[];
        final deferred = <String>[];
        final observer = _ConflictRecorder<String, String>(
          onConflict: (parallel, suppressed, _, _) {
            conflicts.add((parallel.id, suppressed.id));
          },
          onDeferredLog: (state) => deferred.add(state.id),
        );

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(target: 'outside')},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'go': .to(target: 'b2')},
                      ),
                      .composite(id: 'b2'),
                    ],
                  ),
                  .composite(
                    id: 'r3',
                    initial: 'c1',
                    children: [
                      .composite(id: 'c1', defer: {'go'}),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle('go'), isTrue);
        expect(machine.getState('p')!.isActive, isTrue);
        expect(deferred, ['c1']);
        expect(conflicts, isEmpty);
      },
    );

    test('propagates inner ParallelState conflicts through outer ParallelState '
        'and drops inner conflicts when outer suppresses the region', () async {
      final conflicts = <(String, String, String?)>[];
      final observer = _ConflictRecorder<String, String>(
        onConflict: (parallel, suppressed, event, _) {
          conflicts.add((parallel.id, suppressed.id, event));
        },
      );

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              children: [
                .composite(
                  id: 'outerR0',
                  initial: 'o0',
                  children: [
                    .composite(
                      id: 'o0',
                      on: {'outerEscape': .to(target: 'outsideOuter')},
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR1',
                  initial: 'innerP',
                  children: [
                    .parallel(
                      id: 'innerP',
                      children: [
                        .composite(
                          id: 'ir1',
                          initial: 'ia1',
                          children: [
                            .composite(
                              id: 'ia1',
                              on: {
                                'innerOnly': .to(target: 'afterInner'),
                                'outerEscape': .to(target: 'afterInner'),
                              },
                            ),
                          ],
                        ),
                        .composite(
                          id: 'ir2',
                          initial: 'ib1',
                          children: [
                            .composite(
                              id: 'ib1',
                              on: {
                                'innerOnly': .to(target: 'ib2'),
                                'outerEscape': .to(target: 'ib2'),
                              },
                            ),
                            .composite(id: 'ib2'),
                          ],
                        ),
                      ],
                    ),
                    .composite(id: 'afterInner'),
                  ],
                ),
              ],
            ),
            .composite(id: 'outsideOuter'),
          ],
        ),
      );

      // Case A: inner conflict propagates when outerP commits innerP's work.
      final (m1, e1) = bp.compile(observer: observer);
      expect(e1, isEmpty);
      m1!.start();
      expect(await m1.handle('innerOnly'), isTrue);
      expect(m1.getState('afterInner')!.isActive, isTrue);
      expect(conflicts, [('innerP', 'ib1', 'innerOnly')]);

      // Case B: outerR0 escapes outerP, suppressing innerP's winning ia1
      // without reporting the unexecuted innerP conflict.
      conflicts.clear();
      final (m2, e2) = bp.compile(observer: observer);
      expect(e2, isEmpty);
      m2!.start();
      expect(await m2.handle('outerEscape'), isTrue);
      expect(m2.getState('outsideOuter')!.isActive, isTrue);
      expect(conflicts, [('outerP', 'ia1', 'outerEscape')]);
    });

    test(
      'stopping inside onTransitionConflict aborts before winning transition',
      () async {
        var winningActionRan = false;
        late Machine<String, String> machine;
        final observer = _ConflictRecorder<String, String>(
          onConflict: (_, _, _, _) => machine.stop(),
        );

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {
                          'go': .to(
                            target: 'outside',
                            action: (_, _) => winningActionRan = true,
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'go': .to(target: 'b2')},
                      ),
                      .composite(id: 'b2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (compiled, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle('go'), isFalse);
        expect(machine.isRunning, isFalse);
        expect(winningActionRan, isFalse);
      },
    );

    test('throwing inside onTransitionConflict aborts cleanly and notifies '
        'onEventError', () async {
      final errorsSeen = <Object>[];
      final observer = _ConflictRecorder<String, String>(
        onConflict: (_, _, _, _) => throw StateError('strict conflict'),
        onEventErrorLog: (error) => errorsSeen.add(error),
      );

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'go': .to(target: 'outside')},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'go': .to(target: 'b2')},
                    ),
                    .composite(id: 'b2'),
                  ],
                ),
              ],
            ),
            .composite(id: 'outside'),
          ],
        ),
      );

      final (machine, errors) = bp.compile(observer: observer);
      expect(errors, isEmpty);
      machine!.start();

      await expectLater(machine.handle('go'), throwsStateError);
      expect(errorsSeen, hasLength(1));
      expect(machine.getState('p')!.isActive, isTrue);
      expect(machine.getState('a1')!.isActive, isTrue);
      expect(machine.getState('b1')!.isActive, isTrue);
    });
  });
}

enum _ConflictExit { done, abort }

final class _ConflictRecorder<S, E> extends MachineObserver<S, E> {
  final void Function(
    HsmState<S, E> parallelState,
    HsmState<S, E> suppressedSource,
    E? event,
    Object? data,
  )?
  onConflict;
  final void Function(HsmState<S, E> source, HsmState<S, E> target)?
  onTransitionLog;
  final void Function(HsmState<S, E> state)? onDeferredLog;
  final void Function(Object error)? onEventErrorLog;

  _ConflictRecorder({
    this.onConflict,
    this.onTransitionLog,
    this.onDeferredLog,
    this.onEventErrorLog,
  });

  @override
  void onTransitionConflict(
    HsmState<S, E> parallelState,
    HsmState<S, E> suppressedSource,
    E? event,
    Object? data,
  ) {
    onConflict?.call(parallelState, suppressedSource, event, data);
  }

  @override
  void onTransition(
    HsmState<S, E> source,
    HsmState<S, E> target,
    E? event,
    Object? data,
    TransitionKind kind,
  ) {
    onTransitionLog?.call(source, target);
  }

  @override
  void onEventDeferred(HsmState<S, E> state, E event, Object? data) {
    onDeferredLog?.call(state);
  }

  @override
  void onEventError(
    Machine<S, E> machine,
    E event,
    Object? data,
    Object error,
    StackTrace stackTrace,
  ) {
    onEventErrorLog?.call(error);
  }
}

final class _StopOnHandlingObserver<S, E> extends MachineObserver<S, E> {
  @override
  void onEventHandling(Machine<S, E> machine, E event, Object? data) {
    machine.stop();
  }
}
