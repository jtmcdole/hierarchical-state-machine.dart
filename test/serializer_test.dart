import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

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
}
