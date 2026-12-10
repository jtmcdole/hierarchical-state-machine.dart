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
}
