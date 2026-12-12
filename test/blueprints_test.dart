import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

enum _BlueprintStates {
  root,
  sub,
  choice,
  fork,
  parallel,
  region1,
  region2,
  ending,
  term,
}

enum BlueprintEvents { next, alt }

void main() {
  group('BasicBlueprintHelpers', () {
    final composite =
        BasicBlueprint<_BlueprintStates, BlueprintEvents>.composite(
          id: _BlueprintStates.sub,
        );
    final parallel = BasicBlueprint<_BlueprintStates, BlueprintEvents>.parallel(
      id: _BlueprintStates.parallel,
    );
    final choice = BasicBlueprint<_BlueprintStates, BlueprintEvents>.choice(
      id: _BlueprintStates.choice,
      defaultTransition: DefaultTransitionBlueprint.to(
        target: _BlueprintStates.sub,
      ),
    );
    final fork = BasicBlueprint<_BlueprintStates, BlueprintEvents>.fork(
      id: _BlueprintStates.fork,
      transitions: [
        ForkTransitionBlueprint.to(target: _BlueprintStates.region1),
        ForkTransitionBlueprint.to(target: _BlueprintStates.region2),
      ],
    );
    final finalState = BasicBlueprint<_BlueprintStates, BlueprintEvents>.finish(
      id: _BlueprintStates.ending,
    );
    final terminateState =
        BasicBlueprint<_BlueprintStates, BlueprintEvents>.terminate(
          id: _BlueprintStates.term,
        );

    test('isComposite and asComposite', () {
      expect(composite.isComposite, isTrue);
      expect(parallel.isComposite, isFalse);
      expect(choice.isComposite, isFalse);

      expect(composite.asComposite.id, _BlueprintStates.sub);
      expect(() => parallel.asComposite, throwsA(isA<TypeError>()));
    });

    test('isParallel and asParallel', () {
      expect(parallel.isParallel, isTrue);
      expect(composite.isParallel, isFalse);

      expect(parallel.asParallel.id, _BlueprintStates.parallel);
      expect(() => composite.asParallel, throwsA(isA<TypeError>()));
    });

    test('isChoice and asChoice', () {
      expect(choice.isChoice, isTrue);
      expect(composite.isChoice, isFalse);

      expect(choice.asChoice.id, _BlueprintStates.choice);
      expect(() => composite.asChoice, throwsA(isA<TypeError>()));
    });

    test('isFork and asFork', () {
      expect(fork.isFork, isTrue);
      expect(composite.isFork, isFalse);

      expect(fork.asFork.id, _BlueprintStates.fork);
      expect(() => composite.asFork, throwsA(isA<TypeError>()));
    });

    test('isFinal and asFinal', () {
      expect(finalState.isFinal, isTrue);
      expect(composite.isFinal, isFalse);

      expect(finalState.asFinal.id, _BlueprintStates.ending);
      expect(() => composite.asFinal, throwsA(isA<TypeError>()));
    });

    test('isTerminate and asTerminate', () {
      expect(terminateState.isTerminate, isTrue);
      expect(composite.isTerminate, isFalse);

      expect(terminateState.asTerminate.id, _BlueprintStates.term);
      expect(() => composite.asTerminate, throwsA(isA<TypeError>()));
    });
  });

  group('Blueprint copyWith', () {
    group('TransitionBlueprint.copyWith', () {
      test('should copy simple fields', () {
        final original = TransitionBlueprint<String, String>(
          target: 's1',
          kind: TransitionKind.external,
          history: HistoryType.shallow,
        );

        final copied = original.copyWith(
          kind: TransitionKind.local,
          history: HistoryType.deep,
        );

        expect(copied.target, equals('s1'));
        expect(copied.kind, equals(TransitionKind.local));
        expect(copied.history, equals(HistoryType.deep));
      });

      test('should update nullable fields using Record', () {
        final original = TransitionBlueprint<String, String>(target: 's1');

        final copied = original.copyWith(target: (to: 's2'));
        expect(copied.target, equals('s2'));

        final nullTarget = copied.copyWith(target: (to: null));
        expect(nullTarget.target, isNull);
      });

      test('throws UnsupportedError on TransitionBlueprint.any()', () {
        final multi = TransitionBlueprint<String, String>.any([
          .to(target: 's1', guard: (_, _) => true),
          .to(target: 's2'),
        ]);

        expect(
          () => multi.copyWith(target: (to: 's3')),
          throwsUnsupportedError,
        );
      });
    });

    test('DefaultTransitionBlueprintX.copyWith', () {
      final original =
          DefaultTransitionBlueprint<_BlueprintStates, BlueprintEvents>.to(
            target: _BlueprintStates.sub,
            kind: TransitionKind.local,
          );

      final copy = original.copyWith(
        target: _BlueprintStates.ending,
        action: (to: (e, d) {}),
        kind: TransitionKind.external,
        history: HistoryType.shallow,
      );

      expect(copy.target, _BlueprintStates.ending);
      expect(copy.action, isNotNull);
      expect(copy.kind, TransitionKind.external);
      expect(copy.history, HistoryType.shallow);

      final preserved = copy.copyWith();
      expect(preserved.target, copy.target);
      expect(preserved.action, same(copy.action));
      expect(preserved.kind, copy.kind);
      expect(preserved.history, copy.history);

      final copyNullAction = copy.copyWith(action: (to: null));
      expect(copyNullAction.action, isNull);
    });

    test('ForkTransitionBlueprintX.copyWith', () {
      final original =
          ForkTransitionBlueprint<_BlueprintStates, BlueprintEvents>.to(
            target: _BlueprintStates.region1,
          );

      final copy = original.copyWith(
        target: _BlueprintStates.region2,
        action: (to: (e, d) {}),
        history: HistoryType.deep,
      );

      expect(copy.target, _BlueprintStates.region2);
      expect(copy.action, isNotNull);
      expect(copy.history, HistoryType.deep);

      final preserved = copy.copyWith();
      expect(preserved.target, copy.target);
      expect(preserved.action, same(copy.action));
      expect(preserved.history, copy.history);

      final copyNullAction = copy.copyWith(action: (to: null));
      expect(copyNullAction.action, isNull);
    });

    test('CompletionBlueprintX.copyWith', () {
      final original =
          CompletionBlueprint<_BlueprintStates, BlueprintEvents>.to(
            target: _BlueprintStates.sub,
            guard: () => true,
          );

      final copy = original.copyWith(
        target: (to: _BlueprintStates.ending),
        guard: (to: () => false),
        action: (to: () {}),
        kind: TransitionKind.external,
        history: HistoryType.shallow,
      );

      expect(copy.target, _BlueprintStates.ending);
      expect(copy.guard?.call(), isFalse);
      expect(copy.action, isNotNull);
      expect(copy.kind, TransitionKind.external);
      expect(copy.history, HistoryType.shallow);

      final preserved = copy.copyWith();
      expect(preserved.target, copy.target);
      expect(preserved.guard, same(copy.guard));
      expect(preserved.action, same(copy.action));
      expect(preserved.kind, copy.kind);
      expect(preserved.history, copy.history);

      final copyNull = copy.copyWith(
        target: (to: null),
        guard: (to: null),
        action: (to: null),
      );
      expect(copyNull.target, isNull);
      expect(copyNull.guard, isNull);
      expect(copyNull.action, isNull);
    });

    test('DefaultCompletionBlueprintX.copyWith', () {
      void act() {}
      const original = DefaultCompletionBlueprint<_BlueprintStates>.to(
        target: _BlueprintStates.sub,
      );

      final copy = original.copyWith(
        target: _BlueprintStates.ending,
        action: (to: act),
        kind: TransitionKind.external,
        history: HistoryType.deep,
      );
      expect(copy.target, _BlueprintStates.ending);
      expect(copy.action, same(act));
      expect(copy.kind, TransitionKind.external);
      expect(copy.history, HistoryType.deep);

      final preserved = copy.copyWith();
      expect(preserved.target, copy.target);
      expect(preserved.action, same(copy.action));
      expect(preserved.kind, copy.kind);
      expect(preserved.history, copy.history);

      expect(copy.copyWith(action: (to: null)).action, isNull);
    });

    group('CompositeBlueprint.copyWith', () {
      test('should copy simple fields', () {
        final original = CompositeBlueprint<String, String>(
          id: 's1',
          defer: {'e1'},
          children: [.composite(id: 'c1')],
        );

        final copied = original.copyWith(id: 's2', defer: {'e2'});

        expect(copied.id, equals('s2'));
        expect(copied.defer, equals({'e2'}));
        expect(copied.children.length, equals(1));
        expect(copied.children.first.id, equals('c1'));
      });

      test('should update nullable fields using Record', () {
        final original = CompositeBlueprint<String, String>(
          id: 's1',
          on: {'e1': .to(target: 's2')},
          initial: 's2',
        );

        final copied = original.copyWith(
          on: (to: {'e2': .to(target: 's3')}),
          initial: (to: 's3'),
        );

        expect(copied.on?.containsKey('e2'), isTrue);
        expect(copied.on?.containsKey('e1'), isFalse);
        expect(copied.initial, equals('s3'));

        final nullified = copied.copyWith(on: (to: null), initial: (to: null));
        expect(nullified.on, isNull);
        expect(nullified.initial, isNull);
      });
    });

    group('ParallelBlueprint.copyWith', () {
      test('should copy fields and preserve ParallelBlueprint type', () {
        final original = ParallelBlueprint<String, String>(
          id: 'p1',
          children: [.composite(id: 'c1')],
        );

        final copied = original.copyWith(id: 'p2');

        expect(copied, isA<ParallelBlueprint<String, String>>());
        expect(copied.isParallel, isTrue);
        expect(copied.isComposite, isFalse);
        expect(copied.id, equals('p2'));
        expect(copied.children.length, equals(1));
        expect(copied.children.first.id, equals('c1'));
      });
    });

    group('ChoiceBlueprint.copyWith', () {
      test('should copy and preserve omitted fields', () {
        final original = ChoiceBlueprint<_BlueprintStates, BlueprintEvents>(
          id: _BlueprintStates.choice,
          defaultTransition: DefaultTransitionBlueprint.to(
            target: _BlueprintStates.sub,
          ),
        );

        final preservedIdAndDefault = original.copyWith(
          transitions: [
            TransitionBlueprint.to(target: _BlueprintStates.parallel),
          ],
        );
        expect(preservedIdAndDefault.id, _BlueprintStates.choice);
        expect(
          preservedIdAndDefault.defaultTransition,
          same(original.defaultTransition),
        );
        expect(preservedIdAndDefault.transitions, hasLength(1));

        final updatedDefault =
            DefaultTransitionBlueprint<_BlueprintStates, BlueprintEvents>.to(
              target: _BlueprintStates.ending,
            );
        final preservedTransitions = preservedIdAndDefault.copyWith(
          id: _BlueprintStates.root,
          defaultTransition: updatedDefault,
        );
        expect(preservedTransitions.id, _BlueprintStates.root);
        expect(
          preservedTransitions.defaultTransition.target,
          _BlueprintStates.ending,
        );
        expect(
          preservedTransitions.transitions,
          same(preservedIdAndDefault.transitions),
        );

        final copy = original.copyWith(
          id: _BlueprintStates.root,
          defaultTransition: updatedDefault,
          transitions: [
            TransitionBlueprint.to(target: _BlueprintStates.parallel),
          ],
        );
        expect(copy.id, _BlueprintStates.root);
        expect(copy.defaultTransition.target, _BlueprintStates.ending);
        expect(copy.transitions.length, 1);
      });
    });

    group('ForkBlueprint.copyWith', () {
      test('should copy and preserve omitted fields', () {
        final original = ForkBlueprint<_BlueprintStates, BlueprintEvents>(
          id: _BlueprintStates.fork,
          transitions: [
            ForkTransitionBlueprint.to(target: _BlueprintStates.region1),
          ],
        );

        final preservedTransitions = original.copyWith(
          id: _BlueprintStates.root,
        );
        expect(preservedTransitions.id, _BlueprintStates.root);
        expect(preservedTransitions.transitions, same(original.transitions));

        final preservedId = original.copyWith(
          transitions: [
            ForkTransitionBlueprint.to(target: _BlueprintStates.region1),
            ForkTransitionBlueprint.to(target: _BlueprintStates.region2),
          ],
        );
        expect(preservedId.id, _BlueprintStates.fork);
        expect(preservedId.transitions, hasLength(2));

        final copy = original.copyWith(
          id: _BlueprintStates.root,
          transitions: [
            ForkTransitionBlueprint.to(target: _BlueprintStates.region1),
            ForkTransitionBlueprint.to(target: _BlueprintStates.region2),
          ],
        );
        expect(copy.id, _BlueprintStates.root);
        expect(copy.transitions.length, 2);
      });
    });

    group('MachineBlueprint.copyWith', () {
      test('should copy fields', () {
        final original = MachineBlueprint<String, String>(
          name: 'M1',
          root: .composite(id: 'root'),
        );

        final copied = original.copyWith(name: (to: 'M2'));

        expect(copied.name, equals('M2'));
        expect(copied.root.id, equals('root'));

        final nullName = copied.copyWith(name: (to: null));
        expect(nullName.name, isNull);
      });
    });
  });

  group('Blueprint replaceState and findState', () {
    final complexBlueprint = MachineBlueprint<String, String>(
      name: 'Complex Machine',
      root: .composite(
        id: 'root',
        children: [
          .composite(
            id: 'c1',
            children: [
              .finish(id: 'f1'),
              .choice(
                id: 'choice1',
                defaultTransition: .to(target: 'f1'),
              ),
            ],
          ),
          .parallel(
            id: 'p1',
            children: [
              .composite(id: 'r1'),
              .composite(id: 'r2'),
            ],
          ),
          .fork(
            id: 'fork1',
            transitions: [
              .to(target: 'r1'),
              .to(target: 'r2'),
            ],
          ),
          .terminate(id: 't1'),
        ],
      ),
    );

    group('findState', () {
      test('should find states at various depths', () {
        expect(complexBlueprint.root.findState('root')?.id, equals('root'));
        expect(complexBlueprint.root.findState('c1')?.id, equals('c1'));
        expect(complexBlueprint.root.findState('f1')?.id, equals('f1'));
        expect(
          complexBlueprint.root.findState('choice1')?.id,
          equals('choice1'),
        );
        expect(complexBlueprint.root.findState('p1')?.id, equals('p1'));
        expect(complexBlueprint.root.findState('r1')?.id, equals('r1'));
        expect(complexBlueprint.root.findState('fork1')?.id, equals('fork1'));
        expect(complexBlueprint.root.findState('t1')?.id, equals('t1'));
      });

      test('should return null if state not found', () {
        expect(complexBlueprint.root.findState('missing'), isNull);
      });

      test('MachineBlueprint.findState delegates to root', () {
        expect(complexBlueprint.findState('root')?.id, equals('root'));
        expect(complexBlueprint.findState('choice1')?.id, equals('choice1'));
        expect(complexBlueprint.findState('r2')?.id, equals('r2'));
        expect(complexBlueprint.findState('missing'), isNull);
      });

      test('findState searches children of a ParallelBlueprint directly', () {
        final parallel = ParallelBlueprint<String, String>(
          id: 'p1',
          children: [
            .composite(id: 'r1'),
            .composite(id: 'r2'),
          ],
        );

        expect(parallel.findState('p1'), same(parallel));
        expect(parallel.findState('r2')?.id, equals('r2'));
        expect(parallel.findState('missing'), isNull);
      });
    });

    group('replaceState', () {
      test('should replace a leaf state (Final)', () {
        final updated = complexBlueprint.replaceState(
          'f1',
          (found) => .finish(id: 'f1_updated'),
        );

        expect(updated.root.findState('f1'), isNull);
        expect(updated.root.findState('f1_updated'), isNotNull);
        // Verify structure remains
        expect(updated.root.findState('c1'), isNotNull);
      });

      test('should replace a Choice state and preserve parent structure', () {
        final updated = complexBlueprint.replaceState(
          'choice1',
          (found) => found.asChoice.copyWith(id: 'choice1_updated'),
        );

        expect(updated.root.findState('choice1'), isNull);
        expect(updated.root.findState('choice1_updated'), isNotNull);
        expect(updated.root.findState('c1'), isNotNull);
      });

      test(
        'should replace a state inside a Parallel region and preserve Parallel type',
        () {
          final updated = complexBlueprint.replaceState(
            'r1',
            (found) => found.asComposite.copyWith(id: 'r1_updated'),
          );

          expect(updated.root.findState('r1'), isNull);
          expect(updated.root.findState('r1_updated'), isNotNull);
          final p1 = updated.root.findState('p1');
          expect(p1, isNotNull);
          expect(
            p1,
            isA<ParallelBlueprint<String, String>>(),
            reason: 'Parallel state should not be demoted to Composite',
          );
        },
      );

      test('should replace a Fork state', () {
        final updated = complexBlueprint.replaceState(
          'fork1',
          (found) => found.asFork.copyWith(id: 'fork1_updated'),
        );

        expect(updated.root.findState('fork1'), isNull);
        expect(updated.root.findState('fork1_updated'), isNotNull);
      });

      test('should replace a Terminate state', () {
        final updated = complexBlueprint.replaceState(
          't1',
          (found) => .terminate(id: 't1_updated'),
        );

        expect(updated.root.findState('t1'), isNull);
        expect(updated.root.findState('t1_updated'), isNotNull);
      });

      test('should update multiple attributes via copyWith in transform', () {
        final updated = complexBlueprint.replaceState(
          'c1',
          (found) => found.asComposite.copyWith(
            initial: (to: 'f1'),
            defer: {'EVENT_A'},
          ),
        );

        final c1 = updated.root.findState('c1')!.asComposite;
        expect(c1.initial, equals('f1'));
        expect(c1.defer, contains('EVENT_A'));
      });

      test('should return identical blueprint if id not found', () {
        final updated = complexBlueprint.replaceState(
          'missing',
          (found) => .composite(id: 'should_not_happen'),
        );

        expect(identical(updated, complexBlueprint), isTrue);
      });

      test('should maintain immutability (original is unchanged)', () {
        complexBlueprint.replaceState(
          'root',
          (found) => .composite(id: 'new_root'),
        );

        expect(complexBlueprint.root.id, equals('root'));
      });
    });

    test(
      'const MachineBlueprint supports const constructors for every transition '
      'blueprint type',
      () {
        const bp = MachineBlueprint<String, String>(
          name: 'ConstMachine',
          root: .composite(
            id: 'root',
            initial: 'idle',
            shallowHistoryDefault: .to(target: 'idle'),
            deepHistoryDefault: .to(target: 'done'),
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'choose')},
                after: [.to(duration: Duration(seconds: 10), target: 'done')],
              ),
              .choice(
                id: 'choose',
                defaultTransition: .to(target: 'fork'),
                transitions: [.to(target: 'done')],
              ),
              .fork(
                id: 'fork',
                transitions: [
                  .to(target: 'r1a'),
                  .to(target: 'r2a'),
                ],
              ),
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1a',
                    children: [
                      .composite(
                        id: 'r1a',
                        completion: [.to(target: 'join')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2a',
                    children: [
                      .composite(
                        id: 'r2a',
                        completion: [.to(target: 'join')],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'join',
                transitions: [.to(target: 'done')],
                defaultTransition: .to(target: 'done'),
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        expect(machine, isNotNull);
        machine!.start();
        expect(machine.getState('idle')!.isActive, isTrue);
        machine.stop();
      },
    );
  });
}
