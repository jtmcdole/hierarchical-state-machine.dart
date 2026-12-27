import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/contract.dart';
import 'package:hsm_eval_sandbox/solution.dart';

final class _FakeFetchHooks implements FetchHooks {
  @override
  bool isResponseOk = false;

  @override
  bool canRetry = false;

  var attempts = 0;
  var timeouts = 0;

  @override
  void onAttemptStarted() => attempts++;

  @override
  void onTimedOut() => timeouts++;
}

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildFetchBlueprint(_FakeFetchHooks()).compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test('after timers drive timeout, retry backoff, and default failure', () {
    fakeAsync((async) {
      final hooks = _FakeFetchHooks()..canRetry = true;
      final (machine, errors) = buildFetchBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      machine.handle(.start);
      async.flushMicrotasks();
      expect(machine.getState(.fetching)!.isActive, isTrue);
      expect(hooks.attempts, 1);

      async.elapse(const Duration(seconds: 4));
      expect(machine.getState(.fetching)!.isActive, isTrue);
      expect(hooks.timeouts, 0);

      async.elapse(const Duration(seconds: 1));
      expect(hooks.timeouts, 1);
      expect(machine.getState(.retrying)!.isActive, isTrue);

      hooks.canRetry = false;
      async.elapse(const Duration(seconds: 2));
      expect(machine.getState(.fetching)!.isActive, isTrue);
      expect(hooks.attempts, 2);

      async.elapse(const Duration(seconds: 5));
      expect(hooks.timeouts, 2);
      expect(machine.getState(.failed)!.isActive, isTrue);

      machine.handle(.reset);
      async.flushMicrotasks();
      expect(machine.getState(.idle)!.isActive, isTrue);
    });
  });

  test('response cancels fetch timer and routes to succeeded', () {
    fakeAsync((async) {
      final hooks = _FakeFetchHooks()..isResponseOk = true;
      final (machine, errors) = buildFetchBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      machine.handle(.start);
      async.flushMicrotasks();
      machine.handle(.response);
      async.flushMicrotasks();

      expect(machine.getState(.succeeded)!.isActive, isTrue);
      async.elapse(const Duration(seconds: 10));
      expect(hooks.timeouts, 0);
    });
  });
}
