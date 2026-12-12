import 'dart:async';

import 'package:hierarchical_state_machine/src/machine.dart'; // For internal verification
import 'package:test/test.dart';

void main() {
  group('Event Deferral', () {
    test('basic deferral', () async {
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'a',
          on: {'event1': .to(target: 'b')},
          children: [
            .composite(id: 'a', defer: {'event1'}),
            .composite(id: 'b'),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      expect(machine.stateString, contains('State(a)'));

      // When 'event1' is handled, 'a' should defer it because it's active.
      final handled = await machine.handle('event1');

      // If deferred, it should NOT have transitioned to 'b' yet.
      expect(handled, isTrue); // It was "handled" by deferral
      expect(machine.stateString, contains('State(a)'));

      final aInternal = machine.getState('a') as State;
      expect(aInternal.deferredQueue.length, 1);
      expect(aInternal.deferredQueue.first.event, 'event1');
    });

    test(
      'ParallelState coordination (PSSM Deferred 004-A): R1 defer beats R2 handle and replays when R1 exits',
      () async {
        var r2Handled = 0;
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_defer',
                    children: [
                      .composite(
                        id: 'r1_defer',
                        defer: {'event1'},
                        on: {'step': .to(target: 'r1_done')},
                      ),
                      .composite(id: 'r1_done'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    on: {'event1': .to(action: (_, _) => r2Handled++)},
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, _) = machineDef.compile();
        machine!.start();

        expect(await machine.handle('event1'), isTrue);
        expect(r2Handled, 0, reason: 'R1 deferral beats R2 handling');
        final r1Defer = machine.getState('r1_defer') as State<String, String>;
        expect(r1Defer.deferredQueue, hasLength(1));

        // Exiting r1_defer replays event1 so r2 handles it.
        expect(await machine.handle('step'), isTrue);
        await machine.settled;
        expect(r2Handled, 1);
        expect(r1Defer.deferredQueue, isEmpty);
      },
    );

    test(
      'ParallelState coordination (PSSM Deferred 004-B): R2 defer beats R1 handle',
      () async {
        var r1Handled = 0;
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    on: {'event1': .to(action: (_, _) => r1Handled++)},
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_defer',
                    children: [
                      .composite(
                        id: 'r2_defer',
                        defer: {'event1'},
                        on: {'step': .to(target: 'r2_done')},
                      ),
                      .composite(id: 'r2_done'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, _) = machineDef.compile();
        machine!.start();

        expect(await machine.handle('event1'), isTrue);
        expect(r1Handled, 0, reason: 'R2 deferral beats R1 handling');
        final r2Defer = machine.getState('r2_defer') as State<String, String>;
        expect(r2Defer.deferredQueue, hasLength(1));

        expect(await machine.handle('step'), isTrue);
        await machine.settled;
        expect(r1Handled, 1);
      },
    );

    test('ParallelState coordination: all deferrals get stored', () async {
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1', defer: {'event1'}),
                .composite(id: 'r2', defer: {'event1'}),
              ],
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      await machine.handle('event1');

      final r1Internal = machine.getState('r1') as State;
      final r2Internal = machine.getState('r2') as State;
      expect(r1Internal.deferredQueue, hasLength(1));
      expect(r2Internal.deferredQueue, hasLength(1));
    });

    test('event replay on exit', () async {
      var handleCount = 0;
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              defer: {'event1'},
              on: {'go_to_b': .to(target: 'b')},
            ),
            .composite(
              id: 'b',
              on: {'event1': .to(action: (e, d) => handleCount++)},
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      // 1. Defer 'event1'
      await machine.handle('event1');
      expect(handleCount, 0);

      // 2. Trigger transition to 'b'. 'event1' should be replayed and handled.
      await machine.handle('go_to_b');

      await machine.settled;

      expect(machine.stateString, contains('State(b)'));
      expect(handleCount, 1, reason: 'event1 should have been replayed once');
    });

    test('parallel deferrals only replay once', () async {
      var handleCount = 0;
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              on: {'go_to_b': .to(target: 'b')},
              children: [
                .composite(id: 'r1', defer: {'event1'}),
                .composite(id: 'r2', defer: {'event1'}),
              ],
            ),
            .composite(
              id: 'b',
              on: {'event1': .to(action: (e, d) => handleCount++)},
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      // 1. Defer 'event1'
      await machine.handle('event1');

      // 2. Transition out
      await machine.handle('go_to_b');

      await machine.settled;

      expect(machine.stateString, contains('State(b)'));
      expect(handleCount, 1, reason: 'event1 should only replay once');
    });

    test('parallel deferrals only stack once', () async {
      var handleCount = 0;
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              on: {'go_to_b': .to(target: 'b')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'S1_Defer',
                  children: [
                    .composite(
                      id: 'S1_Defer',
                      defer: {'event1'},
                      on: {'step_1': .to(target: 'S1_Done')},
                    ),
                    .composite(id: 'S1_Done'),
                  ],
                ),
                .composite(id: 'r2', defer: {'event1'}),
              ],
            ),
            .composite(
              id: 'b',
              on: {'event1': .to(action: (e, d) => handleCount++)},
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      // 1. Defer 'event1'
      await machine.handle('event1');

      await machine.handle('step_1');
      expect(handleCount, 0, reason: 'Event should be re-deferred by R2');

      final r2Internal = machine.getState('r2') as State;
      expect(r2Internal.deferredQueue, hasLength(1));

      // 2. Transition out
      await machine.handle('go_to_b');

      await machine.settled;

      expect(machine.stateString, contains('State(b)'));
      expect(
        handleCount,
        1,
        reason: 'Event should be handled exactly once after final exit',
      );
    });

    test(
      're-deferral: replayed events can be deferred again by new state',
      () async {
        var handleCount = 0;
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                defer: {'e1'},
                on: {'go_to_b': .to(target: 'b')},
              ),
              .composite(
                id: 'b',
                defer: {'e1'},
                on: {'go_to_c': .to(target: 'c')},
              ),
              .composite(
                id: 'c',
                on: {'e1': .to(action: (e, d) => handleCount++)},
              ),
            ],
          ),
        );

        final (machine, _) = machineDef.compile();
        machine!.start();

        await machine.handle('e1');
        expect(handleCount, 0, reason: 'Deferred in a');

        await machine.handle('go_to_b');
        await machine.settled;
        expect(
          handleCount,
          0,
          reason: 'Replayed but immediately deferred in b',
        );

        await machine.handle('go_to_c');
        await machine.settled;
        expect(handleCount, 1, reason: 'Replayed and finally handled in c');
      },
    );

    test('Transitions have precedence over deferral', () async {
      final records = <int>[];
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'A',
          children: [
            .composite(
              id: 'A',
              defer: {'event1'},
              on: {
                'event1': .to(
                  guard: (e, d) => (d as int) > 10,
                  action: (e, d) {
                    records.add(d as int);
                  },
                  target: 'B',
                ),
              },
            ),
            .composite(
              id: 'B',
              on: {
                'event1': .to(
                  action: (e, d) {
                    records.add(d as int);
                  },
                ),
              },
            ),
          ],
        ),
      );

      final (machine, _) = machineDef.compile();
      machine!.start();

      // 1. Send (event1, 1). Guard > 10 fails, so it should be deferred.
      await machine.handle('event1', 1);
      expect(records, isEmpty);

      // 2. Send (event1, 11). Guard > 10 passes, should handle and transition.
      // Transition out of A triggers replay of (event1, 1).
      await machine.handle('event1', 11);

      await machine.settled;

      expect(machine.stateString, contains('State(B)'));
      // records should have 11 (from A transition action) then 1 (from B replaying deferred event)
      expect(records, [11, 1]);
    });

    test(
      'replayed deferred event throwing reports to observer without uncaught Zone error',
      () async {
        final observedErrors = <Object>[];
        final uncaughtErrors = <Object>[];

        await runZonedGuarded(
          () async {
            final observer = _ErrorCapturingObserver(observedErrors);
            final blueprint = MachineBlueprint<String, String>(
              root: .composite(
                id: 'root',
                initial: 'a',
                children: [
                  .composite(
                    id: 'a',
                    defer: {'boom'},
                    on: {'leave': .to(target: 'b')},
                  ),
                  .composite(
                    id: 'b',
                    on: {
                      'boom': .to(
                        action: (_, _) => throw StateError('replay boom'),
                      ),
                    },
                  ),
                ],
              ),
            );

            final (machine, errors) = blueprint.compile(observer: observer);
            expect(errors, isEmpty);
            machine!.start();

            expect(await machine.handle('boom'), isTrue);
            expect(await machine.handle('leave'), isTrue);
            await machine.settled;
          },
          (error, _) {
            uncaughtErrors.add(error);
          },
        );

        expect(uncaughtErrors, isEmpty);
        expect(observedErrors, hasLength(1));
        expect(observedErrors.single, isA<StateError>());
      },
    );

    test(
      'preserves FIFO order when exiting multiple nested deferring states',
      () async {
        final handled = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 'child',
                defer: {'e2'},
                on: {'leave': .to(target: 'target')},
                children: [
                  .composite(id: 'child', defer: {'e1'}),
                ],
              ),
              .composite(
                id: 'target',
                on: {
                  'e1': .to(action: (_, _) => handled.add('e1')),
                  'e2': .to(action: (_, _) => handled.add('e2')),
                },
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('e1');
        await machine.handle('e2');
        await machine.handle('leave');
        await machine.settled;

        expect(handled, ['e1', 'e2']);
      },
    );

    test(
      'preserves deduplicated FIFO order across exiting parallel regions',
      () async {
        final handled = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                on: {'leave': .to(target: 'target')},
                children: [
                  .composite(id: 'r1', defer: {'e1', 'shared'}),
                  .composite(id: 'r2', defer: {'e2', 'shared'}),
                ],
              ),
              .composite(
                id: 'target',
                on: {
                  'e1': .to(action: (_, _) => handled.add('e1')),
                  'e2': .to(action: (_, _) => handled.add('e2')),
                  'shared': .to(action: (_, _) => handled.add('shared')),
                },
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('e1');
        await machine.handle('shared');
        await machine.handle('e2');
        await machine.handle('leave');
        await machine.settled;

        expect(handled, ['e1', 'shared', 'e2']);
      },
    );

    test(
      'ParallelBlueprint.defer defers when unhandled by regions, yields to region/guarded handlers, and replays on exit (M7)',
      () async {
        final handled = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                defer: {'ev', 'override_me'},
                on: {
                  'leave': .to(target: 'after'),
                  'ev': .to(
                    guard: (_, d) => d == 'now',
                    action: (_, _) => handled.add('p:ev_now'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    on: {
                      'override_me': .to(
                        action: (_, _) => handled.add('r1:override'),
                      ),
                    },
                  ),
                  .composite(id: 'r2'),
                ],
              ),
              .composite(
                id: 'after',
                on: {'ev': .to(action: (_, d) => handled.add('after:ev:$d'))},
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Child region handler overrides ParallelBlueprint.defer.
        expect(await machine.handle('override_me'), isTrue);
        expect(handled, ['r1:override']);

        // ParallelBlueprint's own passing guard overrides its defer.
        expect(await machine.handle('ev', 'now'), isTrue);
        expect(handled, ['r1:override', 'p:ev_now']);

        // Guard fails -> deferred on ParallelState.
        expect(await machine.handle('ev', 'later'), isTrue);
        expect(handled, ['r1:override', 'p:ev_now']);
        final p = machine.getState('p') as State<String, String>;
        expect(p.deferredQueue, hasLength(1));

        // Exiting ParallelState replays deferred event into 'after'.
        expect(await machine.handle('leave'), isTrue);
        await machine.settled;
        expect(handled, ['r1:override', 'p:ev_now', 'after:ev:later']);
        expect(p.deferredQueue, isEmpty);
      },
    );
  });
}

final class _ErrorCapturingObserver extends MachineObserver<String, String> {
  final List<Object> errors;
  _ErrorCapturingObserver(this.errors);

  @override
  void onEventError(
    Machine<String, String> machine,
    String event,
    Object? data,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add(error);
  }
}
