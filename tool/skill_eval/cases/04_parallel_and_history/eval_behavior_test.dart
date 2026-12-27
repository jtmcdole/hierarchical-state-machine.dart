import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/solution.dart';

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildMediaBlueprint().compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test(
    'parallel regions restore deep history across pause/resume and complete together',
    () async {
      final (machine, errors) = buildMediaBlueprint().compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(machine.getState(.playing)!.isActive, isTrue);
      expect(machine.getState(.videoLoading)!.isActive, isTrue);
      expect(machine.getState(.audioMuted)!.isActive, isTrue);

      expect(await machine.handle(.videoReady), isTrue);
      expect(await machine.handle(.unmute), isTrue);
      expect(machine.getState(.videoPlaying)!.isActive, isTrue);
      expect(machine.getState(.audioUnmuted)!.isActive, isTrue);

      expect(await machine.handle(.pause), isTrue);
      expect(machine.getState(.paused)!.isActive, isTrue);
      expect(machine.getState(.playing)!.isActive, isFalse);

      expect(await machine.handle(.resume), isTrue);
      expect(machine.getState(.playing)!.isActive, isTrue);
      expect(machine.getState(.videoPlaying)!.isActive, isTrue);
      expect(machine.getState(.audioUnmuted)!.isActive, isTrue);

      expect(await machine.handle(.videoEnd), isTrue);
      expect(machine.getState(.playing)!.isActive, isTrue);
      expect(machine.getState(.completed)!.isActive, isFalse);

      expect(await machine.handle(.audioEnd), isTrue);
      await machine.settled;
      expect(machine.getState(.completed)!.isActive, isTrue);
      expect(machine.getState(.playing)!.isActive, isFalse);
    },
  );
}
