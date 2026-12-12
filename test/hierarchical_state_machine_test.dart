// Copyright 2022 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/src/machine.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

void main() {
  group('Machine', () {
    group('constructor', () {
      test('works normally', () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(id: 'root'),
        );
        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        expect(machine, isNotNull);
        expect(machine!.getState('root'), isNotNull);
        expect(machine.root.id, equals('root'));
      });

      test('generates stateChain for simple state', () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'aa',
            children: [
              .composite(
                id: 'a',
                children: [.composite(id: 'aa')],
              ),
              .composite(id: 'b'),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        expect(machine.stateString, 'State(root)/State(a)/State(aa)');
      });

      test('generates stateChain for complex state', () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'ab',
            children: [
              .parallel(
                id: 'a',
                children: [
                  .composite(id: 'aa'),
                  .parallel(
                    id: 'ab',
                    children: [
                      .composite(id: 'aba'),
                      .composite(id: 'abb'),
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
        expect(
          machine.stateString,
          'State(root)/ParallelState(a)/(State(aa),'
          'ParallelState(ab)/(State(aba),State(abb)))',
        );
      });
    });

    group('events', () {
      late MachineBlueprint<String, String> machineDef;
      late Machine<String, String> machine;

      test('handle queued events', () async {
        var t2 = false;
        machineDef = MachineBlueprint(
          root: .composite(
            id: 'root',
            on: {
              't1': .to(
                action: (e, d) {
                  machine.handle('t2', 'internal');
                },
              ),
              't2': .to(
                action: (e, d) {
                  t2 = true;
                },
              ),
            },
          ),
        );
        final (compiled, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        var settled = false;
        expect(machine.isHandlingEvent, isFalse);
        expect(await machine.handle('t1', 'from test'), isTrue);
        expect(machine.isHandlingEvent, isTrue);
        unawaited(machine.settled.then((_) => settled = true));
        expect(settled, isFalse);
        expect(t2, isFalse);
        await Future<void>.value();
        expect(t2, isTrue);
        expect(machine.isHandlingEvent, isFalse);
        expect(settled, isFalse);
        await Future<void>.value();
        expect(settled, isTrue);
      });

      test('reports missing events', () async {
        machineDef = MachineBlueprint(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [.composite(id: 'a')],
          ),
        );
        final (compiled, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();
        expect(await machine.handle('codefu', null), isFalse);
      });

      test('stop and handle guard', () async {
        machineDef = MachineBlueprint(root: .composite(id: 'root'));
        final (compiled, errors) = machineDef.compile();
        machine = compiled!;
        expect(await machine.handle('e1'), isFalse, reason: 'Not started');
        machine.start();
        expect(machine.isRunning, isTrue);
        machine.stop();
        expect(machine.isRunning, isFalse);
        expect(await machine.handle('e1'), isFalse, reason: 'Stopped');
      });

      test(
        'stop drains deferred events, clears runtime state, and refuses restart',
        () {
          fakeAsync((async) {
            var exitEventHandled = false;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                on: {
                  'fromExit': .to(action: (_, _) => exitEventHandled = true),
                },
                children: [
                  .composite(
                    id: 'a',
                    defer: {'deferred'},
                    exit: () {
                      unawaited(machine.handle('fromExit'));
                    },
                    on: {'toB': .to(target: 'b')},
                  ),
                  .composite(id: 'b'),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            final rootState = machine.getState('root') as State<String, String>;
            final aState = machine.getState('a') as State<String, String>;

            expect(async.resolve(machine.handle('deferred')), isTrue);
            expect(aState.deferredQueue, isNotEmpty);
            expect(rootState.history, equals(aState));

            var onSettledClosed = false;
            final settledEvents = <Machine<String, String>>[];
            final sub = machine.onSettled.listen(
              settledEvents.add,
              onDone: () => onSettledClosed = true,
            );
            addTearDown(sub.cancel);

            expect(machine.stop(), isTrue);
            expect(machine.stop(), isFalse);
            async.resolve(machine.settled);

            expect(exitEventHandled, isFalse);
            expect(machine.isRunning, isFalse);
            expect(rootState.isActive, isFalse);
            expect(rootState.active, isNull);
            expect(rootState.history, isNull);
            expect(aState.isActive, isFalse);
            expect(aState.deferredQueue, isEmpty);
            expect(settledEvents, [machine]);
            expect(onSettledClosed, isTrue);

            // A stopped machine cannot be restarted and settled resolves immediately.
            expect(machine.start(), isFalse);
            expect(machine.isRunning, isFalse);
            async.resolve(machine.settled);
          });
        },
      );

      test(
        'stop called inside an event handler drains queued events and settles',
        () {
          fakeAsync((async) {
            var t2Executed = false;
            late Future<bool> t2Future;
            late Future<void> settledFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    on: {
                      't1': .to(
                        action: (_, _) {
                          t2Future = machine.handle('t2');
                          settledFuture = machine.settled;
                          expect(machine.stop(), isTrue);
                        },
                      ),
                      't2': .to(action: (_, _) => t2Executed = true),
                    },
                  ),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('t1')), isTrue);
            expect(async.resolve(t2Future), isFalse);
            async.resolve(settledFuture);
            async.resolve(machine.settled);

            expect(t2Executed, isFalse);
            expect(machine.isRunning, isFalse);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.start(), isFalse);
          });
        },
      );

      test(
        'reading settled right after stop inside an action or onMachineStopped does not throw',
        () {
          fakeAsync((async) {
            Future<void>? settledFromAction;
            Future<void>? settledFromStopped;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                on: {
                  'halt': .to(
                    action: (_, _) {
                      expect(machine.stop(), isTrue);
                      settledFromAction = machine.settled;
                    },
                  ),
                },
              ),
            );
            final (compiled, errors) = machineDef.compile(
              observer: _StopSettledObserver(
                onStopped: (m) => settledFromStopped = m.settled,
              ),
            );
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('halt')), isTrue);
            async.resolve(settledFromAction!);
            async.resolve(settledFromStopped!);
            async.resolve(machine.settled);
            expect(machine.isRunning, isFalse);
            expect(machine.isHandlingEvent, isFalse);
          });
        },
      );

      test(
        'stop called inside composite entry callback skips initial child and settles',
        () {
          fakeAsync((async) {
            final log = <String>[];
            late Future<void> settledFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    initial: 's1_a',
                    entry: () {
                      log.add('s1:enter');
                      settledFuture = machine.settled;
                      expect(machine.stop(), isTrue);
                    },
                    exit: () => log.add('s1:exit'),
                    children: [
                      .composite(
                        id: 's1_a',
                        entry: () => log.add('s1_a:enter'),
                      ),
                    ],
                  ),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            expect(machine.start(), isTrue);

            async.resolve(settledFuture);
            async.resolve(machine.settled);

            expect(machine.isRunning, isFalse);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('s1')!.isActive, isFalse);
            expect(machine.getState('s1_a')!.isActive, isFalse);
            expect(log, ['s1:enter', 's1:exit']);
            expect(machine.start(), isFalse);
          });
        },
      );

      test(
        'stop called inside root entry during start skips initial child, onMachineStarted, and closes onSettled',
        () {
          fakeAsync((async) {
            final log = <String>[];
            final observerEvents = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                entry: () {
                  log.add('root:enter');
                  expect(machine.stop(), isTrue);
                },
                exit: () => log.add('root:exit'),
                children: [
                  .composite(
                    id: 's1',
                    entry: () => log.add('s1:enter'),
                    exit: () => log.add('s1:exit'),
                  ),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile(
              observer: _LifecycleRecorder(observerEvents),
            );
            expect(errors, isEmpty);
            machine = compiled!;

            var settledCount = 0;
            final done = Completer<void>();
            machine.onSettled.listen(
              (_) => settledCount++,
              onDone: done.complete,
            );

            expect(machine.start(), isTrue);
            async.resolve(done.future);

            expect(settledCount, 1);
            expect(machine.isRunning, isFalse);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('s1')!.isActive, isFalse);
            expect(log, ['root:enter', 'root:exit']);
            expect(observerEvents, [
              'starting',
              'enter:root',
              'exit:root',
              'stopped',
            ]);
            expect(observerEvents, isNot(contains('started')));
            expect(machine.start(), isFalse);
          });
        },
      );

      test(
        'stop called inside transition action skips target entry and leaves all states inactive',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                exit: () => log.add('root:exit'),
                children: [
                  .composite(
                    id: 'a',
                    exit: () => log.add('a:exit'),
                    on: {
                      'go': .to(
                        target: 'b',
                        action: (_, _) {
                          log.add('go:action');
                          expect(machine.stop(), isTrue);
                        },
                      ),
                    },
                  ),
                  .composite(
                    id: 'b',
                    initial: 'b1',
                    entry: () => log.add('b:enter'),
                    children: [
                      .composite(id: 'b1', entry: () => log.add('b1:enter')),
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
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.getState('b')!.isActive, isFalse);
            expect(machine.getState('b1')!.isActive, isFalse);
            expect(log, ['a:exit', 'go:action', 'root:exit']);
          });
        },
      );

      test(
        'stop called inside state exit callback skips transition action, target entry, and duplicate ancestor exits',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                exit: () => log.add('root:exit'),
                children: [
                  .composite(
                    id: 'a',
                    initial: 'aa',
                    exit: () => log.add('a:exit'),
                    children: [
                      .composite(
                        id: 'aa',
                        exit: () {
                          log.add('aa:exit');
                          expect(machine.stop(), isTrue);
                        },
                        on: {
                          'go': .to(
                            target: 'b',
                            action: (_, _) => log.add('go:action'),
                          ),
                        },
                      ),
                    ],
                  ),
                  .composite(id: 'b', entry: () => log.add('b:enter')),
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
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.getState('aa')!.isActive, isFalse);
            expect(machine.getState('b')!.isActive, isFalse);
            expect(log, ['aa:exit', 'a:exit', 'root:exit']);
          });
        },
      );

      test(
        'stop called inside state exit suppresses deferred event replay',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                on: {
                  'deferred': .to(action: (_, _) => log.add('root:deferred')),
                },
                children: [
                  .composite(
                    id: 'a',
                    defer: {'deferred'},
                    exit: () {
                      log.add('a:exit');
                      expect(machine.stop(), isTrue);
                    },
                    on: {'go': .to(target: 'b')},
                  ),
                  .composite(
                    id: 'b',
                    on: {
                      'deferred': .to(action: (_, _) => log.add('b:deferred')),
                    },
                  ),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('deferred')), isTrue);
            expect(async.resolve(machine.handle('go')), isTrue);
            async.resolve(machine.settled);

            expect(machine.isRunning, isFalse);
            expect(log, ['a:exit']);
          });
        },
      );

      test(
        'stop called inside event guard skips state deferral on the same state',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    defer: {'go'},
                    on: {
                      'go': .to(
                        target: 'b',
                        guard: (_, _) {
                          log.add('a:guard');
                          expect(machine.stop(), isTrue);
                          return false;
                        },
                      ),
                    },
                  ),
                  .composite(id: 'b'),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('go')), isFalse);
            async.resolve(machine.settled);

            expect(machine.isRunning, isFalse);
            expect(log, ['a:guard']);
          });
        },
      );

      test(
        'calling stop() inside MachineObserver onStateEnter or onStateExit fails pre-stop assert with caller stack trace',
        () async {
          late Machine<String, String> enterMachine;
          final enterObserver = _BadStopObserver(
            stopOnEnterId: 'a',
            onStop: () => enterMachine.stop(),
          );
          final enterBlueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'a',
              children: [.composite(id: 'a')],
            ),
          );
          final (compiledEnter, enterErrors) = enterBlueprint.compile(
            observer: enterObserver,
          );
          expect(enterErrors, isEmpty);
          enterMachine = compiledEnter!;

          StackTrace? enterTrace;
          try {
            enterMachine.start();
            fail('expected AssertionError');
          } on AssertionError catch (error, stackTrace) {
            expect(error.message, contains('MachineObserver'));
            enterTrace = stackTrace;
          }
          expect('$enterTrace', contains('_BadStopObserver.onStateEnter'));

          late Machine<String, String> exitMachine;
          final exitObserver = _BadStopObserver(
            stopOnExitId: 'a',
            onStop: () => exitMachine.stop(),
          );
          final exitBlueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'a',
              children: [
                .composite(
                  id: 'a',
                  on: {'go': .to(target: 'b')},
                ),
                .composite(id: 'b'),
              ],
            ),
          );
          final (compiledExit, exitErrors) = exitBlueprint.compile(
            observer: exitObserver,
          );
          expect(exitErrors, isEmpty);
          exitMachine = compiledExit!;
          exitMachine.start();

          StackTrace? exitTrace;
          try {
            await exitMachine.handle('go');
            fail('expected AssertionError');
          } on AssertionError catch (error, stackTrace) {
            expect(error.message, contains('MachineObserver'));
            exitTrace = stackTrace;
          }
          expect('$exitTrace', contains('_BadStopObserver.onStateExit'));
        },
      );

      test(
        'stop called inside event guard skips transition and parent bubbling',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                on: {
                  'go': .to(
                    target: 'b',
                    action: (_, _) => log.add('root:action'),
                  ),
                },
                children: [
                  .composite(
                    id: 'a',
                    on: {
                      'go': .to(
                        target: 'b',
                        guard: (_, _) {
                          log.add('a:guard');
                          expect(machine.stop(), isTrue);
                          return false;
                        },
                        action: (_, _) => log.add('a:action'),
                      ),
                    },
                  ),
                  .composite(id: 'b', entry: () => log.add('b:enter')),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('go')), isFalse);
            async.resolve(machine.settled);

            expect(machine.isRunning, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.getState('b')!.isActive, isFalse);
            expect(log, ['a:guard']);
          });
        },
      );

      test(
        'stop called inside choice guard skips remaining options and default transition',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    on: {'go': .to(target: 'decide')},
                  ),
                  .choice(
                    id: 'decide',
                    options: [
                      .to(
                        target: 'b',
                        guard: (_, _) {
                          log.add('choice:guard');
                          expect(machine.stop(), isTrue);
                          return false;
                        },
                        action: (_, _) => log.add('choice:action'),
                      ),
                    ],
                    defaultTransition: .to(
                      target: 'c',
                      action: (_, _) => log.add('choice:default'),
                    ),
                  ),
                  .composite(id: 'b', entry: () => log.add('b:enter')),
                  .composite(id: 'c', entry: () => log.add('c:enter')),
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
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.getState('b')!.isActive, isFalse);
            expect(machine.getState('c')!.isActive, isFalse);
            expect(log, ['choice:guard']);
          });
        },
      );

      test(
        'stop called inside completion guard skips completion transition',
        () {
          fakeAsync((async) {
            final log = <String>[];
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    initial: 'a1',
                    completion: [
                      .to(
                        target: 'b',
                        guard: () {
                          log.add('completion:guard');
                          expect(machine.stop(), isTrue);
                          return true;
                        },
                        action: () => log.add('completion:action'),
                      ),
                    ],
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'done': .to(target: 'a_done')},
                      ),
                      .finish(id: 'a_done'),
                    ],
                  ),
                  .composite(id: 'b', entry: () => log.add('b:enter')),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('done')), isTrue);
            async.resolve(machine.settled);

            expect(machine.isRunning, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('a')!.isActive, isFalse);
            expect(machine.getState('a_done')!.isActive, isFalse);
            expect(machine.getState('b')!.isActive, isFalse);
            expect(log, ['completion:guard']);
          });
        },
      );

      test('stop drains queued follow-up events and settles', () {
        fakeAsync((async) {
          var t2Executed = false;
          late Future<bool> t2Future;
          machineDef = MachineBlueprint(
            root: .composite(
              id: 'root',
              on: {
                't1': .to(
                  action: (_, _) {
                    t2Future = machine.handle('t2');
                  },
                ),
                't2': .to(action: (_, _) => t2Executed = true),
              },
            ),
          );
          final (compiled, errors) = machineDef.compile();
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          final t1Future = machine.handle('t1');
          expect(machine.isHandlingEvent, isTrue);
          final settledFuture = machine.settled;

          expect(machine.stop(), isTrue);
          expect(async.resolve(t1Future), isTrue);
          expect(async.resolve(t2Future), isFalse);
          async.resolve(settledFuture);

          expect(t2Executed, isFalse);
          expect(machine.isHandlingEvent, isFalse);
        });
      });

      test('onSettled accessed lazily after stop closes immediately', () {
        fakeAsync((async) {
          machineDef = MachineBlueprint(root: .composite(id: 'root'));
          final (compiled, errors) = machineDef.compile();
          expect(errors, isEmpty);
          machine = compiled!..start();

          expect(machine.stop(), isTrue);
          expect(async.resolve(machine.onSettled.isEmpty), isTrue);
        });
      });

      test(
        'stop notifies observer before closing onSettled and when onExit throws',
        () {
          fakeAsync((async) {
            final settledFromObserver = <Machine<String, String>>[];
            var observerCalled = false;
            final observerStreamClosed = Completer<void>();

            final observer = _StopHookObserver<String, String>((m) {
              observerCalled = true;
              m.onSettled.listen(
                settledFromObserver.add,
                onDone: observerStreamClosed.complete,
              );
            });

            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [.composite(id: 'a')],
              ),
            );
            final (compiled, errors) = machineDef.compile(observer: observer);
            expect(errors, isEmpty);
            machine = compiled!..start();

            // Initialize _settling before stop() so _notifySettled() emits/closes it.
            machine.onSettled.listen(null);
            expect(machine.stop(), isTrue);
            async.resolve(observerStreamClosed.future);

            expect(observerCalled, isTrue);
            expect(settledFromObserver, [machine]);
            expect(observerStreamClosed.isCompleted, isTrue);

            // Throwing onExit must still notify observer, clear state, and close onSettled.
            var stopNotifiedOnThrow = false;
            final settledClosedOnThrow = Completer<void>();
            final throwingDef = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    exit: () => throw StateError('exit boom'),
                  ),
                ],
              ),
            );
            final (throwingCompiled, throwingErrors) = throwingDef.compile(
              observer: _StopHookObserver<String, String>((_) {
                stopNotifiedOnThrow = true;
              }),
            );
            expect(throwingErrors, isEmpty);
            final throwingMachine = throwingCompiled!..start();
            throwingMachine.onSettled.listen(
              null,
              onDone: settledClosedOnThrow.complete,
            );

            expect(throwingMachine.stop, throwsStateError);
            async.resolve(settledClosedOnThrow.future);

            expect(stopNotifiedOnThrow, isTrue);
            expect(settledClosedOnThrow.isCompleted, isTrue);
            expect(throwingMachine.isRunning, isFalse);
            expect(throwingMachine.root.isActive, isFalse);
            expect(throwingMachine.getState('a')!.isActive, isFalse);
          });
        },
      );

      test(
        'start queues re-entrant events from entry until initial entry completes',
        () {
          fakeAsync((async) {
            final log = <String>[];
            late Future<bool> goFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    initial: 's1_a',
                    entry: () {
                      log.add('s1:enter');
                      goFuture = machine.handle('go');
                    },
                    exit: () => log.add('s1:exit'),
                    on: {
                      'go': .to(
                        target: 's2',
                        action: (_, _) => log.add('s1:go'),
                      ),
                    },
                    children: [
                      .composite(
                        id: 's1_a',
                        entry: () => log.add('s1_a:enter'),
                        exit: () => log.add('s1_a:exit'),
                      ),
                    ],
                  ),
                  .composite(id: 's2', entry: () => log.add('s2:enter')),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();
            async.resolve(machine.settled);

            expect(async.resolve(goFuture), isTrue);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.getState('s2')!.isActive, isTrue);
            expect(machine.getState('s1')!.isActive, isFalse);
            expect(machine.getState('s1_a')!.isActive, isFalse);
            expect(log, [
              's1:enter',
              's1_a:enter',
              's1_a:exit',
              's1:exit',
              's1:go',
              's2:enter',
            ]);
          });
        },
      );

      test(
        'start queues re-entrant events from initialAction until initial entry completes',
        () {
          fakeAsync((async) {
            final log = <String>[];
            late Future<bool> goFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                initialAction: () {
                  log.add('root:init');
                  goFuture = machine.handle('go');
                },
                children: [
                  .composite(
                    id: 's1',
                    entry: () => log.add('s1:enter'),
                    exit: () => log.add('s1:exit'),
                    on: {
                      'go': .to(
                        target: 's2',
                        action: (_, _) => log.add('s1:go'),
                      ),
                    },
                  ),
                  .composite(id: 's2', entry: () => log.add('s2:enter')),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();
            async.resolve(machine.settled);

            expect(async.resolve(goFuture), isTrue);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.getState('s2')!.isActive, isTrue);
            expect(machine.getState('s1')!.isActive, isFalse);
            expect(log, [
              'root:init',
              's1:enter',
              's1:exit',
              's1:go',
              's2:enter',
            ]);
          });
        },
      );

      test(
        'start queues multiple re-entrant events from nested entries in FIFO order',
        () {
          fakeAsync((async) {
            final log = <String>[];
            late Future<bool> e1Future;
            late Future<bool> e2Future;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    initial: 's1_a',
                    entry: () {
                      log.add('s1:enter');
                      e1Future = machine.handle('e1');
                    },
                    exit: () => log.add('s1:exit'),
                    on: {
                      'e1': .to(
                        target: 's2',
                        action: (_, _) => log.add('s1:e1'),
                      ),
                    },
                    children: [
                      .composite(
                        id: 's1_a',
                        entry: () {
                          log.add('s1_a:enter');
                          e2Future = machine.handle('e2');
                        },
                        exit: () => log.add('s1_a:exit'),
                      ),
                    ],
                  ),
                  .composite(
                    id: 's2',
                    entry: () => log.add('s2:enter'),
                    exit: () => log.add('s2:exit'),
                    on: {
                      'e2': .to(
                        target: 's3',
                        action: (_, _) => log.add('s2:e2'),
                      ),
                    },
                  ),
                  .composite(id: 's3', entry: () => log.add('s3:enter')),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();
            async.resolve(machine.settled);

            expect(async.resolve(e1Future), isTrue);
            expect(async.resolve(e2Future), isTrue);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.getState('s3')!.isActive, isTrue);
            expect(log, [
              's1:enter',
              's1_a:enter',
              's1_a:exit',
              's1:exit',
              's1:e1',
              's2:enter',
              's2:exit',
              's2:e2',
              's3:enter',
            ]);
          });
        },
      );

      test(
        'start halts machine, releases event lock, and drains queued events when entry throws',
        () {
          fakeAsync((async) {
            late Future<bool> goFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                entry: () {
                  goFuture = machine.handle('go');
                },
                on: {'go': .to(target: 's2')},
                children: [
                  .composite(
                    id: 's1',
                    entry: () => throw StateError('entry failed'),
                  ),
                  .composite(id: 's2'),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;

            var settledCount = 0;
            final done = Completer<void>();
            machine.onSettled.listen(
              (_) => settledCount++,
              onDone: done.complete,
            );

            expect(() => machine.start(), throwsStateError);
            async.resolve(done.future);

            expect(settledCount, 1);
            expect(machine.isRunning, isFalse);
            expect(machine.isHandlingEvent, isFalse);
            expect(machine.root.isActive, isFalse);
            expect(machine.getState('s1')!.isActive, isFalse);
            expect(async.resolve(goFuture), isFalse);
            expect(async.resolve(machine.handle('go')), isFalse);
            expect(machine.start(), isFalse);
          });
        },
      );

      test(
        'settled waits for active event and follow-up events queued by its action',
        () {
          fakeAsync((async) {
            final order = <String>[];
            late Future<void> settledFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                on: {
                  'e1': .to(
                    action: (_, _) {
                      settledFuture = machine.settled.then(
                        (_) => order.add('settled'),
                      );
                      unawaited(machine.handle('e2'));
                    },
                  ),
                  'e2': .to(action: (_, _) => order.add('e2')),
                },
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(async.resolve(machine.handle('e1')), isTrue);
            async.resolve(settledFuture);
            expect(order, ['e2', 'settled']);
          });
        },
      );

      test(
        'settled grabbed during start completes promptly without queued events',
        () {
          fakeAsync((async) {
            late Future<void> settledFuture;
            var entered = false;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    entry: () {
                      expect(machine.isHandlingEvent, isTrue);
                      settledFuture = machine.settled;
                      entered = true;
                    },
                  ),
                ],
              ),
            );
            final (compiled, errors) = machineDef.compile();
            expect(errors, isEmpty);
            machine = compiled!;
            machine.start();

            expect(entered, isTrue);
            expect(machine.isHandlingEvent, isFalse);
            async.resolve(settledFuture);
          });
        },
      );

      test(
        'settled grabbed during start waits for follow-up events queued by later entry',
        () {
          fakeAsync((async) {
            final order = <String>[];
            late Future<void> settledFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    initial: 's1_a',
                    entry: () {
                      order.add('s1:enter');
                      settledFuture = machine.settled.then(
                        (_) => order.add('settled'),
                      );
                    },
                    on: {
                      'go1': .to(
                        action: (_, _) {
                          order.add('go1');
                          unawaited(machine.handle('go2'));
                        },
                      ),
                      'go2': .to(action: (_, _) => order.add('go2')),
                    },
                    children: [
                      .composite(
                        id: 's1_a',
                        entry: () {
                          order.add('s1_a:enter');
                          unawaited(machine.handle('go1'));
                        },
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

            async.resolve(settledFuture);
            expect(order, ['s1:enter', 's1_a:enter', 'go1', 'go2', 'settled']);
          });
        },
      );

      test(
        'throwing observer.onEventHandling completes error and does not wedge event loop',
        () {
          fakeAsync((async) {
            final observer = _ThrowingObserver()..throwOnHandling = true;
            machineDef = MachineBlueprint(
              root: .composite(id: 'root', on: {'ping': .to()}),
            );
            final (compiled, errors) = machineDef.compile(observer: observer);
            expect(errors, isEmpty);
            machine = compiled!..start();

            expect(
              () => async.resolve(machine.handle('ping')),
              throwsA(
                isA<StateError>().having(
                  (e) => e.message,
                  'message',
                  'onEventHandling boom',
                ),
              ),
            );
            async.resolve(machine.settled);
            expect(machine.isHandlingEvent, isFalse);

            observer.throwOnHandling = false;
            expect(async.resolve(machine.handle('ping')), isTrue);
            expect(machine.isHandlingEvent, isFalse);
          });
        },
      );

      test(
        'throwing observer.onEventError completes handle error and does not wedge event loop',
        () {
          fakeAsync((async) {
            final observer = _ThrowingObserver()..throwOnError = true;
            late Future<bool> queuedFuture;
            machineDef = MachineBlueprint(
              root: .composite(
                id: 'root',
                on: {
                  'boom': .to(
                    action: (_, _) {
                      queuedFuture = machine.handle('ping');
                      throw StateError('action boom');
                    },
                  ),
                  'ping': .to(),
                },
              ),
            );
            final (compiled, errors) = machineDef.compile(observer: observer);
            expect(errors, isEmpty);
            machine = compiled!..start();

            final zoneErrors = <Object>[];
            final boomError = Completer<Object>();
            runZonedGuarded(() {
              unawaited(
                machine
                    .handle('boom')
                    .then<void>(
                      (_) {},
                      onError: (Object error) => boomError.complete(error),
                    ),
              );
            }, (error, _) => zoneErrors.add(error));

            expect(
              async.resolve(boomError.future),
              isA<StateError>().having(
                (e) => e.message,
                'message',
                'action boom',
              ),
            );
            expect(async.resolve(queuedFuture), isFalse);
            async.resolve(machine.settled);
            expect(machine.isHandlingEvent, isFalse);
            expect(
              zoneErrors,
              contains(
                isA<StateError>().having(
                  (e) => e.message,
                  'message',
                  'onEventError boom',
                ),
              ),
            );

            observer.throwOnError = false;
            expect(async.resolve(machine.handle('ping')), isTrue);
            expect(machine.isHandlingEvent, isFalse);
          });
        },
      );

      test('error handling in event loop', () async {
        machineDef = MachineBlueprint(
          root: .composite(
            id: 'root',
            on: {'error': .to(action: (e, d) => throw Exception('test error'))},
          ),
        );
        final (compiled, errors) = machineDef.compile();
        machine = compiled!;
        machine.start();
        expect(machine.handle('error'), throwsA(isA<Exception>()));
      });
    });
  });

  test('typed machine', () {
    final machineDef = MachineBlueprint<TestStates, TestEvents>(
      name: 'typed',
      root: .composite(
        id: TestStates.a,
        initial: TestStates.ab,
        children: [
          .composite(id: TestStates.aa),
          .composite(id: TestStates.ab),
          .composite(id: TestStates.b),
        ],
      ),
    );
    final (machine, errors) = machineDef.compile();
    expect(errors, isEmpty);
    machine!.start();
    expect(machine.getState(TestStates.ab)!.isActive, isTrue);
  });

  group('State', () {
    late Machine<String, Object?> machine;

    test('isRoot', () {
      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          children: [.composite(id: 'a')],
        ),
      );
      final (compiled, _) = machineDef.compile();
      machine = compiled!;
      expect(machine.root.isActive, isFalse); // Not started
      machine.start();
      expect(machine.root.isActive, isTrue);
    });

    test('can be nested', () {
      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          children: [.composite(id: 'a')],
        ),
      );
      final (compiled, _) = machineDef.compile();
      machine = compiled!;
      expect(machine.getState('a'), isNotNull);
      expect(machine.getState('a')!.parent?.id, equals('root'));
    });

    test('path generation', () {
      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          children: [.composite(id: 'a')],
        ),
      );
      final (compiled, _) = machineDef.compile();
      machine = compiled!;
      final a = machine.getState('a')!;
      expect(a.path.map((s) => s.id), ['root', 'a']);
    });

    test('report ancestry traits', () {
      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          children: [
            .composite(
              id: 'a',
              children: [.composite(id: 'a.b')],
            ),
          ],
        ),
      );
      final (compiled, _) = machineDef.compile();
      machine = compiled!;
      final a = machine.getState('a') as BaseState;
      final b = machine.getState('a.b') as BaseState;

      expect(b.isDescendantOf(a), isTrue);
      expect(a.isDescendantOf(b), isFalse);
      expect(a.isAncestorOf(b), isTrue);
      expect(b.isAncestorOf(a), isFalse);
      expect(a.hasLineage(b) && b.hasLineage(a), isTrue);
    });

    test('returns LCA of common states', () {
      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          children: [
            .composite(
              id: 'a',
              children: [
                .composite(
                  id: 'a.b',
                  children: [
                    .composite(
                      id: 'a.b.c',
                      children: [.composite(id: 'a.b.c.d')],
                    ),
                    .composite(id: 'a.b.cc'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (compiled, _) = machineDef.compile();
      machine = compiled!;
      final b = machine.getState('a.b') as BaseState;
      final cc = machine.getState('a.b.cc') as BaseState;
      final d = machine.getState('a.b.c.d') as BaseState;

      expect(lowestCommonAncestor(d, cc), b);
      expect(lowestCommonAncestor(cc, b), machine.getState('a'));
    });

    test('can add handlers with different data types', () async {
      final event1 = 'event-1';
      final event2 = 'event-2';
      final data1 = 'data-1';
      final data2 = 3;
      var event1ActionExecuted = false;
      var event2ActionExecuted = false;

      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          initial: 'a',
          on: {
            event1: TransitionBlueprint<String, Object?>(
              target: 'a',
              guard: (event, data) => data == data1,
              action: (event, data) {
                event1ActionExecuted = true;
                expect(data, isA<String>());
              },
            ),
          },
          children: [
            .composite(
              id: 'a',
              on: {
                event2: TransitionBlueprint<String, Object?>(
                  target: 'root',
                  kind: .external,
                  guard: (event, data) => data == data2,
                  action: (event, data) {
                    event2ActionExecuted = true;
                    expect(data, isA<int>());
                  },
                ),
              },
            ),
          ],
        ),
      );
      final (compiled, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine = compiled!;
      machine.start();

      // Guards reject mismatched payloads.
      expect(await machine.handle(event1, 'wrong'), isFalse);
      expect(event1ActionExecuted, isFalse);
      expect(await machine.handle(event2, 999), isFalse);
      expect(event2ActionExecuted, isFalse);

      // Guards accept valid payloads and run their actions.
      expect(await machine.handle(event1, data1), isTrue);
      expect(event1ActionExecuted, isTrue);
      expect(await machine.handle(event2, data2), isTrue);
      expect(event2ActionExecuted, isTrue);
      expect(machine.getState('a')!.isActive, isTrue);
    });
  });

  group('Transitions', () {
    late List<String> records;

    void record(String msg) => records.add(msg);

    test('root initial state taken when starting', () {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          entry: () => record('root:enter'),
          initial: 'aa',
          children: [
            .composite(
              id: 'a',
              entry: () => record('a:enter'),
              children: [.composite(id: 'aa', entry: () => record('aa:enter'))],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      expect(records, ['root:enter', 'a:enter', 'aa:enter']);
    });

    test('simple sibling transition', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          entry: () => record('root:enter'),
          initial: 'aa',
          children: [
            .composite(
              id: 'a',
              entry: () => record('a:enter'),
              children: [
                .composite(
                  id: 'aa',
                  entry: () => record('aa:enter'),
                  exit: () => record('aa:exit'),
                  on: {
                    't1': .to(
                      target: 'ab',
                      action: (e, d) => record('aa:$e'),
                      kind: TransitionKind.external,
                    ),
                  },
                ),
                .composite(id: 'ab', entry: () => record('ab:enter')),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear(); // Clear initial entry records
      await machine.handle('t1');
      expect(records, ['aa:exit', 'aa:t1', 'ab:enter']);
    });

    test('parallel children all entered', () {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          entry: () => record('root:enter'),
          initial: 'b',
          children: [
            .parallel(
              id: 'b',
              entry: () => record('b:enter'),
              children: [
                .composite(
                  id: 'ba',
                  entry: () => record('ba:enter'),
                  initial: 'baa',
                  children: [
                    .composite(id: 'baa', entry: () => record('baa:enter')),
                  ],
                ),
                .composite(
                  id: 'bb',
                  entry: () => record('bb:enter'),
                  initial: 'bba',
                  children: [
                    .composite(id: 'bba', entry: () => record('bba:enter')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      // The order depends on children order and initial state transitions.
      expect(records, [
        'root:enter',
        'b:enter',
        'ba:enter',
        'baa:enter',
        'bb:enter',
        'bba:enter',
      ]);
    });

    test('parallel children all exited', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'b',
          on: {'t1': .to(target: 'a')},
          children: [
            .composite(id: 'a', entry: () => record('a:enter')),
            .parallel(
              id: 'b',
              exit: () => record('b:exit'),
              children: [
                .composite(
                  id: 'ba',
                  exit: () => record('ba:exit'),
                  initial: 'baa',
                  children: [
                    .composite(id: 'baa', exit: () => record('baa:exit')),
                  ],
                ),
                .composite(
                  id: 'bb',
                  exit: () => record('bb:exit'),
                  initial: 'bba',
                  children: [
                    .composite(id: 'bba', exit: () => record('bba:exit')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      await machine.handle('t1');
      expect(records, [
        'baa:exit',
        'ba:exit',
        'bba:exit',
        'bb:exit',
        'b:exit',
        'a:enter',
      ]);
    });

    test('parallel children delivered events', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'b',
          children: [
            .parallel(
              id: 'b',
              children: [
                .composite(
                  id: 'ba',
                  initial: 'baa',
                  children: [.composite(id: 'baa')],
                  on: {
                    't1': .to(
                      guard: (e, d) {
                        records.add('ba:g:$e');
                        return false;
                      },
                    ),
                  },
                ),
                .composite(
                  id: 'bb',
                  initial: 'bba',
                  children: [.composite(id: 'bba')],
                  on: {
                    't1': .to(
                      guard: (e, d) {
                        records.add('bb:g:$e');
                        return false;
                      },
                    ),
                  },
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      await machine.handle('t1');
      await machine.handle('t1');
      expect(
        records,
        unorderedEquals(['bb:g:t1', 'ba:g:t1', 'bb:g:t1', 'ba:g:t1']),
      );
    });

    test('local transition to ancestor', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'aaa',
          children: [
            .composite(
              id: 'a',
              entry: () => record('a:enter'),
              children: [
                .composite(
                  id: 'aa',
                  entry: () => record('aa:enter'),
                  children: [
                    .composite(
                      id: 'aaa',
                      on: {
                        't1': .to(
                          target: 'a',
                          action: (e, d) => record('aaa:$e'),
                          kind: TransitionKind.local,
                        ),
                      },
                      exit: () => record('aaa:exit'),
                    ),
                  ],
                  exit: () => record('aa:exit'),
                ),
              ],
              exit: () => record('a:exit'),
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      expect(await machine.handle('t1', null), isTrue);
      expect(records, ['aaa:exit', 'aa:exit', 'aaa:t1']);
    });

    test('local transition to descendant', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              on: {
                't1': .to(
                  target: 'aaa',
                  action: (e, d) => record('a:$e'),
                  kind: TransitionKind.local,
                ),
              },
              children: [
                .composite(
                  id: 'aa',
                  entry: () => record('aa:enter'),
                  children: [
                    .composite(id: 'aaa', entry: () => record('aaa:enter')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      expect(await machine.handle('t1', null), isTrue);
      expect(records, ['a:t1', 'aa:enter', 'aaa:enter']);
    });

    test('external transition to ancestor', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'aaa',
          children: [
            .composite(
              id: 'aa',
              entry: () => record('aa:enter'),
              exit: () => record('aa:exit'),
              children: [
                .composite(
                  id: 'aaa',
                  on: {
                    't1': .to(
                      target: 'aa',
                      action: (e, d) => record('aaa:$e'),
                      kind: TransitionKind.external,
                    ),
                  },
                  exit: () => record('aaa:exit'),
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      expect(await machine.handle('t1', null), isTrue);
      expect(records, ['aaa:exit', 'aa:exit', 'aaa:t1', 'aa:enter']);
    });

    test('external transition to descendant', () async {
      records = [];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              entry: () => record('a:enter'),
              exit: () => record('a:exit'),
              on: {
                't1': .to(
                  target: 'aaa',
                  action: (e, d) => record('a:$e'),
                  kind: TransitionKind.external,
                ),
              },
              children: [
                .composite(
                  id: 'aa',
                  entry: () => record('aa:enter'),
                  children: [
                    .composite(id: 'aaa', entry: () => record('aaa:enter')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile();
      machine!.start();
      records.clear();
      expect(await machine.handle('t1', null), isTrue);
      expect(records, ['a:exit', 'a:t1', 'a:enter', 'aa:enter', 'aaa:enter']);
    });

    test(
      'external transition from root to child exits active subtree and root',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            entry: () => log.add('enter:root'),
            exit: () => log.add('exit:root'),
            on: {
              'go': .to(
                target: 'b',
                kind: .external,
                action: (_, _) => log.add('action'),
              ),
            },
            children: [
              .composite(
                id: 'a',
                entry: () => log.add('enter:a'),
                exit: () => log.add('exit:a'),
              ),
              .composite(
                id: 'b',
                entry: () => log.add('enter:b'),
                exit: () => log.add('exit:b'),
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        log.clear();

        expect(await machine.handle('go'), isTrue);
        expect(machine.getState('a')!.isActive, isFalse);
        expect(machine.getState('b')!.isActive, isTrue);
        expect(machine.getState('root')!.isActive, isTrue);
        expect(machine.stateString, 'State(root)/State(b)');
        expect(log, ['exit:a', 'exit:root', 'action', 'enter:root', 'enter:b']);
      },
    );

    test(
      'external self-transition on root exits active subtree and root before re-entering',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            entry: () => log.add('enter:root'),
            exit: () => log.add('exit:root'),
            on: {
              'reset': .to(
                target: 'root',
                kind: .external,
                action: (_, _) => log.add('action'),
              ),
            },
            children: [
              .composite(
                id: 'a',
                entry: () => log.add('enter:a'),
                exit: () => log.add('exit:a'),
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        log.clear();

        expect(await machine.handle('reset'), isTrue);
        expect(machine.getState('root')!.isActive, isTrue);
        expect(machine.getState('a')!.isActive, isTrue);
        expect(machine.stateString, 'State(root)/State(a)');
        expect(log, ['exit:a', 'exit:root', 'action', 'enter:root', 'enter:a']);
      },
    );

    test(
      'external transition from child to root exits active subtree and root',
      () async {
        final log = <String>[];
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            entry: () => log.add('enter:root'),
            exit: () => log.add('exit:root'),
            children: [
              .composite(
                id: 'a',
                entry: () => log.add('enter:a'),
                exit: () => log.add('exit:a'),
                on: {'toB': .to(target: 'b')},
              ),
              .composite(
                id: 'b',
                entry: () => log.add('enter:b'),
                exit: () => log.add('exit:b'),
                on: {
                  'reset': .to(
                    target: 'root',
                    kind: .external,
                    action: (_, _) => log.add('action'),
                  ),
                },
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('toB');
        log.clear();

        expect(await machine.handle('reset'), isTrue);
        expect(machine.getState('b')!.isActive, isFalse);
        expect(machine.getState('a')!.isActive, isTrue);
        expect(machine.getState('root')!.isActive, isTrue);
        expect(machine.stateString, 'State(root)/State(a)');
        expect(log, ['exit:b', 'exit:root', 'action', 'enter:root', 'enter:a']);
      },
    );

    test(
      'isActive stays true during onExit and re-entrant stop inside child or parent onExit exits cleanly once',
      () async {
        final activeDuringExit = <String, bool>{};
        final exitLog = <String>[];
        late Machine<String, String> machine;

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            exit: () {
              activeDuringExit['root'] = machine.getState('root')!.isActive;
              exitLog.add('exit:root');
            },
            children: [
              .composite(
                id: 'parent',
                initial: 'child',
                exit: () {
                  activeDuringExit['parent'] = machine
                      .getState('parent')!
                      .isActive;
                  exitLog.add('exit:parent');
                },
                children: [
                  .composite(
                    id: 'child',
                    on: {'leave': .to(target: 'other')},
                    exit: () {
                      activeDuringExit['child'] = machine
                          .getState('child')!
                          .isActive;
                      exitLog.add('exit:child');
                      expect(machine.stop(), isTrue);
                    },
                  ),
                ],
              ),
              .composite(id: 'other'),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        await machine.handle('leave');
        expect(machine.isRunning, isFalse);
        expect(activeDuringExit, {'child': true, 'parent': true, 'root': true});
        expect(exitLog, ['exit:child', 'exit:parent', 'exit:root']);
        expect(machine.getState('child')!.isActive, isFalse);
        expect(machine.getState('parent')!.isActive, isFalse);
        expect(machine.getState('root')!.isActive, isFalse);

        // Also test re-entrant stop() inside parent's own onExit.
        final parentExitLog = <String>[];
        final parentActiveDuringExit = <String, bool>{};
        late Machine<String, String> m2;
        final bp2 = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            exit: () {
              parentActiveDuringExit['root'] = m2.getState('root')!.isActive;
              parentExitLog.add('exit:root');
            },
            children: [
              .composite(
                id: 'parent',
                initial: 'child',
                on: {'leave': .to(target: 'other')},
                exit: () {
                  parentActiveDuringExit['parent'] = m2
                      .getState('parent')!
                      .isActive;
                  parentExitLog.add('exit:parent');
                  expect(m2.stop(), isTrue);
                },
                children: [
                  .composite(
                    id: 'child',
                    exit: () {
                      parentActiveDuringExit['child'] = m2
                          .getState('child')!
                          .isActive;
                      parentExitLog.add('exit:child');
                    },
                  ),
                ],
              ),
              .composite(id: 'other'),
            ],
          ),
        );
        final (c2, e2) = bp2.compile();
        expect(e2, isEmpty);
        m2 = c2!;
        m2.start();

        await m2.handle('leave');
        expect(m2.isRunning, isFalse);
        expect(parentActiveDuringExit, {
          'child': true,
          'parent': true,
          'root': true,
        });
        expect(parentExitLog, ['exit:child', 'exit:parent', 'exit:root']);
      },
    );

    test(
      're-entrant start inside onMachineStarting returns false and throw reverts to unstarted',
      () {
        final log = <String>[];
        var shouldThrow = true;
        final observer = _StartingHookObserver((m) {
          log.add('starting');
          if (shouldThrow) {
            shouldThrow = false;
            throw StateError('starting boom');
          }
          expect(m.start(), isFalse);
        });

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(id: 'root', entry: () => log.add('enter:root')),
        );
        final (machine, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);

        expect(() => machine!.start(), throwsStateError);
        expect(machine!.isRunning, isFalse);

        // After reverting to unstarted, start() succeeds once without re-entry.
        expect(machine.start(), isTrue);
        expect(machine.isRunning, isTrue);
        expect(log, ['starting', 'starting', 'enter:root']);
      },
    );

    test(
      'onTerminated runs even when observer.onMachineTerminated throws',
      () async {
        var onTerminatedCalled = false;
        final observer = _ThrowingTerminateObserver();
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                on: {'halt': .to(target: 'term')},
              ),
              .terminate(id: 'term'),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile(
          observer: observer,
          onTerminated: () => onTerminatedCalled = true,
        );
        expect(errors, isEmpty);
        machine!.start();

        await expectLater(machine.handle('halt'), throwsStateError);
        expect(onTerminatedCalled, isTrue);
        expect(machine.isRunning, isFalse);
      },
    );

    test(
      'onEventQueued is skipped when stopped and stop inside onEventDeferred does not leak into deferredQueue',
      () async {
        final queued = <String>[];
        late Machine<String, String> machine;
        final observer = _DeferralStopObserver(
          onQueued: (e) => queued.add(e),
          onDeferred: () => machine.stop(),
        );

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(id: 'a', defer: {'hold'}),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);
        machine = compiled!;

        // Unstarted machine must not emit onEventQueued.
        expect(await machine.handle('before_start'), isFalse);
        expect(queued, isEmpty);

        machine.start();
        expect(await machine.handle('hold'), isFalse);
        expect(machine.isRunning, isFalse);
        expect(
          (machine.getState('a') as State<String, String>).deferredQueue,
          isEmpty,
        );

        // Stopped machine must not emit onEventQueued.
        queued.clear();
        expect(await machine.handle('after_stop'), isFalse);
        expect(queued, isEmpty);
      },
    );

    test(
      'Hybrid A3: upward .local s12->s1 completes s1 while .external exits and re-enters s1',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                initial: 's11',
                entry: () => log.add('enter:s1'),
                exit: () => log.add('exit:s1'),
                completion: [
                  .to(target: 's2', action: () => log.add('comp:s1->s2')),
                ],
                children: [
                  .composite(
                    id: 's11',
                    entry: () => log.add('enter:s11'),
                    exit: () => log.add('exit:s11'),
                    on: {'next': .to(target: 's12')},
                  ),
                  .composite(
                    id: 's12',
                    entry: () => log.add('enter:s12'),
                    exit: () => log.add('exit:s12'),
                    on: {
                      'up_local': .to(
                        target: 's1',
                        kind: .local,
                        action: (_, _) => log.add('t:local'),
                      ),
                      'up_ext': .to(
                        target: 's1',
                        kind: .external,
                        action: (_, _) => log.add('t:ext'),
                      ),
                    },
                  ),
                ],
              ),
              .composite(id: 's2', entry: () => log.add('enter:s2')),
            ],
          ),
        );

        final (m1, e1) = blueprint.compile();
        expect(e1, isEmpty);
        m1!.start();
        await m1.handle('next');
        log.clear();

        await m1.handle('up_local');
        expect(m1.getState('s2')!.isActive, isTrue);
        expect(log, [
          'exit:s12',
          't:local',
          'exit:s1',
          'comp:s1->s2',
          'enter:s2',
        ]);

        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        m2!.start();
        await m2.handle('next');
        log.clear();

        await m2.handle('up_ext');
        expect(m2.getState('s11')!.isActive, isTrue);
        expect(m2.getState('s2')!.isActive, isFalse);
        expect(log, ['exit:s12', 'exit:s1', 't:ext', 'enter:s1', 'enter:s11']);
      },
    );
  });
}

final class _StartingHookObserver extends MachineObserver<String, String> {
  final void Function(Machine<String, String>) onStarting;
  _StartingHookObserver(this.onStarting);

  @override
  void onMachineStarting(Machine<String, String> machine) =>
      onStarting(machine);
}

final class _ThrowingTerminateObserver extends MachineObserver<String, String> {
  @override
  void onMachineTerminated(Machine<String, String> machine) {
    throw StateError('terminated observer boom');
  }
}

final class _DeferralStopObserver extends MachineObserver<String, String> {
  final void Function(String) onQueued;
  final void Function() onDeferred;

  _DeferralStopObserver({required this.onQueued, required this.onDeferred});

  @override
  void onEventQueued(
    Machine<String, String> machine,
    String event,
    Object? data,
  ) {
    onQueued(event);
  }

  @override
  void onEventDeferred(
    HsmState<String, String> state,
    String event,
    Object? data,
  ) {
    onDeferred();
  }
}

enum TestEvents { one, two, three, four }

enum TestStates { a, aa, ab, b }

final class _StopHookObserver<S, E> extends MachineObserver<S, E> {
  final void Function(Machine<S, E>) _onStopped;

  _StopHookObserver(this._onStopped);

  @override
  void onMachineStopped(Machine<S, E> machine) => _onStopped(machine);
}

final class _LifecycleRecorder extends MachineObserver<String, String> {
  final List<String> events;

  const _LifecycleRecorder(this.events);

  @override
  void onMachineStarting(Machine<String, String> machine) =>
      events.add('starting');

  @override
  void onMachineStarted(Machine<String, String> machine) =>
      events.add('started');

  @override
  void onMachineStopped(Machine<String, String> machine) =>
      events.add('stopped');

  @override
  void onStateEnter(HsmState<String, String> state) =>
      events.add('enter:${state.id}');

  @override
  void onStateExit(HsmState<String, String> state) =>
      events.add('exit:${state.id}');
}

final class _StopSettledObserver extends MachineObserver<String, String> {
  final void Function(Machine<String, String>) onStopped;

  const _StopSettledObserver({required this.onStopped});

  @override
  void onMachineStopped(Machine<String, String> machine) => onStopped(machine);
}

final class _ThrowingObserver extends MachineObserver<String, String> {
  bool throwOnHandling = false;
  bool throwOnError = false;

  @override
  void onEventHandling(
    Machine<String, String> machine,
    String event,
    Object? data,
  ) {
    if (throwOnHandling) {
      throw StateError('onEventHandling boom');
    }
  }

  @override
  void onEventError(
    Machine<String, String> machine,
    String event,
    Object? data,
    Object error,
    StackTrace stackTrace,
  ) {
    if (throwOnError) {
      throw StateError('onEventError boom');
    }
  }
}

final class _BadStopObserver extends MachineObserver<String, String> {
  final String? stopOnEnterId;
  final String? stopOnExitId;
  final void Function() onStop;

  const _BadStopObserver({
    this.stopOnEnterId,
    this.stopOnExitId,
    required this.onStop,
  });

  @override
  void onStateEnter(HsmState<String, String> state) {
    if (state.id == stopOnEnterId) onStop();
  }

  @override
  void onStateExit(HsmState<String, String> state) {
    if (state.id == stopOnExitId) onStop();
  }
}
