import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

import 'fake_async_helpers.dart';

void main() {
  group('AfterBlueprint time events', () {
    test(
      'fires single timeout on CompositeBlueprint and ParallelBlueprint',
      () {
        fakeAsync((async) {
          final log = <String>[];
          final bpComposite = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'waiting',
              children: [
                .composite(
                  id: 'waiting',
                  exit: () => log.add('waiting.exit'),
                  after: [
                    .to(
                      duration: const Duration(seconds: 5),
                      target: 'timedOut',
                      action: () => log.add('after.action'),
                    ),
                  ],
                ),
                .composite(
                  id: 'timedOut',
                  entry: () => log.add('timedOut.enter'),
                  completion: [.to(target: 'cleaned')],
                ),
                .composite(
                  id: 'cleaned',
                  entry: () => log.add('cleaned.enter'),
                ),
              ],
            ),
          );

          final (m1, e1) = bpComposite.compile();
          expect(e1, isEmpty);
          m1!.start();
          expect(async.pendingTimers, hasLength(1));

          async.elapse(const Duration(seconds: 4, milliseconds: 999));
          expect(m1.getState('waiting')!.isActive, isTrue);

          async.elapse(const Duration(milliseconds: 1));
          async.resolve(m1.settled);
          expect(m1.getState('cleaned')!.isActive, isTrue);
          expect(log, [
            'waiting.exit',
            'after.action',
            'timedOut.enter',
            'cleaned.enter',
          ]);
          expect(async.pendingTimers, isEmpty);

          // ParallelBlueprint also supports after timers.
          final bpParallel = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  after: [
                    .to(duration: const Duration(seconds: 3), target: 'done'),
                  ],
                  children: [
                    .composite(id: 'r1'),
                    .composite(id: 'r2'),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (m2, e2) = bpParallel.compile();
          expect(e2, isEmpty);
          m2!.start();
          expect(async.pendingTimers, hasLength(1));

          async.elapse(const Duration(seconds: 3));
          async.resolve(m2.settled);
          expect(m2.getState('done')!.isActive, isTrue);
          expect(m2.getState('p')!.isActive, isFalse);
          expect(async.pendingTimers, isEmpty);
        });
      },
    );

    test(
      'supports multiple distinct durations (internal warning + hard timeout)',
      () {
        fakeAsync((async) {
          final log = <String>[];
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'active',
              children: [
                .composite(
                  id: 'active',
                  entry: () => log.add('active.enter'),
                  exit: () => log.add('active.exit'),
                  after: [
                    .to(
                      duration: const Duration(seconds: 2),
                      action: () => log.add('warn'),
                    ),
                    .to(
                      duration: const Duration(seconds: 5),
                      target: 'expired',
                      action: () => log.add('timeout'),
                    ),
                  ],
                ),
                .composite(
                  id: 'expired',
                  entry: () => log.add('expired.enter'),
                ),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();
          expect(async.pendingTimers, hasLength(2));

          async.elapse(const Duration(seconds: 2));
          async.resolve(machine.settled);
          expect(machine.getState('active')!.isActive, isTrue);
          expect(log, ['active.enter', 'warn']);
          expect(async.pendingTimers, hasLength(1));

          async.elapse(const Duration(seconds: 3));
          async.resolve(machine.settled);
          expect(machine.getState('expired')!.isActive, isTrue);
          expect(log, [
            'active.enter',
            'warn',
            'active.exit',
            'timeout',
            'expired.enter',
          ]);
          expect(async.pendingTimers, isEmpty);
        });
      },
    );

    test(
      'groups duplicate durations onto one Timer and evaluates guards in order',
      () {
        fakeAsync((async) {
          var route = 'none';
          final evaluated = <String>[];
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'wait',
              children: [
                .composite(
                  id: 'wait',
                  on: {'reset': .to(target: 'wait')},
                  after: [
                    .to(
                      duration: const Duration(seconds: 1),
                      target: 'a',
                      guard: () {
                        evaluated.add('g1');
                        return route == 'a';
                      },
                    ),
                    .to(
                      duration: const Duration(seconds: 1),
                      target: 'b',
                      guard: () {
                        evaluated.add('g2');
                        return route == 'b';
                      },
                    ),
                  ],
                ),
                .composite(id: 'a'),
                .composite(id: 'b'),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();

          // Two entries with identical duration share a single Timer.
          expect(async.pendingTimers, hasLength(1));

          // All guards false: both evaluated in order, state remains active.
          async.elapse(const Duration(seconds: 1));
          async.resolve(machine.settled);
          expect(evaluated, ['g1', 'g2']);
          expect(machine.getState('wait')!.isActive, isTrue);

          // Self-transition restarts the single grouped timer.
          evaluated.clear();
          route = 'b';
          async.resolve(machine.handle('reset'));
          expect(async.pendingTimers, hasLength(1));

          async.elapse(const Duration(seconds: 1));
          async.resolve(machine.settled);
          expect(evaluated, ['g1', 'g2']);
          expect(machine.getState('b')!.isActive, isTrue);

          // First passing branch short-circuits subsequent guards.
          final (m2, e2) = bp.compile();
          expect(e2, isEmpty);
          evaluated.clear();
          route = 'a';
          m2!.start();
          async.elapse(const Duration(seconds: 1));
          async.resolve(m2.settled);
          expect(evaluated, ['g1']);
          expect(m2.getState('a')!.isActive, isTrue);
        });
      },
    );

    test('cancels timers on early exit, stop(), and TerminateState', () {
      fakeAsync((async) {
        var fired = 0;
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                after: [
                  .to(
                    duration: const Duration(seconds: 10),
                    target: 'timeout',
                    action: () => fired++,
                  ),
                ],
                on: {
                  'leave': .to(target: 'other'),
                  'boom': .to(target: 'term'),
                },
                children: [
                  .composite(
                    id: 'r1',
                    after: [
                      .to(
                        duration: const Duration(seconds: 5),
                        action: () => fired++,
                      ),
                    ],
                  ),
                  .composite(id: 'r2'),
                ],
              ),
              .composite(id: 'other'),
              .composite(id: 'timeout'),
              .terminate(id: 'term'),
            ],
          ),
        );

        // 1. Early exit via event transition cancels both parallel and child timers.
        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(async.pendingTimers, hasLength(2));

        async.elapse(const Duration(seconds: 2));
        async.resolve(m1.handle('leave'));
        expect(m1.getState('other')!.isActive, isTrue);
        expect(async.pendingTimers, isEmpty);

        async.elapse(const Duration(seconds: 20));
        expect(fired, 0);

        // 2. machine.stop() cancels all timers.
        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        expect(async.pendingTimers, hasLength(2));
        m2.stop();
        expect(async.pendingTimers, isEmpty);
        async.elapse(const Duration(seconds: 20));
        expect(fired, 0);

        // 3. TerminateState cancels all timers.
        final (m3, e3) = bp.compile();
        expect(e3, isEmpty);
        m3!.start();
        expect(async.pendingTimers, hasLength(2));
        async.resolve(m3.handle('boom'));
        expect(m3.isRunning, isFalse);
        expect(async.pendingTimers, isEmpty);
        async.elapse(const Duration(seconds: 20));
        expect(fired, 0);
      });
    });

    test(
      'validates negative duration, missing target, history, orthogonal',
      () {
        final bpNeg = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            after: [.to(duration: const Duration(milliseconds: -1))],
          ),
        );
        final (mNeg, eNeg) = bpNeg.compile();
        expect(mNeg, isNull);
        expect(eNeg, contains(isA<TransitionError<String>>()));

        final bpMissing = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            after: [.to(duration: const Duration(seconds: 1), target: 'ghost')],
          ),
        );
        final (mMissing, eMissing) = bpMissing.compile();
        expect(mMissing, isNull);
        expect(eMissing, contains(isA<MissingStateError<String>>()));

        final bpParallelShallow = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                after: [
                  .to(
                    duration: const Duration(seconds: 1),
                    target: 'p',
                    history: .shallow,
                  ),
                ],
              ),
              .parallel(
                id: 'p',
                children: [
                  .composite(id: 'r1'),
                  .composite(id: 'r2'),
                ],
              ),
            ],
          ),
        );
        final (mPar, ePar) = bpParallelShallow.compile();
        expect(mPar, isNull);
        expect(ePar, contains(isA<TransitionError<String>>()));

        final bpCross = MachineBlueprint<String, String>(
          root: .parallel(
            id: 'p',
            children: [
              .composite(
                id: 'r1',
                after: [
                  .to(duration: const Duration(seconds: 1), target: 'r2'),
                ],
              ),
              .composite(id: 'r2'),
            ],
          ),
        );
        final (mCross, eCross) = bpCross.compile();
        expect(mCross, isNull);
        expect(eCross, contains(isA<TransitionError<String>>()));
      },
    );

    test('internal event transition leaves timers and doActivity running; '
        'self-transition restarts timer', () {
      fakeAsync((async) {
        late CancellationToken activityToken;
        var pings = 0;
        var ticks = 0;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                doActivity: (token) {
                  activityToken = token;
                  return Completer<void>().future;
                },
                on: {'ping': .to(action: (_, _) => pings++)},
                after: [
                  .to(
                    duration: const Duration(seconds: 4),
                    target: 'busy',
                    action: () => ticks++,
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();
        final firstToken = activityToken;

        async.elapse(const Duration(seconds: 2));
        expect(async.resolve(machine.handle('ping')), isTrue);
        expect(pings, 1);
        expect(firstToken.isCancelled, isFalse);

        // Timer was NOT reset by internal transition; fires 2s later (at t=4s).
        async.elapse(const Duration(seconds: 2));
        async.resolve(machine.settled);
        expect(ticks, 1);
        // Self-transition normalized to external, restarting activity & timer.
        expect(firstToken.isCancelled, isTrue);
        expect(activityToken, isNot(same(firstToken)));
        expect(async.pendingTimers, hasLength(1));

        async.elapse(const Duration(seconds: 4));
        async.resolve(machine.settled);
        expect(ticks, 2);

        machine.stop();
      });
    });

    test('routes timer guard and action throws to observer.onAsyncError '
        'without uncaught Zone errors', () {
      final uncaught = <Object>[];
      runZonedGuarded(() {
        fakeAsync((async) {
          final observer = _RecordingAsyncErrorObserver();
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 's1',
              children: [
                .composite(
                  id: 's1',
                  on: {'next': .to(target: 's2')},
                  after: [
                    .to(
                      duration: const Duration(seconds: 1),
                      target: 's2',
                      guard: () => throw StateError('guard boom'),
                    ),
                    .to(
                      duration: const Duration(seconds: 2),
                      action: () => throw ArgumentError('action boom'),
                    ),
                  ],
                ),
                .composite(id: 's2'),
              ],
            ),
          );

          final (machine, errors) = bp.compile(observer: observer);
          expect(errors, isEmpty);
          machine!.start();

          async.elapse(const Duration(seconds: 1));
          async.resolve(machine.settled);
          expect(observer.errors, hasLength(1));
          expect(observer.errors[0].$1.id, 's1');
          expect(observer.errors[0].$2, isA<StateError>());
          expect(machine.isHandlingEvent, isFalse);

          async.elapse(const Duration(seconds: 1));
          async.resolve(machine.settled);
          expect(observer.errors, hasLength(2));
          expect(observer.errors[1].$2, isA<ArgumentError>());
          expect(machine.isHandlingEvent, isFalse);

          // Machine remains responsive after timer errors.
          expect(async.resolve(machine.handle('next')), isTrue);
          expect(machine.getState('s2')!.isActive, isTrue);
        });
      }, (error, _) => uncaught.add(error));

      expect(uncaught, isEmpty);
    });

    test('Duration.zero fires asynchronously, orthogonal same-tick cancellation '
        'works, and throwing onAsyncError releases event lock', () {
      fakeAsync((async) {
        // 1. Duration.zero timer fires asynchronously on elapse(Duration.zero).
        final bpZero = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'a',
            children: [
              .composite(
                id: 'a',
                after: [.to(duration: Duration.zero, target: 'b')],
              ),
              .composite(id: 'b'),
            ],
          ),
        );
        final (mZero, eZero) = bpZero.compile();
        expect(eZero, isEmpty);
        mZero!.start();
        expect(mZero.getState('a')!.isActive, isTrue);
        async.elapse(Duration.zero);
        async.resolve(mZero.settled);
        expect(mZero.getState('b')!.isActive, isTrue);

        // 2. Same-tick orthogonal timer: r1 exits parallel state at t=1s,
        // cancelling r2's t=1s timer so r2's action never runs.
        var r2Fired = false;
        final bpPar = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    after: [
                      .to(duration: const Duration(seconds: 1), target: 'done'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    after: [
                      .to(
                        duration: const Duration(seconds: 1),
                        action: () => r2Fired = true,
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (mPar, ePar) = bpPar.compile();
        expect(ePar, isEmpty);
        mPar!.start();
        async.elapse(const Duration(seconds: 1));
        async.resolve(mPar.settled);
        expect(mPar.getState('done')!.isActive, isTrue);
        expect(r2Fired, isFalse);
      });

      // 3. Throwing observer.onAsyncError releases _handlingEvent.
      final caught = <Object>[];
      runZonedGuarded(() {
        fakeAsync((async) {
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 's1',
              children: [
                .composite(
                  id: 's1',
                  on: {'recover': .to(target: 's2')},
                  after: [
                    .to(
                      duration: const Duration(seconds: 1),
                      guard: () => throw StateError('timer boom'),
                    ),
                  ],
                ),
                .composite(id: 's2'),
              ],
            ),
          );
          final (m, errors) = bp.compile(
            observer: _ThrowingAsyncErrorObserver(),
          );
          expect(errors, isEmpty);
          m!.start();

          async.elapse(const Duration(seconds: 1));
          expect(m.isHandlingEvent, isFalse);
          async.resolve(m.settled);
          expect(async.resolve(m.handle('recover')), isTrue);
          expect(m.getState('s2')!.isActive, isTrue);
        });
      }, (error, _) => caught.add(error));
      expect(caught, hasLength(1));
      expect(caught.single, isA<StateError>());
    });

    test('Serializer.decode restarts full timer duration from wake-up', () {
      fakeAsync((async) {
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'wait',
            children: [
              .composite(
                id: 'wait',
                after: [
                  .to(duration: const Duration(seconds: 10), target: 'done'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();

        // Advance 7s before serializing.
        async.elapse(const Duration(seconds: 7));
        final snapshot = async.resolve(m1.serializer.encode(m1));
        m1.stop();
        expect(async.pendingTimers, isEmpty);

        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        async.resolve(
          m2!.serializer.decode(
            m2,
            snapshot,
            stateFactory: (id) => id as String,
            eventFactory: (e) => e as String,
            dataFactory: (d) => d,
          ),
        );
        expect(async.pendingTimers, hasLength(1));

        // 9s after decode is NOT enough (full 10s restarted, not remaining 3s).
        async.elapse(const Duration(seconds: 9));
        expect(m2.getState('wait')!.isActive, isTrue);

        async.elapse(const Duration(seconds: 1));
        async.resolve(m2.settled);
        expect(m2.getState('done')!.isActive, isTrue);
      });
    });

    test('supports Duration.to extension and const AfterBlueprint.to with enum '
        'dot-shorthand inference', () {
      fakeAsync((async) {
        final log = <String>[];
        var allowRetry = false;

        final bp = MachineBlueprint<_TimerState, _TimerEvent>(
          root: .composite(
            id: .root,
            initial: .waiting,
            children: [
              .composite(
                id: .waiting,
                on: {.reset: .to(target: .waiting)},
                after: [
                  const Duration(seconds: 2).to(action: () => log.add('warn')),
                  const Duration(
                    seconds: 5,
                  ).to(target: .retrying, guard: () => allowRetry),
                  const AfterBlueprint.to(
                    duration: Duration(seconds: 5),
                    target: .timedOut,
                  ),
                ],
              ),
              .composite(id: .retrying),
              .composite(id: .timedOut),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        async.elapse(const Duration(seconds: 2));
        async.resolve(machine.settled);
        expect(log, ['warn']);
        expect(machine.getState(.waiting)!.isActive, isTrue);

        async.elapse(const Duration(seconds: 3));
        async.resolve(machine.settled);
        expect(log, ['warn']);
        expect(machine.getState(.timedOut)!.isActive, isTrue);

        // Second run: guard passes on Duration.to entry before const fallback.
        allowRetry = true;
        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        async.elapse(const Duration(seconds: 1));
        expect(async.resolve(m2.handle(.reset)), isTrue);
        async.elapse(const Duration(seconds: 5));
        async.resolve(m2.settled);
        expect(m2.getState(.retrying)!.isActive, isTrue);

        // Verify AfterDurationExtension forwards all parameters directly.
        bool guardFn() => true;
        void actionFn() {}
        final ext = const Duration(milliseconds: 500)
            .to<_TimerState, _TimerEvent>(
              target: .retrying,
              guard: guardFn,
              action: actionFn,
              kind: .external,
              history: .deep,
            );
        expect(ext.duration, const Duration(milliseconds: 500));
        expect(ext.target, _TimerState.retrying);
        expect(ext.guard, same(guardFn));
        expect(ext.action, same(actionFn));
        expect(ext.kind, TransitionKind.external);
        expect(ext.history, HistoryType.deep);
      });
    });

    test(
      'copyWith supports after and PlantUmlEncoder emits after(<duration>)',
      () {
        final base = const AfterBlueprint<String, String>.to(
          duration: Duration(seconds: 5),
          target: 'done',
        );
        final updated = base.copyWith(
          duration: const Duration(milliseconds: 250),
          target: (to: null),
          guard: (to: () => true),
          action: (to: () {}),
          kind: .external,
          history: .deep,
        );
        expect(updated.duration, const Duration(milliseconds: 250));
        expect(updated.target, isNull);
        expect(updated.guard, isNotNull);
        expect(updated.action, isNotNull);
        expect(updated.kind, TransitionKind.external);
        expect(updated.history, HistoryType.deep);

        // No-argument copyWith() preserves every field identically.
        final preserved = updated.copyWith();
        expect(preserved.duration, updated.duration);
        expect(preserved.target, updated.target);
        expect(preserved.guard, same(updated.guard));
        expect(preserved.action, same(updated.action));
        expect(preserved.kind, updated.kind);
        expect(preserved.history, updated.history);

        final comp = CompositeBlueprint<String, String>(
          id: 'wait',
        ).copyWith(after: (to: [updated, base]));
        final par =
            ParallelBlueprint<String, String>(
              id: 'p',
              children: [
                comp,
                .composite(id: 'done'),
              ],
            ).copyWith(
              after: (
                to: [
                  Duration.zero.to(target: 'done'),
                  const Duration(minutes: 2).to(target: 'done'),
                  const Duration(hours: 1).to(target: 'done'),
                  const Duration(days: 3).to(target: 'done'),
                  const Duration(microseconds: 500).to(target: 'done'),
                ],
              ),
            );

        expect(comp.after, hasLength(2));
        expect(comp.copyWith(after: (to: null)).after, isNull);
        expect(par.after, hasLength(5));
        expect(par.copyWith(after: (to: null)).after, isNull);

        final uml = MachineBlueprint<String, String>(root: par).toPlantUml();
        expect(uml, contains('wait : after(250ms): [Guard()] / Action()'));
        expect(uml, contains('wait --> done : after(5s)'));
        expect(uml, contains('p --> done : after(0ms)'));
        expect(uml, contains('p --> done : after(2m)'));
        expect(uml, contains('p --> done : after(1h)'));
        expect(uml, contains('p --> done : after(3d)'));
        expect(uml, contains('p --> done : after(500us)'));
      },
    );
  });
}

enum _TimerState { root, waiting, retrying, timedOut }

enum _TimerEvent { reset }

final class _RecordingAsyncErrorObserver
    extends MachineObserver<String, String> {
  final List<(HsmState<String, String>, Object, StackTrace)> errors = [];

  @override
  void onAsyncError(
    HsmState<String, String> state,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add((state, error, stackTrace));
  }
}

final class _ThrowingAsyncErrorObserver
    extends MachineObserver<String, String> {
  @override
  void onAsyncError(
    HsmState<String, String> state,
    Object error,
    StackTrace stackTrace,
  ) {
    throw StateError('observer boom: $error');
  }
}
