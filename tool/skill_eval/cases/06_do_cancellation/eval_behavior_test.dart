import 'dart:async';

import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/contract.dart';
import 'package:hsm_eval_sandbox/solution.dart';

final class _FakeWorkerHooks implements WorkerHooks {
  final stepsRun = <int>[];
  final stepCompleters = <int, Completer<void>>{};
  var abortedCount = 0;
  var finishedCount = 0;

  @override
  Future<void> runStep(int step) {
    stepsRun.add(step);
    final completer = stepCompleters[step];
    return completer?.future ?? Future<void>.value();
  }

  @override
  void onAborted() => abortedCount++;

  @override
  void onFinished() => finishedCount++;
}

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildWorkerBlueprint(
      _FakeWorkerHooks(),
    ).compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test('completes all three steps and transitions to finished', () async {
    final hooks = _FakeWorkerHooks();
    final (machine, errors) = buildWorkerBlueprint(hooks).compile();
    expect(errors, isEmpty);
    machine!.start();

    expect(await machine.handle(.start), isTrue);
    await Future<void>.delayed(Duration.zero);
    await machine.settled;

    expect(hooks.stepsRun, [0, 1, 2]);
    expect(hooks.abortedCount, 0);
    expect(hooks.finishedCount, 1);
    expect(machine.getState(.finished)!.isActive, isTrue);
  });

  test(
    'cancels doActivity synchronously on exit and skips remaining steps',
    () async {
      final step1 = Completer<void>();
      final hooks = _FakeWorkerHooks()..stepCompleters[1] = step1;
      final (machine, errors) = buildWorkerBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(await machine.handle(.start), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(hooks.stepsRun, [0, 1]);
      expect(hooks.abortedCount, 0);

      expect(await machine.handle(.cancel), isTrue);
      expect(machine.getState(.cancelled)!.isActive, isTrue);
      expect(hooks.abortedCount, 1);

      // Resolving the suspended step after cancellation must not start step 2
      // or transition to finished.
      step1.complete();
      await Future<void>.delayed(Duration.zero);
      await machine.settled;

      expect(hooks.stepsRun, [0, 1]);
      expect(hooks.finishedCount, 0);
      expect(machine.getState(.cancelled)!.isActive, isTrue);
    },
  );
}
