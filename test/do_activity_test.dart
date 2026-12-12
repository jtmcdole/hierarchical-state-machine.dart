import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

final class _AsyncErrorObserver extends MachineObserver<String, String> {
  final List<(String stateId, Object error)> errors = [];

  @override
  void onAsyncError(
    HsmState<String, String> state,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add((state.id, error));
  }
}

void main() {
  group('Cancelable doActivity & CancellationToken', () {
    test(
      'Behavior 003-A: simple state waits for doActivity then fires completion transition',
      () {
        fakeAsync((async) {
          final log = <String>[];
          final gate = Completer<void>();

          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'loading',
              children: [
                .composite(
                  id: 'loading',
                  entry: () => log.add('enter:loading'),
                  doActivity: (token) async {
                    log.add('do:start');
                    await gate.future;
                    log.add('do:end');
                  },
                  exit: () => log.add('exit:loading'),
                  completion: [
                    .to(target: 'ready', action: () => log.add('comp:ready')),
                  ],
                ),
                .composite(id: 'ready', entry: () => log.add('enter:ready')),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();
          async.flushMicrotasks();

          // Still waiting on doActivity.
          expect(machine.getState('loading')!.isActive, isTrue);
          expect(machine.getState('ready')!.isActive, isFalse);
          expect(log, ['enter:loading', 'do:start']);

          // Finish activity -> schedules async completion -> transitions to ready.
          gate.complete();
          async.flushMicrotasks();
          async.resolve(machine.settled);

          expect(machine.getState('loading')!.isActive, isFalse);
          expect(machine.getState('ready')!.isActive, isTrue);
          expect(log, [
            'enter:loading',
            'do:start',
            'do:end',
            'exit:loading',
            'comp:ready',
            'enter:ready',
          ]);
        });
      },
    );

    test(
      'Behavior 003-B: doActivity completing without completion handler leaves state active',
      () {
        fakeAsync((async) {
          final gate = Completer<void>();
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'working',
              children: [
                .composite(id: 'working', doActivity: (_) => gate.future),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();
          gate.complete();
          async.flushMicrotasks();
          async.resolve(machine.settled);

          expect(machine.isRunning, isTrue);
          expect(machine.getState('working')!.isActive, isTrue);
        });
      },
    );

    test(
      'Exiting 002: early exit cancels CancellationToken synchronously before onExit',
      () {
        fakeAsync((async) {
          final log = <String>[];
          late CancellationToken capturedToken;
          var cancelledResolved = false;

          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'busy',
              children: [
                .composite(
                  id: 'busy',
                  doActivity: (token) {
                    capturedToken = token;
                    token.whenCancelled(() => log.add('token:whenCancelled'));
                    token.cancelled.then((_) => cancelledResolved = true);
                    return Completer<void>().future;
                  },
                  exit: () {
                    expect(capturedToken.isCancelled, isTrue);
                    log.add('exit:busy');
                  },
                  on: {'cancel': .to(target: 'idle')},
                ),
                .composite(id: 'idle', entry: () => log.add('enter:idle')),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();
          expect(capturedToken.isCancelled, isFalse);

          async.resolve(machine.handle('cancel'));
          async.flushMicrotasks();

          expect(capturedToken.isCancelled, isTrue);
          expect(cancelledResolved, isTrue);
          expect(log, ['token:whenCancelled', 'exit:busy', 'enter:idle']);

          // Post-cancellation whenCancelled runs synchronously and cancelled resolves.
          var lateSyncRan = false;
          capturedToken.whenCancelled(() => lateSyncRan = true);
          expect(lateSyncRan, isTrue);
          async.resolve(capturedToken.cancelled);
        });
      },
    );

    test(
      'Terminate 002: stop() and TerminateState immediately cancel running doActivity',
      () {
        fakeAsync((async) {
          late CancellationToken stopToken;
          late CancellationToken termToken;

          final bpStop = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'a',
              children: [
                .composite(
                  id: 'a',
                  doActivity: (token) {
                    stopToken = token;
                    return Completer<void>().future;
                  },
                ),
              ],
            ),
          );

          final (m1, e1) = bpStop.compile();
          expect(e1, isEmpty);
          m1!.start();
          expect(stopToken.isCancelled, isFalse);
          expect(m1.stop(), isTrue);
          expect(stopToken.isCancelled, isTrue);

          final bpTerm = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  doActivity: (token) {
                    termToken = token;
                    return Completer<void>().future;
                  },
                  children: [
                    .composite(
                      id: 'r1',
                      on: {'boom': .to(target: 'term')},
                    ),
                    .composite(id: 'r2'),
                  ],
                ),
                .terminate(id: 'term'),
              ],
            ),
          );

          final (m2, e2) = bpTerm.compile();
          expect(e2, isEmpty);
          m2!.start();
          expect(termToken.isCancelled, isFalse);
          async.resolve(m2.handle('boom'));
          expect(m2.isRunning, isFalse);
          expect(termToken.isCancelled, isTrue);
        });
      },
    );

    test('composite and parallel states wait for both regions and doActivity '
        '(UML §14.2.3.8.3)', () {
      fakeAsync((async) {
        // Order 1: FinalState finishes before composite doActivity.
        final gate1 = Completer<void>();
        final bpComposite = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 'step',
                doActivity: (_) => gate1.future,
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'step',
                    on: {'fin': .to(target: 'comp_f')},
                  ),
                  .finish(id: 'comp_f'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (m1, e1) = bpComposite.compile();
        expect(e1, isEmpty);
        m1!.start();
        async.resolve(m1.handle('fin'));
        expect(m1.getState('comp_f')!.isActive, isTrue);
        expect(m1.getState('done')!.isActive, isFalse);

        gate1.complete();
        async.flushMicrotasks();
        async.resolve(m1.settled);
        expect(m1.getState('done')!.isActive, isTrue);

        // Order 2: Parallel doActivity finishes before regions finish.
        final gate2 = Completer<void>();
        final bpParallel = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                doActivity: (_) => gate2.future,
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1a',
                    children: [
                      .composite(
                        id: 'r1a',
                        on: {'fin': .to(target: 'r1f')},
                      ),
                      .finish(id: 'r1f'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2f',
                    children: [.finish(id: 'r2f')],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (m2, e2) = bpParallel.compile();
        expect(e2, isEmpty);
        m2!.start();
        gate2.complete();
        async.flushMicrotasks();
        expect(m2.getState('p')!.isActive, isTrue);
        expect(m2.getState('done')!.isActive, isFalse);

        async.resolve(m2.handle('fin'));
        expect(m2.getState('done')!.isActive, isTrue);
      });
    });

    test(
      'sync/async activity errors, cancellation callback errors, and async completion throws route to onAsyncError with no uncaught Zone error',
      () {
        final uncaught = <Object>[];

        runZonedGuarded(() {
          fakeAsync((async) {
            final observer = _AsyncErrorObserver();

            // 1. Synchronous throw inside doActivity.
            final bpSync = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'bad_sync',
                children: [
                  .composite(
                    id: 'bad_sync',
                    doActivity: (_) => throw StateError('sync fail'),
                    completion: [.to(target: 'done')],
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );
            final (m1, e1) = bpSync.compile(observer: observer);
            expect(e1, isEmpty);
            m1!.start();
            async.flushMicrotasks();
            expect(m1.getState('bad_sync')!.isActive, isTrue);
            expect(m1.getState('done')!.isActive, isFalse);

            // 2. Asynchronous throw inside doActivity.
            final bpAsync = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'bad_async',
                children: [
                  .composite(
                    id: 'bad_async',
                    doActivity: (_) async {
                      await Future<void>.delayed(Duration.zero);
                      throw StateError('async fail');
                    },
                    completion: [.to(target: 'done')],
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );
            final (m2, e2) = bpAsync.compile(observer: observer);
            expect(e2, isEmpty);
            m2!.start();
            async.elapse(Duration.zero);
            expect(m2.getState('bad_async')!.isActive, isTrue);

            // 3. Throwing whenCancelled callback still runs remaining callbacks.
            var secondCallbackRan = false;
            final bpCancelErr = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'cancel_err',
                children: [
                  .composite(
                    id: 'cancel_err',
                    doActivity: (token) {
                      token.whenCancelled(() => throw StateError('cb fail'));
                      token.whenCancelled(() => secondCallbackRan = true);
                      return Completer<void>().future;
                    },
                    on: {'leave': .to(target: 'done')},
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );
            final (m3, e3) = bpCancelErr.compile(observer: observer);
            expect(e3, isEmpty);
            m3!.start();
            async.resolve(m3.handle('leave'));
            expect(secondCallbackRan, isTrue);

            // 4. Async completion transition action throwing routes to onAsyncError.
            final gate = Completer<void>();
            final bpCompErr = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'comp_err',
                children: [
                  .composite(
                    id: 'comp_err',
                    doActivity: (_) => gate.future,
                    completion: [
                      .to(
                        target: 'done',
                        action: () => throw StateError('comp action fail'),
                      ),
                    ],
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );
            final (m4, e4) = bpCompErr.compile(observer: observer);
            expect(e4, isEmpty);
            m4!.start();
            gate.complete();
            async.flushMicrotasks();
            async.resolve(m4.settled);

            expect(
              [for (final e in observer.errors) e.$1],
              ['bad_sync', 'bad_async', 'cancel_err', 'comp_err'],
            );
          });
        }, (error, _) => uncaught.add(error));

        expect(uncaught, isEmpty);
      },
    );

    test(
      'stale completion from an uncooperative doActivity is ignored after rapid exit and re-entry',
      () {
        fakeAsync((async) {
          final completers = <Completer<void>>[];
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'work',
              children: [
                .composite(
                  id: 'work',
                  doActivity: (_) {
                    final c = Completer<void>();
                    completers.add(c);
                    return c.future;
                  },
                  on: {'reset': .to(target: 'work', kind: .external)},
                  completion: [.to(target: 'done')],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();
          expect(completers, hasLength(1));

          // Re-enter work before first activity finishes.
          async.resolve(machine.handle('reset'));
          expect(completers, hasLength(2));

          // First (stale) activity finishes: must NOT complete the new entry!
          completers[0].complete();
          async.flushMicrotasks();
          expect(machine.getState('work')!.isActive, isTrue);
          expect(machine.getState('done')!.isActive, isFalse);

          // Second (current) activity finishes: transitions to done.
          completers[1].complete();
          async.flushMicrotasks();
          async.resolve(machine.settled);
          expect(machine.getState('done')!.isActive, isTrue);
        });
      },
    );

    test('Serializer.decode restarts doActivity on awakened active states', () {
      fakeAsync((async) {
        var starts = 0;
        final gates = <Completer<void>>[];

        final blueprint = MachineBlueprint<String, String>(
          name: 'AwakenActivity',
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                doActivity: (_) {
                  starts++;
                  final c = Completer<void>();
                  gates.add(c);
                  return c.future;
                },
                completion: [.to(target: 'done')],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (m1, e1) = blueprint.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(starts, 1);

        final snapshot = async.resolve(m1.serializer.encode(m1));
        m1.stop();

        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        async.resolve(
          m2!.serializer.decode(
            m2,
            snapshot,
            stateFactory: (id) => id as String,
            eventFactory: (e) => e as String,
            dataFactory: (d) => d,
          ),
        );

        // Restored active state restarted doActivity.
        expect(starts, 2);
        expect(m2.getState('busy')!.isActive, isTrue);

        gates[1].complete();
        async.flushMicrotasks();
        async.resolve(m2.settled);
        expect(m2.getState('done')!.isActive, isTrue);
      });
    });

    test(
      'copyWith supports doActivity and PlantUmlEncoder emits do / Activity()',
      () {
        Future<void> work(CancellationToken _) async {}
        final comp = CompositeBlueprint<String, String>(
          id: 'c',
        ).copyWith(doActivity: (to: work));
        final par = ParallelBlueprint<String, String>(
          id: 'p',
          children: [
            comp,
            .composite(id: 'r2'),
          ],
        ).copyWith(doActivity: (to: work));

        expect(comp.doActivity, same(work));
        expect(par.doActivity, same(work));
        expect(comp.copyWith(doActivity: (to: null)).doActivity, isNull);
        expect(par.copyWith(doActivity: (to: null)).doActivity, isNull);

        final uml = MachineBlueprint<String, String>(root: par).toPlantUml();
        expect(uml, contains('  p : do / Activity()'));
        expect(uml, contains('    c : do / Activity()'));
      },
    );

    test(
      'Behavior 004: internal transition does not abort running doActivity',
      () {
        fakeAsync((async) {
          late CancellationToken compToken;
          final compGate = Completer<void>();
          var compInternalCount = 0;

          final bpComposite = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'busy',
              children: [
                .composite(
                  id: 'busy',
                  doActivity: (token) {
                    compToken = token;
                    return compGate.future;
                  },
                  on: {'ping': .to(action: (_, _) => compInternalCount++)},
                  completion: [.to(target: 'done')],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (m1, e1) = bpComposite.compile();
          expect(e1, isEmpty);
          m1!.start();

          expect(async.resolve(m1.handle('ping')), isTrue);
          expect(compInternalCount, 1);
          expect(compToken.isCancelled, isFalse);
          expect(m1.getState('busy')!.isActive, isTrue);

          compGate.complete();
          async.flushMicrotasks();
          async.resolve(m1.settled);
          expect(compToken.isCancelled, isFalse);
          expect(m1.getState('done')!.isActive, isTrue);

          // Same guarantee on ParallelState.
          late CancellationToken parToken;
          final parGate = Completer<void>();
          var parInternalCount = 0;

          final bpParallel = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  doActivity: (token) {
                    parToken = token;
                    return parGate.future;
                  },
                  on: {'ping': .to(action: (_, _) => parInternalCount++)},
                  completion: [.to(target: 'done')],
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'r1f',
                      children: [.finish(id: 'r1f')],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2f',
                      children: [.finish(id: 'r2f')],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (m2, e2) = bpParallel.compile();
          expect(e2, isEmpty);
          m2!.start();

          expect(async.resolve(m2.handle('ping')), isTrue);
          expect(parInternalCount, 1);
          expect(parToken.isCancelled, isFalse);
          expect(m2.getState('p')!.isActive, isTrue);

          parGate.complete();
          async.flushMicrotasks();
          async.resolve(m2.settled);
          expect(parToken.isCancelled, isFalse);
          expect(m2.getState('done')!.isActive, isTrue);
        });
      },
    );

    test(
      'whenCancelled calling stop() exits cleanly bottom-up without duplicate onExit',
      () {
        fakeAsync((async) {
          final log = <String>[];
          late Machine<String, String> machine;

          final bpComposite = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'parent',
              exit: () => log.add('root:${machine.getState('root')!.isActive}'),
              children: [
                .composite(
                  id: 'parent',
                  initial: 'leaf',
                  exit: () =>
                      log.add('parent:${machine.getState('parent')!.isActive}'),
                  children: [
                    .composite(
                      id: 'leaf',
                      doActivity: (token) {
                        token.whenCancelled(() => machine.stop());
                        return Completer<void>().future;
                      },
                      exit: () =>
                          log.add('leaf:${machine.getState('leaf')!.isActive}'),
                      on: {'go': .to(target: 'other')},
                    ),
                    .composite(id: 'other'),
                  ],
                ),
              ],
            ),
          );

          final (m1, e1) = bpComposite.compile();
          expect(e1, isEmpty);
          machine = m1!;
          machine.start();
          async.resolve(machine.handle('go'));

          expect(machine.isRunning, isFalse);
          expect(log, ['leaf:true', 'parent:true', 'root:true']);

          // Same guarantee on ParallelState.
          final pLog = <String>[];
          late Machine<String, String> pMachine;
          final bpParallel = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              exit: () =>
                  pLog.add('root:${pMachine.getState('root')!.isActive}'),
              children: [
                .parallel(
                  id: 'p',
                  doActivity: (token) {
                    token.whenCancelled(() => pMachine.stop());
                    return Completer<void>().future;
                  },
                  exit: () => pLog.add('p:${pMachine.getState('p')!.isActive}'),
                  on: {'go': .to(target: 'other')},
                  children: [
                    .composite(
                      id: 'r1',
                      exit: () =>
                          pLog.add('r1:${pMachine.getState('r1')!.isActive}'),
                    ),
                    .composite(
                      id: 'r2',
                      exit: () =>
                          pLog.add('r2:${pMachine.getState('r2')!.isActive}'),
                    ),
                  ],
                ),
                .composite(id: 'other'),
              ],
            ),
          );

          final (m2, e2) = bpParallel.compile();
          expect(e2, isEmpty);
          pMachine = m2!;
          pMachine.start();
          async.resolve(pMachine.handle('go'));

          expect(pMachine.isRunning, isFalse);
          expect(pLog, ['r1:true', 'r2:true', 'p:true', 'root:true']);
        });
      },
    );

    test(
      'throwing observer.onAsyncError during async completion releases event lock',
      () {
        final caught = <Object>[];
        runZonedGuarded(() {
          fakeAsync((async) {
            final gate = Completer<void>();
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'busy',
                children: [
                  .composite(
                    id: 'busy',
                    doActivity: (_) => gate.future,
                    completion: [
                      .to(
                        target: 'done',
                        guard: () => throw StateError('completion boom'),
                      ),
                    ],
                    on: {'fallback': .to(target: 'done')},
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile(
              observer: _ThrowingAsyncErrorObserver(),
            );
            expect(errors, isEmpty);
            machine!.start();

            gate.complete();
            async.flushMicrotasks();

            expect(machine.isHandlingEvent, isFalse);
            async.resolve(machine.settled);
            expect(async.resolve(machine.handle('fallback')), isTrue);
            expect(machine.getState('done')!.isActive, isTrue);
          });
        }, (error, _) => caught.add(error));

        expect(caught, hasLength(1));
        expect(caught.single, isA<StateError>());
      },
    );

    test(
      'completion enqueued during startup or decode drains via event loop',
      () {
        fakeAsync((async) {
          final syncGate = Completer<void>.sync();
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'busy',
              children: [
                .composite(
                  id: 'busy',
                  doActivity: (_) => syncGate.future,
                  completion: [.to(target: 'done')],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile(
            observer: _CompleteOnStartedObserver(syncGate),
          );
          expect(errors, isEmpty);
          machine!.start();

          // Completer.sync() fired synchronously inside onMachineStarted,
          // after start()'s inline _drainCompletionQueue(); _runWithEventLock
          // must schedule _processEventLoop to drain _completionQueue.
          async.resolve(machine.settled);
          expect(machine.getState('done')!.isActive, isTrue);
        });
      },
    );

    test('whenCancelled still fires on state exit and stop() after doActivity '
        'throws sync or async', () {
      fakeAsync((async) {
        final observer = _AsyncErrorObserver();
        var exitCleanupRan = false;
        var stopCleanupRan = false;

        final bpExit = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                doActivity: (token) async {
                  token.whenCancelled(() => exitCleanupRan = true);
                  await Future<void>.delayed(Duration.zero);
                  throw StateError('async boom');
                },
                on: {'leave': .to(target: 'done')},
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m1, e1) = bpExit.compile(observer: observer);
        expect(e1, isEmpty);
        m1!.start();
        async.elapse(Duration.zero);
        expect(observer.errors, hasLength(1));
        expect(exitCleanupRan, isFalse);

        async.resolve(m1.handle('leave'));
        expect(exitCleanupRan, isTrue);

        final bpStop = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                doActivity: (token) {
                  token.whenCancelled(() => stopCleanupRan = true);
                  throw StateError('sync boom');
                },
              ),
            ],
          ),
        );
        final (m2, e2) = bpStop.compile(observer: observer);
        expect(e2, isEmpty);
        m2!.start();
        async.flushMicrotasks();
        expect(observer.errors, hasLength(2));
        expect(stopCleanupRan, isFalse);

        m2.stop();
        expect(stopCleanupRan, isTrue);
      });
    });

    test('throwing whenCancelled + rethrowing onAsyncError during Terminate '
        'completes full teardown, cancels sibling tokens/timers, calls '
        'onTerminated, and closes onSettled', () {
      fakeAsync((async) {
        var secondRootCleanup = false;
        var siblingTokenCancelled = false;
        var siblingTimerFired = false;
        var onTerminatedCalled = false;
        var settledClosed = false;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            doActivity: (token) {
              token.whenCancelled(() => throw StateError('root cb fail'));
              token.whenCancelled(() => secondRootCleanup = true);
              return Completer<void>().future;
            },
            children: [
              .parallel(
                id: 'p',
                doActivity: (token) {
                  token.whenCancelled(() => siblingTokenCancelled = true);
                  return Completer<void>().future;
                },
                after: [
                  .to(
                    duration: const Duration(seconds: 5),
                    action: () => siblingTimerFired = true,
                  ),
                ],
                children: [
                  .composite(
                    id: 'r1',
                    on: {'kill': .to(target: 'term')},
                  ),
                  .composite(id: 'r2'),
                ],
              ),
              .terminate(id: 'term'),
            ],
          ),
        );

        final (machine, errors) = bp.compile(
          observer: _ThrowingAsyncErrorObserver(),
          onTerminated: () => onTerminatedCalled = true,
        );
        expect(errors, isEmpty);

        machine!.onSettled.listen(null, onDone: () => settledClosed = true);
        machine.start();

        Object? handleError;
        machine.handle('kill').catchError((Object e) {
          handleError = e;
          return false;
        });
        async.flushMicrotasks();

        expect(handleError, isA<StateError>());
        expect(machine.isRunning, isFalse);
        expect(machine.isHandlingEvent, isFalse);
        expect(machine.getState('root')!.isActive, isFalse);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(secondRootCleanup, isTrue);
        expect(siblingTokenCancelled, isTrue);
        expect(onTerminatedCalled, isTrue);
        expect(settledClosed, isTrue);
        expect(async.pendingTimers, isEmpty);

        async.elapse(const Duration(seconds: 10));
        expect(siblingTimerFired, isFalse);
      });
    });

    test(
      'throwing observer.onAsyncError during transition exit still deactivates '
      'exiting state and clears joins',
      () {
        fakeAsync((async) {
          // 1. Composite state exit.
          final bpState = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'busy',
              children: [
                .composite(
                  id: 'busy',
                  doActivity: (token) {
                    token.whenCancelled(() => throw StateError('cancel boom'));
                    return Completer<void>().future;
                  },
                  on: {'leave': .to(target: 'done')},
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (m1, e1) = bpState.compile(
            observer: _ThrowingAsyncErrorObserver(),
          );
          expect(e1, isEmpty);
          m1!.start();

          Object? stateErr;
          m1.handle('leave').catchError((Object e) {
            stateErr = e;
            return false;
          });
          async.flushMicrotasks();

          expect(stateErr, isA<StateError>());
          expect(m1.getState('busy')!.isActive, isFalse);
          expect(m1.getState('done')!.isActive, isFalse);

          // 2. ParallelState exit with partial join arrival.
          var shouldThrow = true;
          final bpParallel = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              on: {'reenter': .to(target: 'p', kind: .local)},
              children: [
                .parallel(
                  id: 'p',
                  doActivity: (token) {
                    token.whenCancelled(() {
                      if (shouldThrow) {
                        throw StateError('parallel cancel boom');
                      }
                    });
                    return Completer<void>().future;
                  },
                  on: {'abort': .to(target: 'other')},
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 's11',
                      children: [
                        .composite(
                          id: 's11',
                          on: {'go1': .to(target: 's12')},
                        ),
                        .composite(
                          id: 's12',
                          completion: [.to(target: 'J')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 's21',
                      children: [
                        .composite(
                          id: 's21',
                          on: {'go2': .to(target: 's22')},
                        ),
                        .composite(
                          id: 's22',
                          completion: [.to(target: 'J')],
                        ),
                      ],
                    ),
                  ],
                ),
                .join(
                  id: 'J',
                  transitions: [.to(target: 'joined')],
                ),
                .composite(id: 'other'),
                .composite(id: 'joined'),
              ],
            ),
          );

          final (m2, e2) = bpParallel.compile(
            observer: _ThrowingAsyncErrorObserver(),
          );
          expect(e2, isEmpty);
          m2!.start();

          // Record non-final arrival s12 on J before aborting p.
          async.resolve(m2.handle('go1'));
          expect(m2.getState('s12')!.isActive, isFalse);

          Object? parallelErr;
          m2.handle('abort').catchError((Object e) {
            parallelErr = e;
            return false;
          });
          async.flushMicrotasks();

          expect(parallelErr, isA<StateError>());
          expect(m2.getState('p')!.isActive, isFalse);
          expect(m2.getState('other')!.isActive, isFalse);

          // Re-entering p and arriving only s22 must NOT fire J (stale s12
          // arrival must have been cleared by ParallelState._exit's finally).
          shouldThrow = false;
          async.resolve(m2.handle('reenter'));
          async.resolve(m2.handle('go2'));
          expect(m2.getState('joined')!.isActive, isFalse);
          expect(m2.getState('s11')!.isActive, isTrue);
        });
      },
    );
  });
}

final class _CompleteOnStartedObserver extends MachineObserver<String, String> {
  _CompleteOnStartedObserver(this.completer);
  final Completer<void> completer;

  @override
  void onMachineStarted(Machine<String, String> machine) {
    completer.complete();
  }
}

final class _ThrowingAsyncErrorObserver
    extends MachineObserver<String, String> {
  @override
  void onAsyncError(
    HsmState<String, String> state,
    Object error,
    StackTrace stackTrace,
  ) {
    throw StateError('observer boom: $error');
  }
}
