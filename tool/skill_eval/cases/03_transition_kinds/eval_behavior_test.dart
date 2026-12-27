import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/contract.dart';
import 'package:hsm_eval_sandbox/solution.dart';

final class _FakeSessionHooks implements SessionHooks {
  var enterCount = 0;
  var exitCount = 0;
  final heartbeats = <Object?>[];
  final tokens = <CancellationToken>[];

  @override
  void onEnterActive() => enterCount++;

  @override
  void onExitActive() => exitCount++;

  @override
  void onHeartbeat(Object? data) => heartbeats.add(data);

  @override
  Future<void> runKeepAlive(CancellationToken token) async {
    tokens.add(token);
    await token.cancelled;
  }
}

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildSessionBlueprint(
      _FakeSessionHooks(),
    ).compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test(
    'internal heartbeat preserves active state while external reset re-enters',
    () async {
      final hooks = _FakeSessionHooks();
      final (machine, errors) = buildSessionBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(machine.getState(.working)!.isActive, isTrue);
      expect(hooks.enterCount, 1);
      expect(hooks.exitCount, 0);
      expect(hooks.tokens, hasLength(1));
      expect(hooks.tokens.first.isCancelled, isFalse);

      expect(await machine.handle(.finishWork), isTrue);
      expect(machine.getState(.idle)!.isActive, isTrue);

      expect(await machine.handle(.heartbeat, 'ping-1'), isTrue);
      expect(hooks.heartbeats, ['ping-1']);
      expect(machine.getState(.idle)!.isActive, isTrue);
      expect(hooks.enterCount, 1);
      expect(hooks.exitCount, 0);
      expect(hooks.tokens, hasLength(1));
      expect(hooks.tokens.first.isCancelled, isFalse);

      expect(await machine.handle(.resetSession), isTrue);
      expect(machine.getState(.working)!.isActive, isTrue);
      expect(hooks.exitCount, 1);
      expect(hooks.enterCount, 2);
      expect(hooks.tokens, hasLength(2));
      expect(hooks.tokens[0].isCancelled, isTrue);
      expect(hooks.tokens[1].isCancelled, isFalse);

      machine.stop();
    },
  );
}
