import 'dart:async';

import 'package:test/test.dart';
import 'package:hierarchical_state_machine/src/machine.dart'; // For internal verification
import 'test_observer.dart';

enum Events { terminate, deferMe, next }

enum States { root, s1, s11, s111, t1 }

void main() {
  group('TerminateState Semantics', () {
    test('Entering TerminateState stops the machine immediately', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.root,
          initial: States.s1,
          children: [
            .composite(
              id: States.s1,
              on: {Events.terminate: .to(target: States.t1)},
            ),
            .terminate(id: States.t1),
          ],
        ),
      );

      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      machine!.start();
      expect(machine.isRunning, isTrue);

      await machine.handle(Events.terminate);

      expect(machine.isRunning, isFalse);
    });

    test(
      'Entering TerminateState does call onExit and onEnter handlers',
      () async {
        var s1ExitCalled = false;
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            children: [
              .composite(
                id: States.s1,
                exit: () => s1ExitCalled = true,
                on: {Events.terminate: .to(target: States.t1)},
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (machine, _) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        machine!.start();
        await machine.handle(Events.terminate);

        expect(s1ExitCalled, isTrue);
      },
    );

    test('Termination clears all history and deferrals', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.root,
          initial: States.s1,
          children: [
            .composite(
              id: States.s1,
              initial: States.s11,
              on: {Events.terminate: .to(target: States.t1)},
              children: [
                .composite(
                  id: States.s11,
                  initial: States.s111,
                  children: [
                    .composite(id: States.s111, defer: {Events.deferMe}),
                  ],
                ),
              ],
            ),
            .terminate(id: States.t1),
          ],
        ),
      );

      final (machine, _) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      machine!.start();

      // Defer an event in s111
      await machine.handle(Events.deferMe);
      final s111Internal = machine.getState(States.s111) as State;
      expect(s111Internal.deferredQueue, isNotEmpty);

      // Verify history is set
      final rootInternal = machine.getState(States.root) as State;
      final s1Internal = machine.getState(States.s1) as State;
      final s11Internal = machine.getState(States.s11) as State;

      expect(rootInternal.history, isNotNull);
      expect(s1Internal.history, isNotNull);
      expect(s11Internal.history, isNotNull);

      // Transition to TerminateState
      await machine.handle(Events.terminate);

      expect(machine.isRunning, isFalse);

      // Verify deferrals are cleared
      expect(s111Internal.deferredQueue, isEmpty);

      // Verify history is cleared across the machine
      expect(rootInternal.history, isNull);
      expect(s1Internal.history, isNull);
      expect(s11Internal.history, isNull);
      expect(s111Internal.history, isNull);
    });

    test(
      'Machine.onTerminated is called when reaching TerminateState',
      () async {
        var terminatedCalled = false;
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            children: [
              .composite(
                id: States.s1,
                on: {Events.terminate: .to(target: States.t1)},
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (machine, _) = machineDef.compile(
          onTerminated: () => terminatedCalled = true,
          observer: const TestPrintObserver(),
        );
        machine!.start();
        await machine.handle(Events.terminate);

        expect(terminatedCalled, isTrue);
      },
    );

    test(
      'Deferred event on s1 does not replay or transition after entering TerminateState',
      () async {
        var deferMeReplayed = false;
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            on: {
              Events.deferMe: .to(
                target: States.s1,
                action: (_, _) => deferMeReplayed = true,
              ),
            },
            children: [
              .composite(
                id: States.s1,
                defer: {Events.deferMe},
                on: {Events.terminate: .to(target: States.t1)},
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle(Events.deferMe), isTrue);
        expect(await machine.handle(Events.terminate), isTrue);
        await machine.settled.timeout(const Duration(seconds: 1));
        await Future<void>.value();

        expect(machine.isRunning, isFalse);
        expect(deferMeReplayed, isFalse);
        expect(machine.root.isActive, isFalse);
        expect(machine.getState(States.s1)!.isActive, isFalse);
      },
    );

    test(
      'Queued follow-up event does not execute after TerminateState and start refuses restart',
      () async {
        var rootEnterCount = 0;
        var nextExecuted = false;
        late Machine<States, Events> machine;
        late Future<bool> queuedNextFuture;
        late Future<void> settledDuringHandler;

        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            entry: () => rootEnterCount++,
            initial: States.s1,
            on: {Events.next: .to(action: (_, _) => nextExecuted = true)},
            children: [
              .composite(
                id: States.s1,
                on: {
                  Events.terminate: .to(
                    target: States.t1,
                    action: (_, _) {
                      queuedNextFuture = machine.handle(Events.next);
                      settledDuringHandler = machine.settled;
                    },
                  ),
                },
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();
        expect(rootEnterCount, 1);

        var onSettledClosed = false;
        final sub = machine.onSettled.listen(
          null,
          onDone: () => onSettledClosed = true,
        );

        expect(await machine.handle(Events.terminate), isTrue);
        expect(await queuedNextFuture, isFalse);
        await settledDuringHandler.timeout(const Duration(seconds: 1));
        await machine.settled.timeout(const Duration(seconds: 1));
        await Future<void>.value();

        expect(machine.isRunning, isFalse);
        expect(nextExecuted, isFalse);
        expect(machine.root.isActive, isFalse);
        expect(onSettledClosed, isTrue);

        expect(machine.start(), isFalse);
        expect(rootEnterCount, 1);
        expect(machine.root.isActive, isFalse);
        expect(machine.getState(States.s1)!.isActive, isFalse);
        await sub.cancel();
      },
    );

    test(
      'onSettled accessed lazily after terminate closes immediately',
      () async {
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            children: [
              .composite(
                id: States.s1,
                on: {Events.terminate: .to(target: States.t1)},
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(await machine.handle(Events.terminate), isTrue);
        expect(
          await machine.onSettled.isEmpty.timeout(
            const Duration(milliseconds: 200),
          ),
          isTrue,
        );
      },
    );

    test(
      'terminate notifies observer and onTerminated before closing onSettled',
      () async {
        late final Machine<States, Events> machine;
        final events = <String>[];
        final settledFromCallback = <Machine<States, Events>>[];
        final callbackStreamClosed = Completer<void>();
        StreamSubscription<Machine<States, Events>>? callbackSub;

        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.t1,
            children: [.terminate(id: States.t1)],
          ),
        );

        final (compiled, errors) = machineDef.compile(
          observer: _TerminateHookObserver<States, Events>(
            () => events.add('observer:terminated'),
          ),
          onTerminated: () {
            events.add('callback:terminated');
            callbackSub = machine.onSettled.listen(
              settledFromCallback.add,
              onDone: callbackStreamClosed.complete,
            );
          },
        );
        expect(errors, isEmpty);
        machine = compiled!;

        // Initialize _settling before start() triggers immediate termination.
        final preSub = machine.onSettled.listen(null);
        machine.start();
        await callbackStreamClosed.future.timeout(
          const Duration(milliseconds: 200),
        );

        expect(events, ['observer:terminated', 'callback:terminated']);
        expect(settledFromCallback, [machine]);
        expect(callbackStreamClosed.isCompleted, isTrue);
        await preSub.cancel();
        await callbackSub?.cancel();
      },
    );

    test(
      'Reading machine.settled inside onTerminated completes without throwing',
      () async {
        late final Machine<States, Events> machine;
        Future<void>? settledFromCallback;
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            children: [
              .composite(
                id: States.s1,
                on: {Events.terminate: .to(target: States.t1)},
              ),
              .terminate(id: States.t1),
            ],
          ),
        );

        final (compiled, errors) = machineDef.compile(
          observer: const TestPrintObserver(),
          onTerminated: () {
            settledFromCallback = machine.settled;
          },
        );
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        expect(await machine.handle(Events.terminate), isTrue);
        await settledFromCallback!.timeout(const Duration(seconds: 1));
        await machine.settled.timeout(const Duration(seconds: 1));
        expect(machine.isRunning, isFalse);
        expect(machine.isHandlingEvent, isFalse);
      },
    );
  });
}

final class _TerminateHookObserver<S, E> extends MachineObserver<S, E> {
  final void Function() _onTerminated;

  _TerminateHookObserver(this._onTerminated);

  @override
  void onMachineTerminated(Machine<S, E> machine) => _onTerminated();
}
