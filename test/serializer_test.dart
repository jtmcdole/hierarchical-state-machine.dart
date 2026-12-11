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
      'stop called inside entry during decode skips remaining entries and settles',
      () {
        fakeAsync((async) {
          final log = <String>[];
          var stopOnEnter = false;
          late Machine<String, String> activeMachine;
          late Future<void> settledFuture;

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
                      settledFuture = activeMachine.settled;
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

          async.resolve(
            serializer.decode(
              m2,
              json,
              stateFactory: (id) => id as String,
              eventFactory: (e) => e as String,
              dataFactory: (d) => d,
            ),
          );
          async.resolve(settledFuture);
          async.resolve(m2.settled);

          expect(m2.isRunning, isFalse);
          expect(m2.isHandlingEvent, isFalse);
          expect(m2.root.isActive, isFalse);
          expect(m2.getState('s1')!.isActive, isFalse);
          expect(m2.getState('s1_a')!.isActive, isFalse);
          expect(log, ['s1:enter', 's1_a:exit', 's1:exit']);
          expect(m2.start(), isFalse);
        });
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
      final machine1 = createMachine(name: 'MachineA');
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
      final machine1 = createMachine(name: 'MachineA');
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
                'abadc2e48d8f7b48823125d6ed79ea6ed0f395b0',
              )
              .having(
                (e) => e.calculated,
                'calculated',
                'aaf26f27b891df4dc1e120194e9702073c25f01f',
              )
              .having(
                (e) => '$e',
                'toString',
                contains(
                  'fingerprint(abadc2e48d8f7b48823125d6ed79ea6ed0f395b0) '
                  'does not match the machine '
                  'fingerprint(aaf26f27b891df4dc1e120194e9702073c25f01f)',
                ),
              ),
        ),
      );
    });

    test('State name (ID) change causes fingerprint mismatch', () async {
      final machine1 = createMachine(children: [.composite(id: 'StateA')]);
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
      );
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
      final machine1 = createMachine(children: [.composite(id: 'StateA')]);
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
      );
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
      );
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
        final machine1 = createMachine(children: [.composite(id: 'state_a')]);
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
  });
}
