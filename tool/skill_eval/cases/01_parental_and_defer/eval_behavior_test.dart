import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/contract.dart';
import 'package:hsm_eval_sandbox/solution.dart';

final class _FakeConnHooks implements ConnHooks {
  final sent = <Object?>[];
  var enterCount = 0;
  var exitCount = 0;

  @override
  void onSend(Object? payload) => sent.add(payload);

  @override
  void onEnterOnline() => enterCount++;

  @override
  void onExitOnline() => exitCount++;
}

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildConnectionBlueprint(
      _FakeConnHooks(),
    ).compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test(
    'defers sendPayload during handshaking and replays FIFO in ready',
    () async {
      final hooks = _FakeConnHooks();
      final (machine, errors) = buildConnectionBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(machine.getState(.offline)!.isActive, isTrue);
      expect(await machine.handle(.connect), isTrue);
      expect(machine.getState(.online)!.isActive, isTrue);
      expect(machine.getState(.handshaking)!.isActive, isTrue);
      expect(hooks.enterCount, 1);

      expect(await machine.handle(.sendPayload, 'first'), isTrue);
      expect(await machine.handle(.sendPayload, 'second'), isTrue);
      expect(hooks.sent, isEmpty);

      expect(await machine.handle(.authOk), isTrue);
      await machine.settled;

      expect(machine.getState(.ready)!.isActive, isTrue);
      expect(hooks.sent, ['first', 'second']);
      expect(hooks.enterCount, 1);
      expect(hooks.exitCount, 0);

      expect(await machine.handle(.sendPayload, 'third'), isTrue);
      expect(hooks.sent, ['first', 'second', 'third']);
      expect(hooks.enterCount, 1);
      expect(hooks.exitCount, 0);

      expect(await machine.handle(.disconnected), isTrue);
      expect(machine.getState(.offline)!.isActive, isTrue);
      expect(hooks.exitCount, 1);
    },
  );

  test('parent disconnected handler exits online from handshaking', () async {
    final hooks = _FakeConnHooks();
    final (machine, errors) = buildConnectionBlueprint(hooks).compile();
    expect(errors, isEmpty);
    machine!.start();

    await machine.handle(.connect);
    await machine.handle(.sendPayload, 'dropped');
    expect(await machine.handle(.disconnected), isTrue);
    await machine.settled;

    expect(machine.getState(.offline)!.isActive, isTrue);
    expect(hooks.exitCount, 1);
    expect(hooks.sent, isEmpty);
  });
}
