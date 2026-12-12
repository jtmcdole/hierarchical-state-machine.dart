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

import 'package:hierarchical_state_machine/src/machine.dart';
import 'package:test/test.dart';
import 'test_observer.dart';

/// A matcher that checks that an [AssertionError] was thrown.
final throwsAssertionError = throwsA(isA<AssertionError>());

void main() {
  group('Machine', () {
    group('constructor', () {
      test('works normally', () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(id: 'root'),
        );
        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();
        expect(await machine.handle('codefu', null), isFalse);
      });

      test('stop and handle guard', () async {
        machineDef = MachineBlueprint(root: .composite(id: 'root'));
        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
        () async {
          var exitEventHandled = false;
          machineDef = MachineBlueprint(
            root: .composite(
              id: 'root',
              initial: 'a',
              on: {'fromExit': .to(action: (_, _) => exitEventHandled = true)},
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          final rootState = machine.getState('root') as State<String, String>;
          final aState = machine.getState('a') as State<String, String>;

          expect(await machine.handle('deferred'), isTrue);
          expect(aState.deferredQueue, isNotEmpty);
          expect(rootState.history, equals(aState));

          var onSettledClosed = false;
          final settledEvents = <Machine<String, String>>[];
          final sub = machine.onSettled.listen(
            settledEvents.add,
            onDone: () => onSettledClosed = true,
          );

          expect(machine.stop(), isTrue);
          expect(machine.stop(), isFalse);
          await machine.settled.timeout(const Duration(seconds: 1));
          await Future<void>.value();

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
          await machine.settled.timeout(const Duration(seconds: 1));
          await sub.cancel();
        },
      );

      test(
        'stop called inside an event handler drains queued events and settles',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('t1'), isTrue);
          expect(await t2Future, isFalse);
          await settledFuture.timeout(const Duration(seconds: 1));
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(t2Executed, isFalse);
          expect(machine.isRunning, isFalse);
          expect(machine.isHandlingEvent, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.start(), isFalse);
        },
      );

      test(
        'reading settled right after stop inside an action or onMachineStopped does not throw',
        () async {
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

          expect(await machine.handle('halt'), isTrue);
          await settledFromAction!.timeout(const Duration(seconds: 1));
          await settledFromStopped!.timeout(const Duration(seconds: 1));
          await machine.settled.timeout(const Duration(seconds: 1));
          expect(machine.isRunning, isFalse);
          expect(machine.isHandlingEvent, isFalse);
        },
      );

      test(
        'stop called inside composite entry callback skips initial child and settles',
        () async {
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
                    .composite(id: 's1_a', entry: () => log.add('s1_a:enter')),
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
          expect(machine.start(), isTrue);

          await settledFuture.timeout(const Duration(seconds: 1));
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(machine.isRunning, isFalse);
          expect(machine.isHandlingEvent, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('s1')!.isActive, isFalse);
          expect(machine.getState('s1_a')!.isActive, isFalse);
          expect(log, ['s1:enter', 's1:exit']);
          expect(machine.start(), isFalse);
        },
      );

      test(
        'stop called inside root entry during start skips initial child, onMachineStarted, and closes onSettled',
        () async {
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
          final sub = machine.onSettled.listen(
            (_) => settledCount++,
            onDone: done.complete,
          );

          expect(machine.start(), isTrue);
          await done.future.timeout(const Duration(seconds: 1));
          await sub.cancel();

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
        },
      );

      test(
        'stop called inside transition action skips target entry and leaves all states inactive',
        () async {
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
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.getState('b')!.isActive, isFalse);
          expect(machine.getState('b1')!.isActive, isFalse);
          expect(log, ['a:exit', 'go:action', 'root:exit']);
        },
      );

      test(
        'stop called inside state exit callback skips transition action, target entry, and duplicate ancestor exits',
        () async {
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
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.getState('aa')!.isActive, isFalse);
          expect(machine.getState('b')!.isActive, isFalse);
          expect(log, ['aa:exit', 'a:exit', 'root:exit']);
        },
      );

      test(
        'stop called inside state exit suppresses deferred event replay',
        () async {
          final log = <String>[];
          machineDef = MachineBlueprint(
            root: .composite(
              id: 'root',
              initial: 'a',
              on: {'deferred': .to(action: (_, _) => log.add('root:deferred'))},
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('deferred'), isTrue);
          expect(await machine.handle('go'), isTrue);
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(machine.isRunning, isFalse);
          expect(log, ['a:exit']);
        },
      );

      test(
        'stop called inside event guard skips state deferral on the same state',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('go'), isFalse);
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(machine.isRunning, isFalse);
          expect(log, ['a:guard']);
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
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('go'), isFalse);
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(machine.isRunning, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.getState('b')!.isActive, isFalse);
          expect(log, ['a:guard']);
        },
      );

      test(
        'stop called inside choice guard skips remaining options and default transition',
        () async {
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
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.getState('b')!.isActive, isFalse);
          expect(machine.getState('c')!.isActive, isFalse);
          expect(log, ['choice:guard']);
        },
      );

      test(
        'stop called inside completion guard skips completion transition',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('done'), isTrue);
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(machine.isRunning, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('a')!.isActive, isFalse);
          expect(machine.getState('a_done')!.isActive, isFalse);
          expect(machine.getState('b')!.isActive, isFalse);
          expect(log, ['completion:guard']);
        },
      );

      test('stop drains queued follow-up events and settles', () async {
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
        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle('t1'), isTrue);
        expect(machine.isHandlingEvent, isTrue);
        final settledFuture = machine.settled;

        expect(machine.stop(), isTrue);
        expect(await t2Future, isFalse);
        await settledFuture.timeout(const Duration(seconds: 1));

        expect(t2Executed, isFalse);
        expect(machine.isHandlingEvent, isFalse);
      });

      test('onSettled accessed lazily after stop closes immediately', () async {
        machineDef = MachineBlueprint(root: .composite(id: 'root'));
        final (compiled, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine = compiled!..start();

        expect(machine.stop(), isTrue);
        expect(
          await machine.onSettled.isEmpty.timeout(
            const Duration(milliseconds: 200),
          ),
          isTrue,
        );
      });

      test(
        'stop notifies observer before closing onSettled and when onExit throws',
        () async {
          final settledFromObserver = <Machine<String, String>>[];
          var observerCalled = false;
          final observerStreamClosed = Completer<void>();
          StreamSubscription<Machine<String, String>>? observerSub;

          final observer = _StopHookObserver<String, String>((m) {
            observerCalled = true;
            observerSub = m.onSettled.listen(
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
          final preSub = machine.onSettled.listen(null);
          expect(machine.stop(), isTrue);
          await observerStreamClosed.future.timeout(
            const Duration(milliseconds: 200),
          );

          expect(observerCalled, isTrue);
          expect(settledFromObserver, [machine]);
          expect(observerStreamClosed.isCompleted, isTrue);
          await preSub.cancel();
          await observerSub?.cancel();

          // Throwing onExit must still notify observer, clear state, and close onSettled.
          var stopNotifiedOnThrow = false;
          final settledClosedOnThrow = Completer<void>();
          final throwingDef = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'a',
              children: [
                .composite(id: 'a', exit: () => throw StateError('exit boom')),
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
          final throwSub = throwingMachine.onSettled.listen(
            null,
            onDone: settledClosedOnThrow.complete,
          );

          expect(throwingMachine.stop, throwsStateError);
          await settledClosedOnThrow.future.timeout(
            const Duration(milliseconds: 200),
          );

          expect(stopNotifiedOnThrow, isTrue);
          expect(settledClosedOnThrow.isCompleted, isTrue);
          expect(throwingMachine.isRunning, isFalse);
          expect(throwingMachine.root.isActive, isFalse);
          expect(throwingMachine.getState('a')!.isActive, isFalse);
          await throwSub.cancel();
        },
      );

      test(
        'start queues re-entrant events from entry until initial entry completes',
        () async {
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
                    'go': .to(target: 's2', action: (_, _) => log.add('s1:go')),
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(await goFuture, isTrue);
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
        },
      );

      test(
        'start queues re-entrant events from initialAction until initial entry completes',
        () async {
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
                    'go': .to(target: 's2', action: (_, _) => log.add('s1:go')),
                  },
                ),
                .composite(id: 's2', entry: () => log.add('s2:enter')),
              ],
            ),
          );
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(await goFuture, isTrue);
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
        },
      );

      test(
        'start queues multiple re-entrant events from nested entries in FIFO order',
        () async {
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
                    'e1': .to(target: 's2', action: (_, _) => log.add('s1:e1')),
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
                    'e2': .to(target: 's3', action: (_, _) => log.add('s2:e2')),
                  },
                ),
                .composite(id: 's3', entry: () => log.add('s3:enter')),
              ],
            ),
          );
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();
          await machine.settled.timeout(const Duration(seconds: 1));

          expect(await e1Future, isTrue);
          expect(await e2Future, isTrue);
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
        },
      );

      test(
        'start halts machine, releases event lock, and drains queued events when entry throws',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;

          var settledCount = 0;
          final done = Completer<void>();
          final sub = machine.onSettled.listen(
            (_) => settledCount++,
            onDone: done.complete,
          );

          expect(() => machine.start(), throwsStateError);
          await done.future.timeout(const Duration(seconds: 1));
          await sub.cancel();

          expect(settledCount, 1);
          expect(machine.isRunning, isFalse);
          expect(machine.isHandlingEvent, isFalse);
          expect(machine.root.isActive, isFalse);
          expect(machine.getState('s1')!.isActive, isFalse);
          expect(await goFuture, isFalse);
          expect(await machine.handle('go'), isFalse);
          expect(machine.start(), isFalse);
        },
      );

      test(
        'settled waits for active event and follow-up events queued by its action',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(await machine.handle('e1'), isTrue);
          await settledFuture.timeout(const Duration(seconds: 1));
          expect(order, ['e2', 'settled']);
        },
      );

      test(
        'settled grabbed during start completes promptly without queued events',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          expect(entered, isTrue);
          expect(machine.isHandlingEvent, isFalse);
          await settledFuture.timeout(const Duration(seconds: 1));
        },
      );

      test(
        'settled grabbed during start waits for follow-up events queued by later entry',
        () async {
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
          final (compiled, errors) = machineDef.compile(
            observer: const TestPrintObserver(),
          );
          expect(errors, isEmpty);
          machine = compiled!;
          machine.start();

          await settledFuture.timeout(const Duration(seconds: 1));
          expect(order, ['s1:enter', 's1_a:enter', 'go1', 'go2', 'settled']);
        },
      );

      test(
        'throwing observer.onEventHandling completes error and does not wedge event loop',
        () async {
          final observer = _ThrowingObserver()..throwOnHandling = true;
          machineDef = MachineBlueprint(
            root: .composite(id: 'root', on: {'ping': .to()}),
          );
          final (compiled, errors) = machineDef.compile(observer: observer);
          expect(errors, isEmpty);
          machine = compiled!..start();

          await expectLater(
            machine.handle('ping'),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                'onEventHandling boom',
              ),
            ),
          );
          await machine.settled.timeout(const Duration(seconds: 1));
          expect(machine.isHandlingEvent, isFalse);

          observer.throwOnHandling = false;
          expect(
            await machine.handle('ping').timeout(const Duration(seconds: 1)),
            isTrue,
          );
          expect(machine.isHandlingEvent, isFalse);
        },
      );

      test(
        'throwing observer.onEventError completes handle error and does not wedge event loop',
        () async {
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
            await boomError.future.timeout(const Duration(seconds: 1)),
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'action boom',
            ),
          );
          expect(
            await queuedFuture.timeout(const Duration(seconds: 1)),
            isFalse,
          );
          await machine.settled.timeout(const Duration(seconds: 1));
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
          expect(
            await machine.handle('ping').timeout(const Duration(seconds: 1)),
            isTrue,
          );
          expect(machine.isHandlingEvent, isFalse);
        },
      );

      test('error handling in event loop', () async {
        machineDef = MachineBlueprint(
          root: .composite(
            id: 'root',
            on: {'error': .to(action: (e, d) => throw Exception('test error'))},
          ),
        );
        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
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
    final (machine, errors) = machineDef.compile(
      observer: const TestPrintObserver(),
    );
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
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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

      final machineDef = MachineBlueprint<String, Object?>(
        root: .composite(
          id: 'root',
          initial: 'a',
          on: {
            event1: TransitionBlueprint<String, Object?>(
              target: 'a',
              guard: (event, data) => data == data1,
              action: (event, data) => expect(data, isA<String>()),
            ),
          },
          children: [
            .composite(
              id: 'a',
              on: {
                event2: TransitionBlueprint<String, Object?>(
                  target: 'root',
                  guard: (event, data) => data != data2,
                  action: (event, data) => expect(data, isA<int>()),
                ),
              },
            ),
          ],
        ),
      );
      final (compiled, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      machine = compiled!;
      machine.start();

      await machine.handle(event1, data1);
      await machine.handle(event2, data2);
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      machine!.start();
      expect(records, ['root:enter', 'a:enter', 'aa:enter']);
    });

    test('onInitialState called (migrated to entry actions)', () {
      var called = <String, bool>{};
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          entry: () => called['root'] = true,
          initial: 'aa',
          children: [
            .composite(
              id: 'a',
              entry: () => called['a'] = true,
              children: [.composite(id: 'aa')],
            ),
          ],
        ),
      );
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      machine!.start();
      expect(called, {'root': true, 'a': true});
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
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
  });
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
