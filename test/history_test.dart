import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

enum _TransitionState { root, s1, s11, s111, s112, s12, s1Final, s2 }

enum _TransitionEvent {
  e1,
  e2,
  toS1,
  toS11,
  toS112,
  toS1HistoryShallow,
  toS1HistoryDeep,
  finishS1,
}

enum _FallbackState {
  root,
  idle,
  work,
  dashboard,
  editor,
  draft,
  review,
  editorDone,
  workDone,
}

enum _FallbackEvent {
  enterWork,
  resumeDeep,
  openEditor,
  toReview,
  finishEditor,
  finishWork,
  leaveWork,
}

enum _ParallelState { root, p, a, a1, a2, a2_1, a2_2, b, b1, b2, idle }

enum _ParallelEvent {
  toPDeep,
  toBDeep,
  toAShallow,
  toA2Shallow,
  toPB2,
  toA2,
  toA2_2,
  toB2,
  toIdle,
}

enum _ShallowState { root, a, a1, a11, a111, b }

enum _ShallowEvent { toB, toAShallow, toA1Shallow }

void main() {
  group('Transition History Logic', () {
    late Machine<_TransitionState, _TransitionEvent> machine;

    setUp(() {
      final machineDef = MachineBlueprint<_TransitionState, _TransitionEvent>(
        name: 'history-test',
        root: .composite(
          id: _TransitionState.root,
          on: {
            _TransitionEvent.toS1: .to(target: _TransitionState.s1),
            _TransitionEvent.toS11: .to(target: _TransitionState.s11),
            _TransitionEvent.toS112: .to(target: _TransitionState.s112),
            _TransitionEvent.toS1HistoryShallow: .to(
              target: _TransitionState.s1,
              history: HistoryType.shallow,
            ),
            _TransitionEvent.toS1HistoryDeep: .to(
              target: _TransitionState.s1,
              history: HistoryType.deep,
            ),
          },
          children: [
            .composite(
              id: _TransitionState.s1,
              initial: _TransitionState.s12,
              on: {
                _TransitionEvent.e1: .to(target: _TransitionState.s2),
                _TransitionEvent.e2: .to(target: _TransitionState.s11),
                _TransitionEvent.finishS1: .to(
                  target: _TransitionState.s1Final,
                ),
              },
              children: [
                .composite(
                  id: _TransitionState.s11,
                  initial: _TransitionState.s111,
                  children: [
                    .composite(id: _TransitionState.s111),
                    .composite(id: _TransitionState.s112),
                  ],
                ),
                .composite(id: _TransitionState.s12),
                .finish(id: _TransitionState.s1Final),
              ],
            ),
            .composite(id: _TransitionState.s2),
          ],
        ),
      );

      final (compiled, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine = compiled!;
      machine.start();
    });

    test(
      'Shallow history restores direct child but follows child initialState',
      () async {
        // 1. Transition to s112
        await machine.handle(_TransitionEvent.toS112);
        expect(
          machine.stateString,
          contains(
            's1)/State(_TransitionState.s11)/State(_TransitionState.s112)',
          ),
        );

        // 2. Exit s1 to s2
        await machine.handle(_TransitionEvent.e1);
        expect(machine.stateString, contains('s2)'));

        // 3. Re-enter s1 with Shallow History
        // Since history is shallow, it should restore s11 (the last active direct child).
        // and then follow s11's initialState to s111.
        await machine.handle(_TransitionEvent.toS1HistoryShallow);

        expect(
          machine.stateString,
          contains(
            's1)/State(_TransitionState.s11)/State(_TransitionState.s111)',
          ),
        );
      },
    );

    test('Deep history restores full recursive path', () async {
      // 1. Transition to s112
      await machine.handle(_TransitionEvent.toS112);
      expect(
        machine.stateString,
        contains(
          's1)/State(_TransitionState.s11)/State(_TransitionState.s112)',
        ),
      );

      // 2. Exit s1 to s2
      await machine.handle(_TransitionEvent.e1);
      expect(machine.stateString, contains('s2)'));

      // 3. Re-enter s1 with Deep History
      await machine.handle(_TransitionEvent.toS1HistoryDeep);

      expect(
        machine.stateString,
        contains(
          's1)/State(_TransitionState.s11)/State(_TransitionState.s112)',
        ),
      );
    });

    group('History Recording', () {
      test(
        'Exiting s1 from s12 records history and entering FinalState clears it',
        () async {
          // Record s11 as s1's prior history first so restoring s12 proves
          // exiting from s12 actually updated history instead of falling back.
          await machine.handle(_TransitionEvent.toS112);
          expect(
            machine.stateString,
            contains(
              's1)/State(_TransitionState.s11)/State(_TransitionState.s112)',
            ),
          );
          await machine.handle(_TransitionEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Enter s1 -> s12 (initial), then exit s1 to record s12 in history.
          await machine.handle(_TransitionEvent.toS1);
          expect(
            machine.stateString,
            contains('s1)/State(_TransitionState.s12)'),
          );
          await machine.handle(_TransitionEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Re-entering s1 with shallow history restores s12.
          await machine.handle(_TransitionEvent.toS1HistoryShallow);
          expect(
            machine.stateString,
            equals(
              'State(_TransitionState.root)/State(_TransitionState.s1)/'
              'State(_TransitionState.s12)',
            ),
          );

          // Move to s11 so history becomes s11, then enter FinalState to clear
          // s1's recorded history before exiting s1.
          await machine.handle(_TransitionEvent.e2);
          expect(
            machine.stateString,
            contains(
              's1)/State(_TransitionState.s11)/State(_TransitionState.s111)',
            ),
          );
          await machine.handle(_TransitionEvent.finishS1);
          expect(machine.getState(_TransitionState.s1Final)?.isActive, isTrue);

          await machine.handle(_TransitionEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Re-entering s1 with shallow history falls back to initial child s12
          // rather than restoring s11 or s1Final.
          await machine.handle(_TransitionEvent.toS1HistoryShallow);
          expect(
            machine.stateString,
            equals(
              'State(_TransitionState.root)/State(_TransitionState.s1)/'
              'State(_TransitionState.s12)',
            ),
          );
        },
      );
    });
  });

  group('Deep history fallback to initial state', () {
    (Machine<_FallbackState, _FallbackEvent>, List<String>) buildMachine() {
      final log = <String>[];
      final blueprint = MachineBlueprint<_FallbackState, _FallbackEvent>(
        name: 'deep-history-fallback',
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {
                .enterWork: .to(target: .work),
                .resumeDeep: .to(target: .work, history: .deep),
              },
            ),
            .composite(
              id: .work,
              initial: .dashboard,
              initialAction: () => log.add('work.initial'),
              on: {
                .leaveWork: .to(target: .idle),
                .finishWork: .to(target: .workDone),
              },
              children: [
                .composite(
                  id: .dashboard,
                  on: {.openEditor: .to(target: .editor)},
                ),
                .composite(
                  id: .editor,
                  initial: .draft,
                  initialAction: () => log.add('editor.initial'),
                  on: {.finishEditor: .to(target: .editorDone)},
                  children: [
                    .composite(
                      id: .draft,
                      on: {.toReview: .to(target: .review)},
                    ),
                    .composite(id: .review),
                    .finish(id: .editorDone),
                  ],
                ),
                .finish(id: .workDone),
              ],
            ),
          ],
        ),
      );

      final (compiled, errors) = blueprint.compile();
      expect(errors, isEmpty);
      final m = compiled!;
      m.start();
      return (m, log);
    }

    test(
      'enters initial child and runs initialAction on unvisited composite',
      () async {
        final (m, log) = buildMachine();
        expect(m.getState(.idle)?.isActive, isTrue);

        await m.handle(.resumeDeep);

        expect(
          m.stateString,
          equals(
            'State(_FallbackState.root)/State(_FallbackState.work)/'
            'State(_FallbackState.dashboard)',
          ),
        );
        expect(log, equals(['work.initial']));
      },
    );

    test(
      'falls back to initial child after FinalState clears history',
      () async {
        final (m, log) = buildMachine();

        // Visit work -> dashboard -> editor -> review, then complete work.
        await m.handle(.enterWork);
        await m.handle(.openEditor);
        await m.handle(.toReview);
        expect(m.getState(.review)?.isActive, isTrue);

        await m.handle(.finishWork);
        expect(m.getState(.workDone)?.isActive, isTrue);

        await m.handle(.leaveWork);
        expect(m.getState(.idle)?.isActive, isTrue);

        log.clear();

        // Re-entering work with deep history must fall back to dashboard.
        await m.handle(.resumeDeep);

        expect(
          m.stateString,
          equals(
            'State(_FallbackState.root)/State(_FallbackState.work)/'
            'State(_FallbackState.dashboard)',
          ),
        );
        expect(log, equals(['work.initial']));
      },
    );

    test(
      'falls back to sub-composite initial child when nested history is null',
      () async {
        final (m, log) = buildMachine();

        // Enter work -> dashboard -> editor -> review, then clear only
        // editor's history via editorDone while work remembers editor.
        await m.handle(.enterWork);
        await m.handle(.openEditor);
        await m.handle(.toReview);
        expect(m.getState(.review)?.isActive, isTrue);

        await m.handle(.finishEditor);
        expect(m.getState(.editorDone)?.isActive, isTrue);

        await m.handle(.leaveWork);
        expect(m.getState(.idle)?.isActive, isTrue);

        log.clear();

        // Re-entering work with deep history restores editor (not dashboard),
        // and editor falls back to its initial child draft.
        await m.handle(.resumeDeep);

        expect(
          m.stateString,
          equals(
            'State(_FallbackState.root)/State(_FallbackState.work)/'
            'State(_FallbackState.editor)/State(_FallbackState.draft)',
          ),
        );
        expect(log, equals(['editor.initial']));
      },
    );
  });

  group('Shallow history without child initial states', () {
    late Machine<_ShallowState, _ShallowEvent> hsm;

    setUp(() {
      final blueprint = MachineBlueprint<_ShallowState, _ShallowEvent>(
        root: .composite(
          id: .root,
          initial: .a111,
          on: {
            .toB: .to(target: .b),
            .toAShallow: .to(target: .a, history: .shallow),
            .toA1Shallow: .to(target: .a1, history: .shallow),
          },
          children: [
            .composite(id: .b),
            .composite(
              id: .a,
              children: [
                .composite(
                  id: .a1,
                  children: [
                    .composite(
                      id: .a11,
                      children: [.composite(id: .a111)],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (machine, errors) = blueprint.compile();
      expect(errors, isEmpty);
      hsm = machine!;
      hsm.start();
    });

    test('shallow history taken from nested transition', () async {
      expect(hsm.getState(.a111)!.isActive, isTrue);
      await hsm.handle(.toB);
      expect(hsm.getState(.b)?.isActive, isTrue);
      expect(hsm.getState(.a)?.isActive, isFalse);
      expect(hsm.getState(.a1)?.isActive, isFalse);
      expect(hsm.getState(.a11)?.isActive, isFalse);
      expect(hsm.getState(.a111)?.isActive, isFalse);

      expect(
        hsm.stateString,
        'State(_ShallowState.root)/State(_ShallowState.b)',
      );

      await hsm.handle(.toA1Shallow);
      expect(hsm.getState(.b)?.isActive, isFalse);
      expect(hsm.getState(.a)?.isActive, isTrue);
      expect(hsm.getState(.a1)?.isActive, isTrue);
      expect(hsm.getState(.a11)?.isActive, isTrue);
      expect(hsm.getState(.a111)?.isActive, isFalse);
      expect(
        hsm.stateString,
        'State(_ShallowState.root)/State(_ShallowState.a)/'
        'State(_ShallowState.a1)/State(_ShallowState.a11)',
      );
    });

    test('shallow history on outer composite stops at direct child', () async {
      expect(hsm.getState(.a111)!.isActive, isTrue);
      await hsm.handle(.toB);
      expect(hsm.getState(.b)?.isActive, isTrue);
      expect(hsm.getState(.a)?.isActive, isFalse);
      expect(hsm.getState(.a1)?.isActive, isFalse);
      expect(hsm.getState(.a11)?.isActive, isFalse);
      expect(hsm.getState(.a111)?.isActive, isFalse);
      expect(
        hsm.stateString,
        'State(_ShallowState.root)/State(_ShallowState.b)',
      );

      await hsm.handle(.toAShallow);
      expect(hsm.getState(.b)?.isActive, isFalse);
      expect(hsm.getState(.a)?.isActive, isTrue);
      expect(hsm.getState(.a1)?.isActive, isTrue);
      expect(hsm.getState(.a11)?.isActive, isFalse);
      expect(hsm.getState(.a111)?.isActive, isFalse);
      expect(
        hsm.stateString,
        'State(_ShallowState.root)/State(_ShallowState.a)/'
        'State(_ShallowState.a1)',
      );
    });
  });

  group('Parallel State History', () {
    late Machine<_ParallelState, _ParallelEvent> hsm;

    setUp(() {
      final machineDef = MachineBlueprint<_ParallelState, _ParallelEvent>(
        name: 'parallel-history',
        root: .composite(
          id: .root,
          initial: .p,
          on: {
            .toIdle: .to(target: .idle),
            .toPDeep: .to(target: .p, history: .deep),
            .toBDeep: .to(target: .b, history: .deep),
            .toAShallow: .to(target: .a, history: .shallow),
            .toA2Shallow: .to(target: .a2, history: .shallow),
            .toPB2: .to(target: .b2),
          },
          children: [
            .parallel(
              id: .p,
              children: [
                .composite(
                  id: .a,
                  initial: .a1,
                  on: {
                    .toA2: .to(target: .a2),
                    .toA2_2: .to(target: .a2_2),
                  },
                  children: [
                    .composite(id: .a1),
                    .composite(
                      id: .a2,
                      initial: .a2_1,
                      children: [
                        .composite(id: .a2_1),
                        .composite(id: .a2_2),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: .b,
                  initial: .b1,
                  on: {.toB2: .to(target: .b2)},
                  children: [
                    .composite(id: .b1),
                    .composite(id: .b2),
                  ],
                ),
              ],
            ),
            .composite(id: .idle),
          ],
        ),
      );

      final (compiled, errors) = machineDef.compile();
      expect(errors, isEmpty);
      hsm = compiled!;
      hsm.start();
    });

    // Helper to reach configuration: {P, A:{A2:{A2_2}}, B:{B2}}
    Future<void> setupActiveConfig() async {
      await hsm.handle(.toA2_2);
      await hsm.handle(.toB2);

      expect(hsm.stateString, contains('State(_ParallelState.a2_2)'));
      expect(hsm.stateString, contains('State(_ParallelState.b2)'));
    }

    test('Deep history restores full recursive state (A2_2, B2)', () async {
      await setupActiveConfig();

      await hsm.handle(.toIdle);
      expect(hsm.stateString, contains('State(_ParallelState.idle)'));

      await hsm.handle(.toPDeep);

      expect(hsm.stateString, contains('State(_ParallelState.a2_2)'));
      expect(hsm.stateString, contains('State(_ParallelState.b2)'));
    });

    test('Shallow history to A2 restores A2_2', () async {
      await setupActiveConfig();

      await hsm.handle(.toIdle);
      expect(
        hsm.stateString,
        'State(_ParallelState.root)/State(_ParallelState.idle)',
      );

      await hsm.handle(.toA2Shallow);

      expect(
        hsm.stateString,
        contains(
          'State(_ParallelState.a)/State(_ParallelState.a2)/'
          'State(_ParallelState.a2_2)',
        ),
      );
      expect(
        hsm.stateString,
        contains('State(_ParallelState.b)/State(_ParallelState.b1)'),
        reason: 'b initial path taken to b1',
      );
    });

    test(
      'Shallow history to A restores A2 and enters A2 default (A2_1)',
      () async {
        await setupActiveConfig();

        await hsm.handle(.toIdle);
        expect(
          hsm.stateString,
          'State(_ParallelState.root)/State(_ParallelState.idle)',
        );

        await hsm.handle(.toAShallow);

        expect(
          hsm.stateString,
          contains(
            'State(_ParallelState.a)/State(_ParallelState.a2)/'
            'State(_ParallelState.a2_1)',
          ),
        );
        expect(
          hsm.stateString,
          contains('State(_ParallelState.b)/State(_ParallelState.b1)'),
          reason: 'b initial path taken to b1',
        );
      },
    );

    test('Deep history on B restores B2', () async {
      await setupActiveConfig();

      await hsm.handle(.toIdle);
      expect(
        hsm.stateString,
        'State(_ParallelState.root)/State(_ParallelState.idle)',
      );

      await hsm.handle(.toBDeep);

      expect(
        hsm.stateString,
        contains('State(_ParallelState.b)/State(_ParallelState.b2)'),
        reason: 'b initial path taken to b2',
      );
      expect(
        hsm.stateString,
        contains('State(_ParallelState.a)/State(_ParallelState.a1)'),
        reason: 'a initial path taken for A',
      );
      expect(hsm.getState(.b2)?.isActive, isTrue);
    });

    test(
      'Transition to explicit sibling (B2) resets other region (A1)',
      () async {
        await setupActiveConfig();

        await hsm.handle(.toIdle);
        await hsm.handle(.toPB2);

        expect(hsm.stateString, contains('State(_ParallelState.b2)'));
        expect(hsm.stateString, contains('State(_ParallelState.a1)'));
      },
    );
  });

  group('Parallel shallow target are illegal for', () {
    Matcher isTransitionError({
      required String baseId,
      required String targetId,
      required String details,
    }) => isA<TransitionError<String>>()
        .having((e) => e.baseId, 'baseId', baseId)
        .having((e) => e.targetId, 'targetId', targetId)
        .having((e) => e.details, 'details', details);

    test('transitions', () {
      final def = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          on: {
            'deep': .to(target: 'p', history: .deep),
            'shallow': .to(target: 'p', history: .shallow),
          },
          children: [
            .composite(id: 'a'),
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

      final (machine, errors) = def.compile();
      expect(machine, isNull);
      expect(errors, hasLength(1));
      expect(
        errors,
        contains(
          isTransitionError(
            baseId: 'root',
            targetId: 'p',
            details: 'cannot target parallel state with shallow history',
          ),
        ),
      );
    });

    test('choice', () {
      final def = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .choice(
              id: 'c',
              defaultTransition: .to(target: 'p', history: .shallow),
              transitions: [.to(target: 'p', history: .shallow)],
            ),
            .composite(id: 'a'),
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

      final (machine, errors) = def.compile();
      expect(machine, isNull);
      expect(errors, hasLength(2));
      expect(
        errors,
        containsAll([
          isTransitionError(
            baseId: 'c',
            targetId: 'p',
            details:
                'choice default transition cannot target parallel state with shallow history',
          ),
          isTransitionError(
            baseId: 'c',
            targetId: 'p',
            details:
                'choice optional transition cannot target parallel state with shallow history',
          ),
        ]),
      );
    });

    test('forks', () {
      final def = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .fork(
              id: 'c',
              transitions: [.to(target: 'p', history: .shallow)],
            ),
            .composite(id: 'a'),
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

      final (machine, errors) = def.compile();
      expect(machine, isNull);
      expect(
        errors,
        contains(
          isTransitionError(
            baseId: 'c',
            targetId: 'p',
            details:
                'fork transition cannot target parallel state with shallow history',
          ),
        ),
      );
    });

    test('completions', () {
      final def = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .composite(
              id: 'a',
              completion: [.to(target: 'p', history: .shallow)],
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

      final (machine, errors) = def.compile();
      expect(machine, isNull);
      expect(
        errors,
        contains(
          isTransitionError(
            baseId: 'a',
            targetId: 'p',
            details:
                'completion cannot target parallel state with shallow history',
          ),
        ),
      );
    });
  });

  group('Default History Transitions (PSSM §8.5.7.4)', () {
    test(
      'History 001-B: deepHistoryDefault fires on first visit, skipped on second',
      () async {
        final log = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            on: {
              'toDeep': .to(target: 's1', history: .deep),
              'leave': .to(target: 'idle'),
            },
            children: [
              .composite(id: 'idle'),
              .composite(
                id: 's1',
                entry: () => log.add('s1.enter'),
                initial: 's11',
                initialAction: () => log.add('s1.init'),
                deepHistoryDefault: .to(
                  target: 's12',
                  action: () => log.add('s1.deepDefault'),
                ),
                children: [
                  .composite(id: 's11', entry: () => log.add('s11.enter')),
                  .composite(
                    id: 's12',
                    entry: () => log.add('s12.enter'),
                    initial: 's12a',
                    children: [
                      .composite(
                        id: 's12a',
                        entry: () => log.add('s12a.enter'),
                        on: {'move': .to(target: 's12b')},
                      ),
                      .composite(
                        id: 's12b',
                        entry: () => log.add('s12b.enter'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // First visit via deep history takes deepHistoryDefault -> s12 -> s12a.
        await machine.handle('toDeep');
        expect(machine.getState('s12a')!.isActive, isTrue);
        expect(log, ['s1.enter', 's1.deepDefault', 's12.enter', 's12a.enter']);

        // Advance to s12b, leave s1, and re-enter via deep history.
        await machine.handle('move');
        await machine.handle('leave');
        log.clear();

        await machine.handle('toDeep');
        expect(machine.getState('s12b')!.isActive, isTrue);
        expect(log, ['s1.enter', 's12.enter', 's12b.enter']);
      },
    );

    test('History 002-D: shallowHistoryDefault fires on first visit and after '
        'FinalState clears history', () async {
      final log = <String>[];
      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          on: {
            'toShallow': .to(target: 's1', history: .shallow),
            'leave': .to(target: 'idle'),
          },
          children: [
            .composite(id: 'idle'),
            .composite(
              id: 's1',
              entry: () => log.add('s1.enter'),
              initial: 's11',
              shallowHistoryDefault: .to(
                target: 's12',
                action: () => log.add('s1.shallowDefault'),
              ),
              children: [
                .composite(
                  id: 's11',
                  entry: () => log.add('s11.enter'),
                  on: {'fin': .to(target: 's1f')},
                ),
                .composite(
                  id: 's12',
                  entry: () => log.add('s12.enter'),
                  on: {'to11': .to(target: 's11')},
                ),
                .finish(id: 's1f'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      // First visit: no history -> shallowHistoryDefault -> s12.
      await machine.handle('toShallow');
      expect(machine.getState('s12')!.isActive, isTrue);
      expect(log, ['s1.enter', 's1.shallowDefault', 's12.enter']);

      // Move to s11, leave, re-enter via shallow history -> restores s11.
      await machine.handle('to11');
      await machine.handle('leave');
      log.clear();
      await machine.handle('toShallow');
      expect(machine.getState('s11')!.isActive, isTrue);
      expect(log, ['s1.enter', 's11.enter']);

      // Enter FinalState (clears s1 history), leave, re-enter via shallow
      // history -> shallowHistoryDefault runs again!
      await machine.handle('fin');
      await machine.handle('leave');
      log.clear();
      await machine.handle('toShallow');
      expect(machine.getState('s12')!.isActive, isTrue);
      expect(log, ['s1.enter', 's1.shallowDefault', 's12.enter']);
    });

    test(
      'supports distinct shallowHistoryDefault, deepHistoryDefault, and initial '
      'on one composite',
      () async {
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            on: {
              'normal': .to(target: 's1'),
              'shallow': .to(target: 's1', history: .shallow),
              'deep': .to(target: 's1', history: .deep),
            },
            children: [
              .composite(id: 'idle'),
              .composite(
                id: 's1',
                initial: 'a',
                shallowHistoryDefault: .to(target: 'b'),
                deepHistoryDefault: .to(target: 'c'),
                children: [
                  .composite(id: 'a'),
                  .composite(id: 'b'),
                  .composite(id: 'c'),
                ],
              ),
            ],
          ),
        );

        final (mNormal, e1) = bp.compile();
        expect(e1, isEmpty);
        mNormal!.start();
        await mNormal.handle('normal');
        expect(mNormal.getState('a')!.isActive, isTrue);

        final (mShallow, e2) = bp.compile();
        expect(e2, isEmpty);
        mShallow!.start();
        await mShallow.handle('shallow');
        expect(mShallow.getState('b')!.isActive, isTrue);

        final (mDeep, e3) = bp.compile();
        expect(e3, isEmpty);
        mDeep!.start();
        await mDeep.handle('deep');
        expect(mDeep.getState('c')!.isActive, isTrue);

        // Missing matching history default falls back to initial.
        final bpOnlyShallow = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            on: {'deep': .to(target: 's1', history: .deep)},
            children: [
              .composite(id: 'idle'),
              .composite(
                id: 's1',
                initial: 'a',
                shallowHistoryDefault: .to(target: 'b'),
                children: [
                  .composite(id: 'a'),
                  .composite(id: 'b'),
                ],
              ),
            ],
          ),
        );
        final (mFallback, e4) = bpOnlyShallow.compile();
        expect(e4, isEmpty);
        mFallback!.start();
        await mFallback.handle('deep');
        expect(mFallback.getState('a')!.isActive, isTrue);
      },
    );

    test('validates missing and non-descendant history default targets', () {
      final bpMissing = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .composite(
              id: 's1',
              shallowHistoryDefault: .to(target: 'ghost1'),
              deepHistoryDefault: .to(target: 'ghost2'),
            ),
          ],
        ),
      );
      final (m1, e1) = bpMissing.compile();
      expect(m1, isNull);
      expect(e1.whereType<MissingStateError<String>>(), hasLength(2));

      final bpNonDescendant = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .composite(
              id: 's1',
              shallowHistoryDefault: .to(target: 's1'),
              deepHistoryDefault: .to(target: 'outside'),
            ),
            .composite(id: 'outside'),
          ],
        ),
      );
      final (m2, e2) = bpNonDescendant.compile();
      expect(m2, isNull);
      expect(e2.whereType<InvalidInitialStateError<String>>(), hasLength(2));
    });

    test(
      'copyWith supports history defaults and PlantUmlEncoder emits [H] / [H*]',
      () {
        void act() {}
        final h1 = const HistoryDefaultBlueprint<String, String>.to(
          target: 'a',
        ).copyWith(target: 'b', action: (to: act));
        expect(h1.target, 'b');
        expect(h1.action, same(act));
        final preserved = h1.copyWith();
        expect(preserved.target, h1.target);
        expect(preserved.action, same(h1.action));
        expect(h1.copyWith(action: (to: null)).action, isNull);

        final h2 = const HistoryDefaultBlueprint<String, String>.to(
          target: 'c space',
        );

        final comp =
            CompositeBlueprint<String, String>(
              id: 's1',
              children: [
                .composite(id: 'b'),
                .composite(id: 'c space'),
              ],
            ).copyWith(
              shallowHistoryDefault: (to: h1),
              deepHistoryDefault: (to: h2),
            );
        expect(comp.shallowHistoryDefault, same(h1));
        expect(comp.deepHistoryDefault, same(h2));
        expect(
          comp
              .copyWith(shallowHistoryDefault: (to: null))
              .shallowHistoryDefault,
          isNull,
        );
        expect(
          comp.copyWith(deepHistoryDefault: (to: null)).deepHistoryDefault,
          isNull,
        );

        final uml = MachineBlueprint<String, String>(root: comp).toPlantUml();
        expect(uml, contains('  [H] --> b : / Action()'));
        expect(uml, contains('  [H*] --> c_space'));
      },
    );
  });
}
