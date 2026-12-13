import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

enum _StateId {
  root,
  s1,
  s2,
  end;

  const _StateId();

  String toJson() => name;
}

enum _EventId {
  toS2,
  deferMe,
  finish;

  const _EventId();

  String toJson() => name;
}

class _CustomData {
  final String message;
  _CustomData(this.message);
  Map<String, dynamic> toJson() => {'msg': message};

  @override
  bool operator ==(Object other) =>
      other is _CustomData && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'CustomData($message)';
}

class _EventObserver<S, E> extends MachineObserver<S, E> {
  final void Function(Machine<S, E> m, E event, Object? data) eventHandling;

  _EventObserver({required this.eventHandling});

  @override
  void onEventHandling(Machine<S, E> machine, E event, Object? data) {
    eventHandling(machine, event, data);
  }
}

void main() {
  group('Serializer', () {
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
      final machineSerializer = m1.serializer;
      final json = await machineSerializer.encode(m1);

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
      () {
        fakeAsync((async) {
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

          final (m1, errors1) = blueprint.compile();
          expect(errors1, isEmpty);
          activeMachine = m1!;
          m1.start();
          final json = async.resolve(serializer.encode(m1));

          log.clear();
          triggerOnEnter = true;
          final (m2, errors2) = blueprint.compile();
          expect(errors2, isEmpty);
          activeMachine = m2!;

          async.resolve(
            serializer.decode(
              m2,
              json,
              stateFactory: (id) => id as String,
              eventFactory: (e) => e as String,
              dataFactory: (d) => d,
            ),
          );
          async.resolve(m2.settled);

          expect(async.resolve(goFuture), isTrue);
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
        });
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
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Cannot decode into a stopped machine "DecodeStoppedTest"; '
                'compile a fresh Machine from the blueprint to restore a '
                'snapshot.',
          ),
        ),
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
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Cannot decode into a stopped machine "DecodeTerminatedTest"; '
                'compile a fresh Machine from the blueprint to restore a '
                'snapshot.',
          ),
        ),
      );
    });

    test(
      'encode, stop, compile new Machine, and decode restores full state',
      () {
        fakeAsync((async) {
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
          expect(async.resolve(m1.handle('advance')), isTrue);
          expect(async.resolve(m1.handle('later')), isTrue);
          expect(m1.getState('step2')!.isActive, isTrue);

          final json = async.resolve(m1.serializer.encode(m1));
          expect(m1.stop(), isTrue);
          expect(m1.isRunning, isFalse);
          expect(m1.getState('step2')!.isActive, isFalse);
          expect(m1.start(), isFalse);

          final (m2, errors2) = blueprint.compile();
          expect(errors2, isEmpty);
          async.resolve(
            m2!.serializer.decode(
              m2,
              json,
              stateFactory: (id) => id as String,
              eventFactory: (e) => e as String,
              dataFactory: (d) => d,
            ),
          );

          expect(m2.isRunning, isTrue);
          expect(m2.getState('step2')!.isActive, isTrue);

          // Pausing replays the restored deferred event in 'paused'.
          expect(async.resolve(m2.handle('pause')), isTrue);
          async.resolve(m2.settled);
          expect(deferredHandled, 1);

          // Resuming with shallow history returns to 'step2'.
          expect(async.resolve(m2.handle('resume')), isTrue);
          expect(m2.getState('step2')!.isActive, isTrue);
        });
      },
    );

    test(
      'stop called inside entry during decode skips un-awakened descendants and closes onSettled',
      () {
        fakeAsync((async) {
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
          final json = async.resolve(serializer.encode(m1));
          m1.stop();

          log.clear();
          stopOnEnter = true;
          final (m2, errors2) = blueprint.compile();
          expect(errors2, isEmpty);
          activeMachine = m2!;

          var settledCount = 0;
          final done = Completer<void>();
          m2.onSettled.listen((_) => settledCount++, onDone: done.complete);

          async.resolve(
            serializer.decode(
              m2,
              json,
              stateFactory: (id) => id as String,
              eventFactory: (e) => e as String,
              dataFactory: (d) => d,
            ),
          );
          async.resolve(done.future);

          expect(settledCount, 1);
          expect(m2.isRunning, isFalse);
          expect(m2.isHandlingEvent, isFalse);
          expect(m2.root.isActive, isFalse);
          expect(m2.getState('s1')!.isActive, isFalse);
          expect(m2.getState('s1_a')!.isActive, isFalse);
          expect(log, ['s1:enter', 's1:exit']);
          expect(m2.start(), isFalse);
        });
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
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('r1_b:enter'),
                      ),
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
              .composite(
                id: 'a',
                defer: {'e1'},
                entry: () => log.add('enter:a'),
              ),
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
              .composite(
                id: 'a',
                defer: {'e1'},
                entry: () => log.add('enter:a'),
              ),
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
        final secondExpectation = expectLater(
          second,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Cannot decode into a running machine "SyncDecodeTest"; '
                  'compile a fresh, unstarted Machine from the blueprint to '
                  'restore a snapshot.',
            ),
          ),
        );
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
  });

  group('Serializer Factories', () {
    late Serializer<_StateId, _EventId> serializer;

    setUp(() {
      serializer = Serializer<_StateId, _EventId>();
    });

    Machine<_StateId, _EventId> createMachine({
      MachineObserver<_StateId, _EventId>? observer,
    }) {
      final blueprint = MachineBlueprint<_StateId, _EventId>(
        name: 'FactoryTestMachine',
        root: .composite(
          id: _StateId.root,
          initial: _StateId.s1,
          children: [
            .composite(
              id: _StateId.s1,
              defer: {_EventId.deferMe},
              on: {_EventId.toS2: .to(target: _StateId.s2)},
            ),
            .composite(
              id: _StateId.s2,
              on: {_EventId.finish: .to(target: _StateId.end)},
            ),
            .finish(id: _StateId.end),
          ],
        ),
      );
      final (machine, errors) = blueprint.compile(observer: observer);
      if (errors.isNotEmpty) {
        fail('Failed to compile machine: $errors');
      }
      return machine!;
    }

    test('Hydrates enum states, enum events, and complex data', () async {
      final m1 = createMachine();
      m1.start();

      // Defer an event with custom data
      final customData = _CustomData('Hello HSM');
      await m1.handle(_EventId.deferMe, customData);

      // Defer an event with raw bytes (base64)
      final rawBytes = Uint8List.fromList([1, 2, 3, 4]);
      await m1.handle(_EventId.deferMe, base64Encode(rawBytes));

      final json = await serializer.encode(m1);

      // Create a fresh machine to decode into
      final handledEvents = <(_EventId, Object?)>[];
      final observer = _EventObserver<_StateId, _EventId>(
        eventHandling: (m, e, d) {
          handledEvents.add((e, d));
        },
      );

      final m2 = createMachine(observer: observer);

      await serializer.decode(
        m2,
        json,
        stateFactory: (obj) => _StateId.values.byName(obj as String),
        eventFactory: (obj) => _EventId.values.byName(obj as String),
        dataFactory: (obj) {
          if (obj is Map<String, dynamic> && obj.containsKey('msg')) {
            return _CustomData(obj['msg'] as String);
          }
          if (obj is String && obj.length == 8) {
            try {
              return base64Decode(obj);
            } catch (_) {}
          }
          return obj;
        },
      );

      // Hydrated and running.
      expect(m2.isRunning, isTrue);
      m2.start();
      await m2.settled;

      expect(m2.stateString, contains('s1'));
      handledEvents.clear();

      // Transition to s2 to trigger replay of deferred events
      await m2.handle(_EventId.toS2);
      expect(m2.stateString, contains('s2'));

      // Wait for replayed events to settle
      await m2.settled;

      // We expect: toS2, then the two deferred events replayed
      expect(handledEvents.length, equals(3));
      expect(handledEvents[0].$1, equals(_EventId.toS2));
      expect(handledEvents[1].$1, equals(_EventId.deferMe));
      expect(handledEvents[1].$2, isA<_CustomData>());
      expect((handledEvents[1].$2 as _CustomData).message, equals('Hello HSM'));

      expect(handledEvents[2].$1, equals(_EventId.deferMe));
      expect(handledEvents[2].$2, isA<Uint8List>());
      expect(handledEvents[2].$2 as Uint8List, equals(rawBytes));
    });

    test('dataFactory with null data', () async {
      final m1 = createMachine();
      m1.start();
      await m1.handle(_EventId.deferMe, null);

      final json = await serializer.encode(m1);
      final handledEvents = <(_EventId, Object?)>[];
      final observer = _EventObserver<_StateId, _EventId>(
        eventHandling: (m, e, d) {
          handledEvents.add((e, d));
        },
      );
      final m2 = createMachine(observer: observer);

      await serializer.decode(
        m2,
        json,
        stateFactory: (obj) => _StateId.values.byName(obj as String),
        eventFactory: (obj) => _EventId.values.byName(obj as String),
        dataFactory: (obj) =>
            fail('dataFactory should not be called for null data: $obj'),
      );

      expect(m2.isRunning, isTrue);
      expect(m2.getState(_StateId.s1)?.isActive, isTrue);

      await m2.settled;
      handledEvents.clear();

      expect(await m2.handle(_EventId.toS2), isTrue);
      await m2.settled;

      expect(m2.getState(_StateId.s2)?.isActive, isTrue);
      expect(
        handledEvents,
        equals([(_EventId.toS2, null), (_EventId.deferMe, null)]),
      );
    });
  });

  group('Fingerprint exceptions', () {
    late Serializer<String, String> serializer;

    setUp(() {
      serializer = Serializer<String, String>();
    });

    Machine<String, String> createMachine({
      String name = 'TestMachine',
      List<BasicBlueprint<String, String>> children = const [],
      String? initial,
    }) {
      final blueprint = MachineBlueprint<String, String>(
        name: name,
        root: .composite(id: 'root', initial: initial, children: children),
      );
      final (machine, errors) = blueprint.compile();
      if (errors.isNotEmpty) {
        fail('Failed to compile machine: $errors');
      }
      return machine!;
    }

    test('Basic machine fingerprint checks', () async {
      final machine1 = createMachine(name: 'MachineA')..start();
      final json = await serializer.encode(machine1);
      final machine2 = createMachine(name: 'MachineA');
      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        completes,
      );
    });

    test('Machine name change causes fingerprint mismatch', () async {
      final machine1 = createMachine(name: 'MachineA')..start();
      final json = await serializer.encode(machine1);
      final machine2 = createMachine(name: 'MachineB');

      expect(
        () => serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(
          isA<FingerprintException>()
              .having(
                (e) => e.stored,
                'stored',
                'd8f3794a04937eff15193dadab5743dc05b5bb14',
              )
              .having(
                (e) => e.calculated,
                'calculated',
                '08c98356401db855475939e2a2dc2bd0f4cf7b2d',
              )
              .having(
                (e) => '$e',
                'toString',
                'FingerprintException: stored fingerprint '
                    '(d8f3794a04937eff15193dadab5743dc05b5bb14) does not match '
                    'machine fingerprint '
                    '(08c98356401db855475939e2a2dc2bd0f4cf7b2d). The blueprint '
                    'structure (name, states, parents, types, or deferrals) '
                    'changed since encoding; pass ignoreFingerPrint: true to '
                    'migrate if compatible.',
              ),
        ),
      );
    });

    test('State name (ID) change causes fingerprint mismatch', () async {
      final machine1 = createMachine(children: [.composite(id: 'StateA')])
        ..start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(children: [.composite(id: 'StateB')]);

      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('Deleting and merging states causes fingerprint mismatch', () async {
      final machine1 = createMachine(
        children: [
          .composite(id: 'A'),
          .composite(id: 'B'),
        ],
      )..start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(children: [.composite(id: 'AB')]);

      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('State type change causes fingerprint mismatch', () async {
      final machine1 = createMachine(children: [.composite(id: 'StateA')])
        ..start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(children: [.finish(id: 'StateA')]);

      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('Deferrals change causes fingerprint mismatch', () async {
      final machine1 = createMachine(
        children: [
          .composite(id: 'StateA', defer: {'Event1'}),
        ],
      )..start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(
        children: [
          .composite(id: 'StateA', defer: {'Event2'}),
        ],
      );

      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('Adding/removing a deferral causes fingerprint mismatch', () async {
      final machine1 = createMachine(
        children: [
          .composite(id: 'StateA', defer: {'Event1'}),
        ],
      )..start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(
        children: [
          .composite(id: 'StateA', defer: {'Event1', 'Event2'}),
        ],
      );

      expect(
        serializer.decode(
          machine2,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('Missing fingerprint in JSON causes mismatch', () async {
      final machine = createMachine();
      final snapshot = {
        'name': machine.name,
        'nextEventId': 0,
        'states': <Object?>[],
        'deferred': <Object?>[],
      };
      final json = jsonEncode(snapshot);

      expect(
        serializer.decode(
          machine,
          json,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('ignoreFingerPrint: true bypasses check', () async {
      final machine1 = createMachine(
        name: 'MachineA',
        initial: 'StateA',
        children: [
          .composite(id: 'StateA'),
          .composite(id: 'StateB'),
        ],
      );
      machine1.start();
      final json = await serializer.encode(machine1);

      final machine2 = createMachine(
        name: 'MachineB',
        initial: 'StateB',
        children: [
          .composite(id: 'StateA'),
          .composite(id: 'StateB'),
        ],
      );

      await serializer.decode(
        machine2,
        json,
        ignoreFingerPrint: true,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );

      expect(machine2.isRunning, isTrue);
      expect(machine2.getState('root')?.isActive, isTrue);
      expect(machine2.getState('StateA')?.isActive, isTrue);
      expect(machine2.getState('StateB')?.isActive, isFalse);
      expect(machine2.stateString, equals('State(root)/State(StateA)'));
    });

    test(
      'Hydration fails if state is missing from machine (corrupted JSON)',
      () async {
        final machine1 = createMachine(children: [.composite(id: 'state_a')])
          ..start();
        final json = await serializer.encode(machine1);

        // Manually corrupt the JSON by changing 'state_a' to 'STATE_A'.
        // This bypasses the fingerprint check because the machine structure
        // (machine2) still matches the fingerprint in the JSON, but the
        // data itself is now inconsistent.
        final corruptedJson = json.replaceFirst('"state_a"', '"STATE_A"');

        final machine2 = createMachine(children: [.composite(id: 'state_a')]);

        expect(
          () => serializer.decode(
            machine2,
            corruptedJson,
            stateFactory: (id) => id as String,
            eventFactory: (e) => e as String,
            dataFactory: (d) => d,
          ),
          throwsA(isA<MissingStateError<String>>()),
        );
      },
    );

    test('Reparenting a state causes fingerprint mismatch', () async {
      final bp1 = MachineBlueprint<String, String>(
        name: 'ReparentTest',
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              children: [.composite(id: 's1')],
            ),
            .composite(id: 'b'),
          ],
        ),
      );
      final bp2 = MachineBlueprint<String, String>(
        name: 'ReparentTest',
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(id: 'a'),
            .composite(
              id: 'b',
              children: [.composite(id: 's1')],
            ),
          ],
        ),
      );

      final (m1, e1) = bp1.compile();
      expect(e1, isEmpty);
      m1!.start();
      final encoded = await serializer.encode(m1);

      final (m2, e2) = bp2.compile();
      expect(e2, isEmpty);
      await expectLater(
        serializer.decode(
          m2!,
          encoded,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });
  });

  group('Serializer state integrity, strict validation, and BFS awakening', () {
    late Serializer<String, String> serializer;

    setUp(() {
      serializer = const Serializer<String, String>();
    });

    test(
      'exited nested ParallelState omits activeId/historyId and does not resurrect on decode',
      () async {
        final entered = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          name: 'NestedParallelExit',
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                entry: () => entered.add('outerP'),
                on: {'leave': .to(target: 'outside')},
                children: [
                  .composite(id: 'r1'),
                  .parallel(
                    id: 'innerP',
                    entry: () => entered.add('innerP'),
                    children: [
                      .composite(id: 'ir1'),
                      .composite(id: 'ir2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside', entry: () => entered.add('outside')),
            ],
          ),
        );

        final (m1, e1) = blueprint.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('leave'), isTrue);
        expect(m1.getState('outside')!.isActive, isTrue);
        expect(m1.getState('outerP')!.isActive, isFalse);
        expect(m1.getState('innerP')!.isActive, isFalse);

        final encoded = await serializer.encode(m1);
        final decodedMap = json.decode(encoded) as Map<String, Object?>;
        final states = (decodedMap['states'] as List<Object?>)
            .cast<Map<String, Object?>>();
        final outerEntry = states.firstWhere((s) => s['id'] == 'outerP');
        expect(outerEntry.containsKey('activeId'), isFalse);
        expect(outerEntry.containsKey('historyId'), isFalse);

        // Decode clean snapshot.
        entered.clear();
        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        await serializer.decode(
          m2!,
          encoded,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );
        expect(m2.getState('outside')!.isActive, isTrue);
        expect(m2.getState('outerP')!.isActive, isFalse);
        expect(m2.getState('innerP')!.isActive, isFalse);
        expect(entered, ['outside']);

        // Also simulate a legacy v2.x snapshot containing stale activeId/historyId
        // on exited outerP: decode must ignore them and not resurrect innerP.
        outerEntry['activeId'] = 'innerP';
        outerEntry['historyId'] = 'innerP';
        entered.clear();
        final (m3, e3) = blueprint.compile();
        expect(e3, isEmpty);
        await serializer.decode(
          m3!,
          json.encode(decodedMap),
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );
        expect(m3.getState('outside')!.isActive, isTrue);
        expect(m3.getState('outerP')!.isActive, isFalse);
        expect(m3.getState('innerP')!.isActive, isFalse);
        expect(entered, ['outside']);
      },
    );

    test(
      'encode throws StateError when machine is unstarted, stopped, or stopped mid-settle',
      () async {
        late Machine<String, String> m3;
        final blueprint = MachineBlueprint<String, String>(
          name: 'EncodeStateError',
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                on: {
                  'step': .to(action: (_, _) => unawaited(m3.handle('halt'))),
                  'halt': .to(action: (_, _) => m3.stop()),
                },
              ),
            ],
          ),
        );

        final (unstarted, e1) = blueprint.compile();
        expect(e1, isEmpty);
        await expectLater(
          serializer.encode(unstarted!),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Cannot encode machine "EncodeStateError" before start() or '
                  'Serializer.decode() has been called.',
            ),
          ),
        );

        final (stopped, e2) = blueprint.compile();
        expect(e2, isEmpty);
        stopped!.start();
        stopped.stop();
        await expectLater(
          serializer.encode(stopped),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Cannot encode machine "EncodeStateError" after it has stopped '
                  'or terminated.',
            ),
          ),
        );

        final (stopping, e3) = blueprint.compile();
        expect(e3, isEmpty);
        m3 = stopping!;
        m3.start();
        // 'step' runs synchronously and queues 'halt' for the next microtask,
        // so m3 is still running when encode() begins waiting on m3.settled.
        final handleFuture = m3.handle('step');
        expect(m3.isRunning, isTrue);
        final encodeFuture = serializer.encode(m3);
        await expectLater(
          encodeFuture,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Cannot encode machine "EncodeStateError" because it stopped or '
                  'terminated while waiting to settle.',
            ),
          ),
        );
        await handleFuture;
      },
    );

    test(
      'decode throws FormatException on malformed states, deferred, dangling IDs, and invalid active trees',
      () async {
        final blueprint = MachineBlueprint<String, String>(
          name: 'StrictDecodeValidation',
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                initial: 'a1',
                defer: {'e1'},
                children: [.composite(id: 'a1')],
              ),
              .composite(id: 'b'),
            ],
          ),
        );

        final (m1, e1) = blueprint.compile();
        expect(e1, isEmpty);
        m1!.start();
        await m1.handle('e1');
        final baseSnapshot = await serializer.encode(m1);

        Future<void> expectRejected(
          void Function(Map<String, Object?> map) mutate,
        ) async {
          final map = json.decode(baseSnapshot) as Map<String, Object?>;
          mutate(map);
          final (m2, e2) = blueprint.compile();
          expect(e2, isEmpty);
          await expectLater(
            serializer.decode(
              m2!,
              json.encode(map),
              stateFactory: (id) => id as String,
              eventFactory: (e) => e as String,
              dataFactory: (d) => d,
            ),
            throwsFormatException,
          );
          expect(m2.isRunning, isFalse);
          expect(m2.root.isActive, isFalse);
        }

        Map<String, Object?> stateEntry(Map<String, Object?> map, String id) {
          final states = map['states'] as List<Object?>;
          for (final entry in states) {
            final stateMap = entry as Map<String, Object?>;
            if (stateMap['id'] == id) return stateMap;
          }
          throw StateError('Missing state $id');
        }

        // Non-List states.
        await expectRejected((map) => map['states'] = 'not-a-list');

        // Non-Map state entry.
        await expectRejected((map) => map['states'] = ['not-a-map']);

        // Non-List deferred.
        await expectRejected((map) => map['deferred'] = 'not-a-list');

        // Malformed deferred entry.
        await expectRejected(
          (map) => map['deferred'] = [
            {'id': 'bad'},
          ],
        );

        // Non-List deferrals field on a state.
        await expectRejected(
          (map) => stateEntry(map, 'a')['deferrals'] = 'bad',
        );

        // Dangling deferral ID missing from eventPool.
        await expectRejected((map) {
          map['deferred'] = <Object?>[];
          stateEntry(map, 'a')['deferrals'] = [999];
        });

        // Inactive root.
        await expectRejected((map) {
          stateEntry(map, 'root').remove('active');
          stateEntry(map, 'root').remove('activeId');
          stateEntry(map, 'a').remove('active');
          stateEntry(map, 'a').remove('activeId');
          stateEntry(map, 'a1').remove('active');
        });

        // Active child under inactive parent.
        await expectRejected((map) {
          stateEntry(map, 'a').remove('active');
          stateEntry(map, 'a').remove('activeId');
          stateEntry(map, 'root').remove('activeId');
        });

        // Multiple active children under one composite state.
        await expectRejected((map) {
          stateEntry(map, 'b')['active'] = true;
        });
      },
    );

    test(
      '40 parallel regions awaken in exact declaration order via BFS',
      () async {
        final entered = <String>[];
        final regionIds = [for (var i = 0; i < 40; i++) 'r$i'];

        final blueprint = MachineBlueprint<String, String>(
          name: 'FortyRegions',
          root: .parallel(
            id: 'root',
            children: [
              for (final id in regionIds)
                .composite(id: id, entry: () => entered.add(id)),
            ],
          ),
        );

        final (m1, e1) = blueprint.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(entered, regionIds);

        final encoded = await serializer.encode(m1);

        entered.clear();
        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        await serializer.decode(
          m2!,
          encoded,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );

        expect(entered, regionIds);
      },
    );

    test(
      'decodes checked-in v2.4.0 composite and parallel snapshots under '
      'default fingerprint verification and re-encodes with 3.0.0 fingerprint',
      () async {
        // 1. Authentic v2.4.0 composite snapshot (SHA-1 without parent IDs or
        // 0x01 per-state terminators).
        const legacyCompositeFingerprint =
            '12a4abec9f7bf2a8807d8a986d92585679565a23';
        const legacyCompositeJson =
            '{"name":"LegacyComposite","nextEventId":1,"states":['
            '{"id":"a"},'
            '{"id":"b","active":true,"deferrals":[0]},'
            '{"id":"root","active":true,"activeId":"b","historyId":"b"}'
            '],"deferred":['
            '{"id":0,"event":"hold","data":"payload","handled":false}'
            '],"fingerprint":"$legacyCompositeFingerprint"}';

        final handledData = <Object?>[];
        final compositeBp = MachineBlueprint<String, String>(
          name: 'LegacyComposite',
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                defer: {'hold'},
                on: {
                  'go': .to(target: 'b'),
                  'hold': .to(action: (_, d) => handledData.add(d)),
                },
              ),
              .composite(
                id: 'b',
                defer: {'hold'},
                on: {'leave': .to(target: 'a')},
              ),
            ],
          ),
        );

        final (mComp, eComp) = compositeBp.compile();
        expect(eComp, isEmpty);
        await serializer.decode(
          mComp!,
          legacyCompositeJson,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );
        expect(mComp.getState('b')!.isActive, isTrue);

        final upgradedCompJson = await serializer.encode(mComp);
        final upgradedCompMap =
            json.decode(upgradedCompJson) as Map<String, Object?>;
        expect(
          upgradedCompMap['fingerprint'],
          isNot(equals(legacyCompositeFingerprint)),
        );

        // Leaving b replays the restored v2.4.0 deferred event into a.
        expect(await mComp.handle('leave'), isTrue);
        await mComp.settled;
        expect(mComp.getState('a')!.isActive, isTrue);
        expect(handledData, ['payload']);
        mComp.stop();

        // 2. Authentic v2.4.0 ParallelState snapshot: omits "active": true on
        // "p" and carries legacy "activeId"/"historyId" fields from v2.4.0.
        const legacyParallelFingerprint =
            'ce982d01c61de35ed78b10816c3816ce3e1257ba';
        const legacyParallelJson =
            '{"name":"LegacyParallel","nextEventId":0,"states":['
            '{"id":"done"},'
            '{"id":"p","activeId":"r2","historyId":"r2"},'
            '{"id":"r1","active":true,"activeId":"r1_a","historyId":"r1_a"},'
            '{"id":"r1_a","active":true},'
            '{"id":"r1_b"},'
            '{"id":"r2","active":true,"activeId":"r2_a","historyId":"r2_a"},'
            '{"id":"r2_a","active":true},'
            '{"id":"root","active":true,"activeId":"p","historyId":"p"}'
            '],"deferred":[],"fingerprint":"$legacyParallelFingerprint"}';

        final log = <String>[];
        final parallelBp = MachineBlueprint<String, String>(
          name: 'LegacyParallel',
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
                      .composite(
                        id: 'r1_b',
                        entry: () => log.add('r1_b:enter'),
                      ),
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

        final (mPar, ePar) = parallelBp.compile();
        expect(ePar, isEmpty);
        await serializer.decode(
          mPar!,
          legacyParallelJson,
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        );
        expect(mPar.getState('p')!.isActive, isTrue);
        expect(mPar.getState('r1_a')!.isActive, isTrue);
        expect(mPar.getState('r2_a')!.isActive, isTrue);

        final upgradedParJson = await serializer.encode(mPar);
        final upgradedParMap =
            json.decode(upgradedParJson) as Map<String, Object?>;
        expect(
          upgradedParMap['fingerprint'],
          isNot(equals(legacyParallelFingerprint)),
        );

        expect(await mPar.handle('step'), isTrue);
        expect(mPar.getState('r1_b')!.isActive, isTrue);
        expect(await mPar.handle('leave'), isTrue);
        expect(mPar.getState('p')!.isActive, isFalse);
        expect(mPar.getState('done')!.isActive, isTrue);
        expect(log, ['p:enter', 'r1_b:enter', 'p:exit', 'done:enter']);
      },
    );

    test('decode rejects invalid event counters, duplicate IDs, FinalState '
        'historyId, inactive state flags/deferrals, inconsistent completed '
        'composites, and active join arrivals with FormatException', () async {
      final blueprint = MachineBlueprint<String, String>(
        name: 'StrictDecodeValidation',
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              initial: 'a1',
              defer: {'e1'},
              children: [
                .composite(id: 'a1'),
                .finish(id: 'a_fin'),
              ],
            ),
            .composite(id: 'b', defer: {'e1'}),
          ],
        ),
      );

      final (m1, e1) = blueprint.compile();
      expect(e1, isEmpty);
      m1!.start();
      await m1.handle('e1');
      final baseSnapshot = await serializer.encode(m1);
      m1.stop();

      Future<void> expectRejected(
        void Function(Map<String, Object?> map) mutate,
      ) async {
        final map = json.decode(baseSnapshot) as Map<String, Object?>;
        mutate(map);
        final (m2, e2) = blueprint.compile();
        expect(e2, isEmpty);
        await expectLater(
          serializer.decode(
            m2!,
            json.encode(map),
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsFormatException,
        );
        expect(m2.isRunning, isFalse);
        expect(m2.root.isActive, isFalse);
        expect(m2.start(), isTrue);
      }

      Map<String, Object?> stateEntry(Map<String, Object?> map, String id) {
        final states = map['states'] as List<Object?>;
        for (final entry in states) {
          final stateMap = entry as Map<String, Object?>;
          if (stateMap['id'] == id) return stateMap;
        }
        throw StateError('Missing state $id');
      }

      // Negative nextEventId.
      await expectRejected((map) => map['nextEventId'] = -1);

      // nextEventId not strictly greater than deferred event ID (0).
      await expectRejected((map) => map['nextEventId'] = 0);

      // Duplicate id in deferred event pool.
      await expectRejected((map) {
        map['nextEventId'] = 2;
        map['deferred'] = [
          {'id': 0, 'event': 'e1', 'data': null, 'handled': false},
          {'id': 0, 'event': 'e1', 'data': null, 'handled': false},
        ];
      });

      // Duplicate id in states list.
      await expectRejected((map) {
        (map['states'] as List<Object?>).add({'id': 'b'});
      });

      // FinalState recorded as historyId.
      await expectRejected((map) {
        stateEntry(map, 'a')['historyId'] = 'a_fin';
      });

      // completed: true on inactive state.
      await expectRejected((map) {
        stateEntry(map, 'b')['completed'] = true;
      });

      // Non-empty deferrals on inactive state.
      await expectRejected((map) {
        stateEntry(map, 'b')['deferrals'] = [0];
      });

      // completed: true on active composite with non-final active child.
      await expectRejected((map) {
        stateEntry(map, 'a')['completed'] = true;
      });

      // Join arrival invariants: arrived source active, or owning region has
      // active non-null child.
      final joinBp = MachineBlueprint<String, String>(
        name: 'JoinDecodeValidation',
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
                      completion: [.to(target: 'J')],
                    ),
                    .composite(id: 's12'),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 's21',
                  children: [
                    .composite(
                      id: 's21',
                      on: {'go': .to(target: 's22')},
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
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (jm1, je1) = joinBp.compile();
      expect(je1, isEmpty);
      jm1!.start();
      final joinSnapshot = await serializer.encode(jm1);
      jm1.stop();

      Future<void> expectJoinRejected(
        void Function(Map<String, Object?> map) mutate,
      ) async {
        final map = json.decode(joinSnapshot) as Map<String, Object?>;
        mutate(map);
        final (jm2, je2) = joinBp.compile();
        expect(je2, isEmpty);
        await expectLater(
          serializer.decode(
            jm2!,
            json.encode(map),
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsFormatException,
        );
        expect(jm2.isRunning, isFalse);
        expect(jm2.start(), isTrue);
      }

      // Arrived source s11 marked active (along with R1.activeId = s11).
      await expectJoinRejected((map) {
        stateEntry(map, 's11')['active'] = true;
        stateEntry(map, 'R1')['activeId'] = 's11';
      });

      // Arrived source s11 inactive, but its owning region R1 has another
      // active child s12.
      await expectJoinRejected((map) {
        stateEntry(map, 's12')['active'] = true;
        stateEntry(map, 'R1')['activeId'] = 's12';
      });

      // Negative deferred event ID.
      await expectRejected((map) {
        map['nextEventId'] = 1;
        map['deferred'] = [
          {'id': -1, 'event': 'e1', 'data': null, 'handled': false},
        ];
        stateEntry(map, 'a')['deferrals'] = [-1];
      });

      // Simple leaf state marked completed.
      await expectRejected((map) {
        stateEntry(map, 'a1')['completed'] = true;
      });

      // Active ParallelState with inactive region (R2 inactive, no join arrival).
      await expectJoinRejected((map) {
        stateEntry(map, 'R2').remove('active');
        stateEntry(map, 'R2').remove('activeId');
        stateEntry(map, 's21').remove('active');
      });

      // Explicit "active": false on ParallelState with active child (must not
      // be overwritten by v2.x backfill).
      await expectJoinRejected((map) {
        stateEntry(map, 'P')['active'] = false;
      });

      // "completed": true on ParallelState with active children.
      await expectJoinRejected((map) {
        stateEntry(map, 'P')['completed'] = true;
      });

      // "completed": true on non-nested ParallelState even with inactive
      // children (only a nested ParallelState region can be marked completed).
      await expectJoinRejected((map) {
        stateEntry(map, 'P')['completed'] = true;
        stateEntry(map, 'R1').remove('active');
        stateEntry(map, 'R2').remove('active');
        stateEntry(map, 'R2').remove('activeId');
        stateEntry(map, 's21').remove('active');
        stateEntry(map, 'J').remove('arrived');
      });

      // Arrived region R1 also marked completed.
      await expectJoinRejected((map) {
        stateEntry(map, 'R1')['completed'] = true;
      });

      // Duplicate region arrival across two distinct joins of the same
      // sourceParallel.
      final dualJoinBp = MachineBlueprint<String, String>(
        name: 'DualJoinDecodeValidation',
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
                      completion: [.to(target: 'J1')],
                    ),
                    .composite(
                      id: 's12',
                      completion: [.to(target: 'J2')],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 's21',
                  children: [
                    .composite(
                      id: 's21',
                      on: {
                        'go1': .to(target: 's22'),
                        'go2': .to(target: 's23'),
                      },
                    ),
                    .composite(
                      id: 's22',
                      completion: [.to(target: 'J1')],
                    ),
                    .composite(
                      id: 's23',
                      completion: [.to(target: 'J2')],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'J1',
              transitions: [.to(target: 'done')],
            ),
            .join(
              id: 'J2',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (dj1, dje1) = dualJoinBp.compile();
      expect(dje1, isEmpty);
      dj1!.start();
      final dualJoinSnap = await serializer.encode(dj1);
      dj1.stop();

      final dualMap = json.decode(dualJoinSnap) as Map<String, Object?>;
      stateEntry(dualMap, 'J2')['arrived'] = ['s12'];
      final (dj2, dje2) = dualJoinBp.compile();
      expect(dje2, isEmpty);
      await expectLater(
        serializer.decode(
          dj2!,
          json.encode(dualMap),
          stateFactory: (v) => v as String,
          eventFactory: (v) => v as String,
          dataFactory: (v) => v,
        ),
        throwsFormatException,
      );
      expect(dj2.isRunning, isFalse);
      expect(dj2.start(), isTrue);
    });

    test('decode preserves valid nested ParallelState outer join arrivals, '
        'completed nested ParallelState regions, and completed simple parallel '
        'regions', () async {
      // 1. Nested ParallelState with outer join arrival (InnerP active with
      // inactive children) and upward-local completed InnerP.
      final nestedBp = MachineBlueprint<String, String>(
        name: 'NestedParallelValidDecode',
        root: .composite(
          id: 'root',
          initial: 'OuterP',
          children: [
            .parallel(
              id: 'OuterP',
              completion: [.to(target: 'allDone')],
              children: [
                .parallel(
                  id: 'InnerP',
                  children: [
                    .composite(
                      id: 'IR1',
                      initial: 'ir1_wait',
                      children: [
                        .composite(
                          id: 'ir1_wait',
                          on: {
                            'join1': .to(target: 'ir1_join'),
                            'up_outer': .to(target: 'OuterP', kind: .local),
                          },
                        ),
                        .composite(
                          id: 'ir1_join',
                          completion: [.to(target: 'outerJ')],
                        ),
                      ],
                    ),
                    .composite(id: 'IR2'),
                  ],
                ),
                .composite(
                  id: 'OuterR2',
                  initial: 'or2_wait',
                  children: [
                    .composite(
                      id: 'or2_wait',
                      on: {
                        'join2': .to(target: 'or2_join'),
                        'fin2': .to(target: 'or2_fin'),
                      },
                    ),
                    .composite(
                      id: 'or2_join',
                      completion: [.to(target: 'outerJ')],
                    ),
                    .finish(id: 'or2_fin'),
                  ],
                ),
              ],
            ),
            .join(
              id: 'outerJ',
              transitions: [.to(target: 'joined')],
            ),
            .composite(id: 'joined'),
            .composite(id: 'allDone'),
          ],
        ),
      );

      // 1a. Outer join arrival empties InnerP while keeping InnerP active.
      final (n1, ne1) = nestedBp.compile();
      expect(ne1, isEmpty);
      n1!.start();
      await n1.handle('join1');
      final joinSnap = await serializer.encode(n1);
      n1.stop();

      final (n2, ne2) = nestedBp.compile();
      expect(ne2, isEmpty);
      await serializer.decode(
        n2!,
        joinSnap,
        stateFactory: (v) => v as String,
        eventFactory: (v) => v as String,
        dataFactory: (v) => v,
      );
      expect(n2.getState('InnerP')!.isActive, isTrue);
      expect(n2.getState('IR1')!.isActive, isFalse);
      expect(n2.getState('IR2')!.isActive, isFalse);
      await n2.handle('join2');
      expect(n2.getState('joined')!.isActive, isTrue);
      n2.stop();

      // Corrupt nested outer join arrival: marking a child of InnerP active
      // while outerJ holds ir1_join must be rejected.
      final badNestedMap = json.decode(joinSnap) as Map<String, Object?>;
      final badNestedStates = (badNestedMap['states'] as List<Object?>)
          .cast<Map<String, Object?>>();
      badNestedStates.firstWhere((e) => e['id'] == 'IR2')['active'] = true;
      final (nBad, neBad) = nestedBp.compile();
      expect(neBad, isEmpty);
      await expectLater(
        serializer.decode(
          nBad!,
          json.encode(badNestedMap),
          stateFactory: (v) => v as String,
          eventFactory: (v) => v as String,
          dataFactory: (v) => v,
        ),
        throwsFormatException,
      );
      expect(nBad.isRunning, isFalse);

      // 1b. Upward-local to OuterP marks InnerP completed with inactive
      // children.
      final (n3, ne3) = nestedBp.compile();
      expect(ne3, isEmpty);
      n3!.start();
      await n3.handle('up_outer');
      final compSnap = await serializer.encode(n3);
      n3.stop();

      final (n4, ne4) = nestedBp.compile();
      expect(ne4, isEmpty);
      await serializer.decode(
        n4!,
        compSnap,
        stateFactory: (v) => v as String,
        eventFactory: (v) => v as String,
        dataFactory: (v) => v,
      );
      await n4.handle('fin2');
      expect(n4.getState('allDone')!.isActive, isTrue);
      n4.stop();

      // 2. Simple leaf region of a ParallelState completed via upward-local.
      final simpleRegionBp = MachineBlueprint<String, String>(
        name: 'SimpleParallelRegionCompleted',
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              completion: [.to(target: 'done')],
              children: [
                .composite(
                  id: 'R1',
                  on: {'done1': .to(target: 'P', kind: .local)},
                ),
                .composite(
                  id: 'R2',
                  initial: 'r2_wait',
                  children: [
                    .composite(
                      id: 'r2_wait',
                      on: {'done2': .to(target: 'r2_fin')},
                    ),
                    .finish(id: 'r2_fin'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (sr1, sre1) = simpleRegionBp.compile();
      expect(sre1, isEmpty);
      sr1!.start();
      await sr1.handle('done1');
      final srSnap = await serializer.encode(sr1);
      sr1.stop();

      final (sr2, sre2) = simpleRegionBp.compile();
      expect(sre2, isEmpty);
      await serializer.decode(
        sr2!,
        srSnap,
        stateFactory: (v) => v as String,
        eventFactory: (v) => v as String,
        dataFactory: (v) => v,
      );
      await sr2.handle('done2');
      expect(sr2.getState('done')!.isActive, isTrue);
    });

    test('decode rejects inner-join direct-region arrivals when sourceParallel '
        'is completed or arrived at an enclosing join', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'NestedInnerJoinConflictDecode',
        root: .composite(
          id: 'root',
          initial: 'OuterP',
          children: [
            .parallel(
              id: 'OuterP',
              children: [
                .parallel(
                  id: 'InnerP',
                  children: [
                    .composite(
                      id: 'IR1',
                      initial: 'ir1_wait',
                      children: [
                        .composite(
                          id: 'ir1_wait',
                          on: {
                            'join_outer': .to(target: 'ir1_outer'),
                            'up_outer': .to(target: 'OuterP', kind: .local),
                          },
                        ),
                        .composite(
                          id: 'ir1_outer',
                          completion: [.to(target: 'outerJ')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'IR2',
                      completion: [.to(target: 'innerJ')],
                    ),
                    .composite(
                      id: 'IR3',
                      initial: 'ir3_wait',
                      children: [
                        .composite(
                          id: 'ir3_wait',
                          on: {'join_inner': .to(target: 'ir3_done')},
                        ),
                        .composite(
                          id: 'ir3_done',
                          completion: [.to(target: 'innerJ')],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'OuterR2',
                  initial: 'or2_wait',
                  children: [
                    .composite(
                      id: 'or2_wait',
                      on: {'join_outer2': .to(target: 'or2_done')},
                    ),
                    .composite(
                      id: 'or2_done',
                      completion: [.to(target: 'outerJ')],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'innerJ',
              transitions: [.to(target: 'innerDone')],
            ),
            .join(
              id: 'outerJ',
              transitions: [.to(target: 'outerDone')],
            ),
            .composite(id: 'innerDone'),
            .composite(id: 'outerDone'),
          ],
        ),
      );

      Future<void> expectRejectedWithInnerArrival(String baseSnap) async {
        final map = json.decode(baseSnap) as Map<String, Object?>;
        final states = (map['states'] as List<Object?>)
            .cast<Map<String, Object?>>();
        states.firstWhere((e) => e['id'] == 'innerJ')['arrived'] = ['IR2'];
        final (m, errors) = bp.compile();
        expect(errors, isEmpty);
        await expectLater(
          serializer.decode(
            m!,
            json.encode(map),
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsFormatException,
        );
        expect(m.isRunning, isFalse);
      }

      // Case 1: InnerP marked completed (upward .local to OuterP) with stale
      // direct-region arrival IR2 injected on innerJ.
      final (mComp, eComp) = bp.compile();
      expect(eComp, isEmpty);
      mComp!.start();
      await mComp.handle('up_outer');
      final compSnap = await serializer.encode(mComp);
      mComp.stop();
      await expectRejectedWithInnerArrival(compSnap);

      // Case 2: InnerP arrived at outerJ (ir1_outer) with stale direct-region
      // arrival IR2 injected on innerJ.
      final (mOuter, eOuter) = bp.compile();
      expect(eOuter, isEmpty);
      mOuter!.start();
      await mOuter.handle('join_outer');
      final outerSnap = await serializer.encode(mOuter);
      mOuter.stop();
      await expectRejectedWithInnerArrival(outerSnap);
    });

    test('decode rejects invalid runtime fields on pseudostates and deferrals on '
        'FinalState while tolerating explicit false defaults', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'PseudostateAndFinalValidation',
        root: .composite(
          id: 'root',
          initial: 's1',
          children: [
            .composite(
              id: 's1',
              initial: 'a',
              on: {'leave': .to(target: 's2')},
              children: [
                .composite(
                  id: 'a',
                  on: {'fin': .to(target: 'f')},
                ),
                .finish(id: 'f'),
              ],
            ),
            .composite(id: 's2'),
            .choice(
              id: 'ch',
              defaultTransition: .to(target: 's2'),
            ),
            .junction(
              id: 'jn',
              transitions: [.to(target: 's2')],
            ),
            .terminate(id: 'tm'),
            .fork(
              id: 'fk',
              transitions: [
                .to(target: 'p1'),
                .to(target: 'p2'),
              ],
            ),
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'p1',
                  completion: [.to(target: 'jn_bar')],
                ),
                .composite(
                  id: 'p2',
                  completion: [.to(target: 'jn_bar')],
                ),
              ],
            ),
            .join(
              id: 'jn_bar',
              transitions: [.to(target: 's2')],
            ),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      await m1.handle('fin');
      final baseSnap = await serializer.encode(m1);
      m1.stop();

      Future<void> expectCorruptRejected(
        void Function(Map<String, Object?> snap) mutate,
      ) async {
        final snap = json.decode(baseSnap) as Map<String, Object?>;
        mutate(snap);
        final (m, errs) = bp.compile();
        expect(errs, isEmpty);
        await expectLater(
          serializer.decode(
            m!,
            json.encode(snap),
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsFormatException,
        );
        expect(m.isRunning, isFalse);
      }

      // Reject active: true, completed: true, child links, deferrals, and
      // non-join arrived on pseudostates.
      for (final pseudoId in ['ch', 'jn', 'tm', 'fk', 'jn_bar']) {
        await expectCorruptRejected((snap) {
          final states = (snap['states'] as List).cast<Map<String, Object?>>();
          states.firstWhere((e) => e['id'] == pseudoId)['active'] = true;
        });
        await expectCorruptRejected((snap) {
          final states = (snap['states'] as List).cast<Map<String, Object?>>();
          states.firstWhere((e) => e['id'] == pseudoId)['completed'] = true;
        });
        await expectCorruptRejected((snap) {
          final states = (snap['states'] as List).cast<Map<String, Object?>>();
          states.firstWhere((e) => e['id'] == pseudoId)['activeId'] = 's2';
        });
        await expectCorruptRejected((snap) {
          final states = (snap['states'] as List).cast<Map<String, Object?>>();
          states.firstWhere((e) => e['id'] == pseudoId)['historyId'] = 's2';
        });
        await expectCorruptRejected((snap) {
          final states = (snap['states'] as List).cast<Map<String, Object?>>();
          states.firstWhere((e) => e['id'] == pseudoId)['deferrals'] = [0];
        });
      }
      await expectCorruptRejected((snap) {
        final states = (snap['states'] as List).cast<Map<String, Object?>>();
        states.firstWhere((e) => e['id'] == 'ch')['arrived'] = ['p1'];
      });
      await expectCorruptRejected((snap) {
        final states = (snap['states'] as List).cast<Map<String, Object?>>();
        states.firstWhere((e) => e['id'] == 's2')['arrived'] = ['p1'];
      });

      // Reject deferrals on FinalState.
      await expectCorruptRejected((snap) {
        snap['nextEventId'] = 1;
        snap['deferred'] = [
          {'id': 0, 'event': 'ping', 'data': null, 'handled': false},
        ];
        final states = (snap['states'] as List).cast<Map<String, Object?>>();
        states.firstWhere((e) => e['id'] == 'f')['deferrals'] = [0];
      });

      // Explicit active: false / completed: false on pseudostates remain valid.
      final validSnap = json.decode(baseSnap) as Map<String, Object?>;
      final validStates = (validSnap['states'] as List)
          .cast<Map<String, Object?>>();
      for (final pseudoId in ['ch', 'jn', 'tm', 'fk', 'jn_bar']) {
        final entry = validStates.firstWhere((e) => e['id'] == pseudoId);
        entry['active'] = false;
        entry['completed'] = false;
      }
      final (mOk, eOk) = bp.compile();
      expect(eOk, isEmpty);
      await serializer.decode(
        mOk!,
        json.encode(validSnap),
        stateFactory: (v) => v as String,
        eventFactory: (v) => v as String,
        dataFactory: (v) => v,
      );
      expect(mOk.getState('f')!.isActive, isTrue);
      mOk.stop();
    });
  });
}
