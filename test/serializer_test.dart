import 'dart:async';
import 'dart:convert';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

void main() {
  late Serializer<String, String> serializer;

  setUp(() {
    serializer = Serializer<String, String>();
  });
  test('Parallel regions preserve active states and history', () async {
    final blueprint = MachineBlueprint<String, String>(
      name: 'ParallelTest',
      root: .composite(
        id: 'root',
        initial: 'p',
        children: [
          .parallel(
            id: 'p',
            children: [
              .composite(
                id: 'r1',
                initial: 'r1_a',
                children: [
                  .composite(
                    id: 'r1_a',
                    on: {'go_r1_b': .to(target: 'r1_b')},
                  ),
                  .composite(id: 'r1_b'),
                ],
              ),
              .composite(
                id: 'r2',
                initial: 'r2_a',
                children: [
                  .composite(
                    id: 'r2_a',
                    on: {'go_r2_b': .to(target: 'r2_b')},
                  ),
                  .composite(id: 'r2_b'),
                ],
              ),
            ],
          ),
          .composite(id: 'other'),
        ],
      ),
    );

    final (m1, _) = blueprint.compile();
    m1!.start();

    // Move r1 to 'b', leave r2 at 'a'
    await m1.handle('go_r1_b');
    expect(m1.stateString, contains('r1_b'));
    expect(m1.stateString, contains('r2_a'));

    final json = await serializer.encode(m1);

    // Fresh machine
    final (m2, _) = blueprint.compile();
    await serializer.decode(
      m2!,
      json,
      stateFactory: (id) => id as String,
      eventFactory: (e) => e as String,
      dataFactory: (d) => d,
    );

    expect(m2.isRunning, isTrue);
    expect(m2.stateString, contains('r1_b'));
    expect(m2.stateString, contains('r2_a'));
  });

  test('Machine exposes serializer that can encode/decode', () async {
    final blueprint = MachineBlueprint<String, String>(
      name: 'ExposeSerializerTest',
      root: .composite(
        id: 'root',
        initial: 'a',
        children: [
          .composite(
            id: 'a',
            on: {'go_b': .to(target: 'b')},
          ),
          .composite(id: 'b'),
        ],
      ),
    );

    final (m1, _) = blueprint.compile();
    m1!.start();
    await m1.handle('go_b');

    // Access serializer directly from machine
    final serializer = m1.serializer;
    final json = await serializer.encode(m1);

    final (m2, _) = blueprint.compile();
    await m2!.serializer.decode(
      m2,
      json,
      stateFactory: (id) => id as String,
      eventFactory: (e) => e as String,
      dataFactory: (d) => d,
    );

    expect(m2.isRunning, isTrue);
    expect(m2.stateString, contains('b'));
  });

  test(
    'decode queues re-entrant events from entry until wake-up completes',
    () async {
      final log = <String>[];
      var triggerOnEnter = false;
      late Machine<String, String> activeMachine;
      late Future<bool> goFuture;

      final blueprint = MachineBlueprint<String, String>(
        name: 'AwakenRtcTest',
        root: .composite(
          id: 'root',
          initial: 's1',
          children: [
            .composite(
              id: 's1',
              initial: 's1_a',
              entry: () {
                log.add('s1:enter');
                if (triggerOnEnter) {
                  goFuture = activeMachine.handle('go');
                }
              },
              exit: () => log.add('s1:exit'),
              on: {'go': .to(target: 's2', action: (_, _) => log.add('s1:go'))},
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

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      activeMachine = m1!;
      m1.start();
      final json = await serializer.encode(m1);

      log.clear();
      triggerOnEnter = true;
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      activeMachine = m2!;

      await serializer.decode(
        m2,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      await m2.settled.timeout(const Duration(seconds: 1));

      expect(await goFuture, isTrue);
      expect(m2.isHandlingEvent, isFalse);
      expect(m2.getState('s2')!.isActive, isTrue);
      expect(m2.getState('s1')!.isActive, isFalse);
      expect(m2.getState('s1_a')!.isActive, isFalse);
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

  test('decode throws StateError on a stopped machine', () async {
    final blueprint = MachineBlueprint<String, String>(
      name: 'DecodeStoppedTest',
      root: .composite(
        id: 'root',
        initial: 'a',
        children: [.composite(id: 'a')],
      ),
    );

    final (m1, errors) = blueprint.compile();
    expect(errors, isEmpty);
    m1!.start();
    final json = await serializer.encode(m1);
    expect(m1.stop(), isTrue);

    await expectLater(
      serializer.decode(
        m1,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      ),
      throwsStateError,
    );
  });

  test('decode throws StateError on a terminated machine', () async {
    final blueprint = MachineBlueprint<String, String>(
      name: 'DecodeTerminatedTest',
      root: .composite(
        id: 'root',
        initial: 'a',
        children: [
          .composite(
            id: 'a',
            on: {'die': .to(target: 't')},
          ),
          .terminate(id: 't'),
        ],
      ),
    );

    final (m1, errors) = blueprint.compile();
    expect(errors, isEmpty);
    m1!.start();
    final json = await serializer.encode(m1);
    expect(await m1.handle('die'), isTrue);
    expect(m1.isRunning, isFalse);

    await expectLater(
      serializer.decode(
        m1,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      ),
      throwsStateError,
    );
  });

  test(
    'encode, stop, compile new Machine, and decode restores full state',
    () async {
      var deferredHandled = 0;
      final blueprint = MachineBlueprint<String, String>(
        name: 'SerializeStopRehydrateTest',
        root: .composite(
          id: 'root',
          initial: 'work',
          children: [
            .composite(
              id: 'work',
              initial: 'step1',
              on: {'pause': .to(target: 'paused')},
              children: [
                .composite(
                  id: 'step1',
                  on: {'advance': .to(target: 'step2')},
                ),
                .composite(id: 'step2', defer: {'later'}),
              ],
            ),
            .composite(
              id: 'paused',
              on: {
                'resume': .to(target: 'work', history: .shallow),
                'later': .to(action: (_, _) => deferredHandled++),
              },
            ),
          ],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      m1!.start();
      expect(await m1.handle('advance'), isTrue);
      expect(await m1.handle('later'), isTrue);
      expect(m1.getState('step2')!.isActive, isTrue);

      final json = await m1.serializer.encode(m1);
      expect(m1.stop(), isTrue);
      expect(m1.isRunning, isFalse);
      expect(m1.getState('step2')!.isActive, isFalse);
      expect(m1.start(), isFalse);

      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      await m2!.serializer.decode(
        m2,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );

      expect(m2.isRunning, isTrue);
      expect(m2.getState('step2')!.isActive, isTrue);

      // Pausing replays the restored deferred event in 'paused'.
      expect(await m2.handle('pause'), isTrue);
      await m2.settled.timeout(const Duration(seconds: 1));
      expect(deferredHandled, 1);

      // Resuming with shallow history returns to 'step2'.
      expect(await m2.handle('resume'), isTrue);
      expect(m2.getState('step2')!.isActive, isTrue);
    },
  );

  test(
    'stop called inside entry during decode skips un-awakened descendants and closes onSettled',
    () async {
      final log = <String>[];
      var stopOnEnter = false;
      late Machine<String, String> activeMachine;

      final blueprint = MachineBlueprint<String, String>(
        name: 'DecodeStopInEntryTest',
        root: .composite(
          id: 'root',
          initial: 's1',
          children: [
            .composite(
              id: 's1',
              initial: 's1_a',
              entry: () {
                log.add('s1:enter');
                if (stopOnEnter) {
                  expect(activeMachine.stop(), isTrue);
                }
              },
              exit: () => log.add('s1:exit'),
              children: [
                .composite(
                  id: 's1_a',
                  entry: () => log.add('s1_a:enter'),
                  exit: () => log.add('s1_a:exit'),
                ),
              ],
            ),
          ],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      activeMachine = m1!;
      m1.start();
      final json = await serializer.encode(m1);
      m1.stop();

      log.clear();
      stopOnEnter = true;
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      activeMachine = m2!;

      var settledCount = 0;
      final done = Completer<void>();
      final sub = m2.onSettled.listen(
        (_) => settledCount++,
        onDone: done.complete,
      );

      await serializer.decode(
        m2,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      await done.future.timeout(const Duration(seconds: 1));
      await sub.cancel();

      expect(settledCount, 1);
      expect(m2.isRunning, isFalse);
      expect(m2.isHandlingEvent, isFalse);
      expect(m2.root.isActive, isFalse);
      expect(m2.getState('s1')!.isActive, isFalse);
      expect(m2.getState('s1_a')!.isActive, isFalse);
      expect(log, ['s1:enter', 's1:exit']);
      expect(m2.start(), isFalse);
    },
  );

  test(
    'stop called inside parallel region entry during decode skips un-awakened sibling region',
    () async {
      final log = <String>[];
      var stopOnEnter = false;
      late Machine<String, String> activeMachine;

      final blueprint = MachineBlueprint<String, String>(
        name: 'DecodeStopParallelTest',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              entry: () => log.add('p:enter'),
              exit: () => log.add('p:exit'),
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1_a',
                  entry: () {
                    log.add('r1:enter');
                    if (stopOnEnter) {
                      expect(activeMachine.stop(), isTrue);
                    }
                  },
                  exit: () => log.add('r1:exit'),
                  children: [
                    .composite(
                      id: 'r1_a',
                      entry: () => log.add('r1_a:enter'),
                      exit: () => log.add('r1_a:exit'),
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2_a',
                  entry: () => log.add('r2:enter'),
                  exit: () => log.add('r2:exit'),
                  children: [
                    .composite(
                      id: 'r2_a',
                      entry: () => log.add('r2_a:enter'),
                      exit: () => log.add('r2_a:exit'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      activeMachine = m1!;
      m1.start();
      final json = await serializer.encode(m1);
      m1.stop();

      log.clear();
      stopOnEnter = true;
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      activeMachine = m2!;

      await serializer.decode(
        m2,
        json,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );

      expect(m2.isRunning, isFalse);
      expect(m2.isHandlingEvent, isFalse);
      expect(log, ['p:enter', 'r1:enter', 'r1:exit', 'p:exit']);
    },
  );

  test(
    'decode halts machine and drains queued events when entry throws',
    () async {
      var throwOnEnter = false;
      late Machine<String, String> activeMachine;
      late Future<bool> goFuture;

      final blueprint = MachineBlueprint<String, String>(
        name: 'DecodeThrowTest',
        root: .composite(
          id: 'root',
          initial: 's1',
          entry: () {
            if (throwOnEnter) {
              goFuture = activeMachine.handle('go');
            }
          },
          on: {'go': .to(target: 's2')},
          children: [
            .composite(
              id: 's1',
              entry: () {
                if (throwOnEnter) throw StateError('wake failed');
              },
            ),
            .composite(id: 's2'),
          ],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      activeMachine = m1!;
      m1.start();
      final json = await serializer.encode(m1);
      m1.stop();

      throwOnEnter = true;
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      activeMachine = m2!;

      await expectLater(
        serializer.decode(
          m2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsStateError,
      );

      expect(m2.isRunning, isFalse);
      expect(m2.isHandlingEvent, isFalse);
      expect(m2.root.isActive, isFalse);
      expect(m2.getState('s1')!.isActive, isFalse);
      expect(await goFuture, isFalse);
      expect(await m2.handle('go'), isFalse);
    },
  );

  test(
    'decode stays backwards compatible with v2 snapshots missing active on ParallelState',
    () async {
      final log = <String>[];
      final blueprint = MachineBlueprint<String, String>(
        name: 'V2ParallelSnapshotCompat',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              entry: () => log.add('p:enter'),
              exit: () => log.add('p:exit'),
              on: {'leave': .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1_a',
                  children: [
                    .composite(
                      id: 'r1_a',
                      on: {'step': .to(target: 'r1_b')},
                    ),
                    .composite(id: 'r1_b', entry: () => log.add('r1_b:enter')),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2_a',
                  children: [.composite(id: 'r2_a')],
                ),
              ],
            ),
            .composite(id: 'done', entry: () => log.add('done:enter')),
          ],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      m1!.start();
      final encoded = await serializer.encode(m1);
      m1.stop();

      // Simulate a v2.x snapshot where ParallelState._enter omitted isActive.
      final snapshot = json.decode(encoded) as Map<String, Object?>;
      final states = snapshot['states'] as List<Object?>;
      for (final entry in states) {
        final stateMap = entry as Map<String, Object?>;
        if (stateMap['id'] == 'p') {
          stateMap.remove('active');
        }
      }

      log.clear();
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      await serializer.decode(
        m2!,
        json.encode(snapshot),
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );

      expect(m2.getState('p')!.isActive, isTrue);
      expect(m2.getState('r1_a')!.isActive, isTrue);
      expect(m2.getState('r2_a')!.isActive, isTrue);

      // Events still route into regions and transitions out of p exit cleanly.
      expect(await m2.handle('step'), isTrue);
      expect(m2.getState('r1_b')!.isActive, isTrue);
      expect(await m2.handle('leave'), isTrue);
      expect(m2.getState('p')!.isActive, isFalse);
      expect(m2.getState('done')!.isActive, isTrue);
      expect(log, ['p:enter', 'r1_b:enter', 'p:exit', 'done:enter']);
    },
  );

  test(
    'failed decode on missing state with ignoreFingerPrint rolls back mutations',
    () async {
      final log = <String>[];
      final bp1 = MachineBlueprint<String, String>(
        name: 'PartialDecode',
        root: .composite(
          id: 'root',
          initial: 'a',
          entry: () => log.add('enter:root'),
          children: [
            .composite(id: 'a', defer: {'e1'}, entry: () => log.add('enter:a')),
            .composite(id: 'removed_state'),
          ],
        ),
      );
      final bp2 = MachineBlueprint<String, String>(
        name: 'PartialDecode',
        root: .composite(
          id: 'root',
          initial: 'a',
          entry: () => log.add('enter:root'),
          children: [
            .composite(id: 'a', defer: {'e1'}, entry: () => log.add('enter:a')),
          ],
        ),
      );

      final (m1, errors1) = bp1.compile();
      expect(errors1, isEmpty);
      m1!.start();
      await m1.handle('e1');
      final snapshot = await m1.serializer.encode(m1);
      log.clear();

      final (m2, errors2) = bp2.compile();
      expect(errors2, isEmpty);
      await expectLater(
        m2!.serializer.decode(
          m2,
          snapshot,
          ignoreFingerPrint: true,
          stateFactory: (v) => v as String,
          eventFactory: (v) => v as String,
          dataFactory: (v) => v,
        ),
        throwsA(isA<MissingStateError<String>>()),
      );

      expect(m2.isRunning, isFalse);
      expect(m2.root.isActive, isFalse);
      expect(m2.getState('a')!.isActive, isFalse);
      expect(m2.start(), isTrue);
      expect(log, ['enter:root', 'enter:a']);
    },
  );

  test(
    'decode rejects malformed activeId, historyId, deferrals, and nextEventId with FormatException',
    () async {
      final log = <String>[];
      final blueprint = MachineBlueprint<String, String>(
        name: 'ValidationSnapshot',
        root: .composite(
          id: 'root',
          initial: 'a',
          entry: () => log.add('enter:root'),
          children: [
            .composite(
              id: 'a',
              initial: 'a1',
              defer: {'e1'},
              entry: () => log.add('enter:a'),
              on: {'choose': .to(target: 'c')},
              children: [
                .composite(id: 'a1', entry: () => log.add('enter:a1')),
              ],
            ),
            .composite(id: 'b'),
            .choice(
              id: 'c',
              defaultTransition: .to(target: 'b'),
            ),
          ],
        ),
      );

      final (m1, errors) = blueprint.compile();
      expect(errors, isEmpty);
      m1!.start();
      await m1.handle('e1');
      final baseSnapshot = await m1.serializer.encode(m1);

      Future<void> expectRejected(
        void Function(Map<String, Object?> map) mutate,
      ) async {
        final map = json.decode(baseSnapshot) as Map<String, Object?>;
        mutate(map);
        log.clear();
        final (m2, compileErrors) = blueprint.compile();
        expect(compileErrors, isEmpty);
        await expectLater(
          m2!.serializer.decode(
            m2,
            json.encode(map),
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsFormatException,
        );
        // Machine remains completely unmutated so fallback start() works cleanly.
        expect(m2.isRunning, isFalse);
        expect(m2.root.isActive, isFalse);
        expect(m2.getState('a')!.isActive, isFalse);
        expect(m2.start(), isTrue);
        expect(log, ['enter:root', 'enter:a', 'enter:a1']);
      }

      Map<String, Object?> stateEntry(Map<String, Object?> map, String id) {
        final states = map['states'] as List<Object?>;
        for (final entry in states) {
          final stateMap = entry as Map<String, Object?>;
          if (stateMap['id'] == id) return stateMap;
        }
        throw StateError('Missing state $id');
      }

      // Self-cycle activeId (would cause StackOverflowError without validation).
      await expectRejected((map) {
        stateEntry(map, 'root')['activeId'] = 'root';
      });

      // Non-child activeId (grandchild instead of direct child).
      await expectRejected((map) {
        stateEntry(map, 'root')['activeId'] = 'a1';
      });

      // Non-child historyId.
      await expectRejected((map) {
        stateEntry(map, 'root')['historyId'] = 'a1';
      });

      // Non-composite activeId pointing to a ChoiceState.
      await expectRejected((map) {
        stateEntry(map, 'root')['activeId'] = 'c';
      });

      // Non-int entry in deferrals list.
      await expectRejected((map) {
        stateEntry(map, 'a')['deferrals'] = ['not-an-int'];
      });

      // Non-int nextEventId.
      await expectRejected((map) {
        map['nextEventId'] = 'not-an-int';
      });
    },
  );

  test(
    'decode runs synchronously so concurrent decode rejects and stop is not resurrected',
    () async {
      var enterCount = 0;
      final blueprint = MachineBlueprint<String, String>(
        name: 'SyncDecodeTest',
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [.composite(id: 'a', entry: () => enterCount++)],
        ),
      );

      final (m1, errors1) = blueprint.compile();
      expect(errors1, isEmpty);
      m1!.start();
      final snapshot = await m1.serializer.encode(m1);

      // Concurrent decode calls: first succeeds synchronously, second throws StateError.
      enterCount = 0;
      final (m2, errors2) = blueprint.compile();
      expect(errors2, isEmpty);
      final first = m2!.serializer.decode(
        m2,
        snapshot,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      final second = m2.serializer.decode(
        m2,
        snapshot,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      final secondExpectation = expectLater(second, throwsStateError);
      await first;
      await secondExpectation;
      expect(enterCount, 1);

      // Stopping right after calling decode cannot be resurrected when awaiting decode.
      final (m3, errors3) = blueprint.compile();
      expect(errors3, isEmpty);
      final decodeFuture = m3!.serializer.decode(
        m3,
        snapshot,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      expect(m3.start(), isFalse);
      expect(m3.stop(), isTrue);
      await decodeFuture;
      expect(m3.isRunning, isFalse);
    },
  );
}
