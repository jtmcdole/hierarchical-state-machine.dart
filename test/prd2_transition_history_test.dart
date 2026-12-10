import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'test_observer.dart';

// Test types
enum MyState { root, s1, s11, s111, s112, s12, s121, s1Final, s2 }

enum MyEvent {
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

void main() {
  group('PRD 2.0: Transition History Logic', () {
    late Machine<MyState, MyEvent> machine;

    setUp(() {
      final machineDef = MachineBlueprint<MyState, MyEvent>(
        name: 'history-test',
        root: .composite(
          id: MyState.root,
          on: {
            MyEvent.toS1: .to(target: MyState.s1),
            MyEvent.toS11: .to(target: MyState.s11),
            MyEvent.toS112: .to(target: MyState.s112),
            MyEvent.toS1HistoryShallow: .to(
              target: MyState.s1,
              history: HistoryType.shallow,
            ),
            MyEvent.toS1HistoryDeep: .to(
              target: MyState.s1,
              history: HistoryType.deep,
            ),
          },
          children: [
            .composite(
              id: MyState.s1,
              initial: MyState.s12,
              on: {
                MyEvent.e1: .to(target: MyState.s2),
                MyEvent.e2: .to(target: MyState.s11),
                MyEvent.finishS1: .to(target: MyState.s1Final),
              },
              children: [
                .composite(
                  id: MyState.s11,
                  initial: MyState.s111,
                  children: [
                    .composite(id: MyState.s111),
                    .composite(id: MyState.s112),
                  ],
                ),
                .composite(id: MyState.s12),
                .finish(id: MyState.s1Final),
              ],
            ),
            .composite(id: MyState.s2),
          ],
        ),
      );

      final (compiled, errors) = machineDef.compile(
        observer: const TestPrintObserver(),
      );
      expect(errors, isEmpty);
      machine = compiled!;
      machine.start();
    });

    test(
      'Shallow history restores direct child but follows child initialState',
      () async {
        // 1. Transition to s112
        await machine.handle(MyEvent.toS112);
        expect(
          machine.stateString,
          contains('s1)/State(MyState.s11)/State(MyState.s112)'),
        );

        // 2. Exit s1 to s2
        await machine.handle(MyEvent.e1);
        expect(machine.stateString, contains('s2)'));

        // 3. Re-enter s1 with Shallow History
        // Since history is shallow, it should restore s11 (the last active direct child).
        // and then follow s11's initialState to s111.
        await machine.handle(MyEvent.toS1HistoryShallow);

        expect(
          machine.stateString,
          contains('s1)/State(MyState.s11)/State(MyState.s111)'),
        );
      },
    );

    test('Deep history restores full recursive path', () async {
      // 1. Transition to s112
      await machine.handle(MyEvent.toS112);
      expect(
        machine.stateString,
        contains('s1)/State(MyState.s11)/State(MyState.s112)'),
      );

      // 2. Exit s1 to s2
      await machine.handle(MyEvent.e1);
      expect(machine.stateString, contains('s2)'));

      // 3. Re-enter s1 with Deep History
      // Should go to travrse to s112
      await machine.handle(MyEvent.toS1HistoryDeep);

      expect(
        machine.stateString,
        contains('s1)/State(MyState.s11)/State(MyState.s112)'),
      );
    });
    group('History Recording', () {
      test(
        'Exiting s1 from s12 records history and entering FinalState clears it',
        () async {
          // Record s11 as s1's prior history first so restoring s12 proves
          // exiting from s12 actually updated history instead of falling back.
          await machine.handle(MyEvent.toS112);
          expect(
            machine.stateString,
            contains('s1)/State(MyState.s11)/State(MyState.s112)'),
          );
          await machine.handle(MyEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Enter s1 -> s12 (initial), then exit s1 to record s12 in history.
          await machine.handle(MyEvent.toS1);
          expect(machine.stateString, contains('s1)/State(MyState.s12)'));
          await machine.handle(MyEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Re-entering s1 with shallow history restores s12.
          await machine.handle(MyEvent.toS1HistoryShallow);
          expect(
            machine.stateString,
            equals('State(MyState.root)/State(MyState.s1)/State(MyState.s12)'),
          );

          // Move to s11 so history becomes s11, then enter FinalState to clear
          // s1's recorded history before exiting s1.
          await machine.handle(MyEvent.e2);
          expect(
            machine.stateString,
            contains('s1)/State(MyState.s11)/State(MyState.s111)'),
          );
          await machine.handle(MyEvent.finishS1);
          expect(machine.getState(MyState.s1Final)?.isActive, isTrue);

          await machine.handle(MyEvent.e1);
          expect(machine.stateString, contains('s2)'));

          // Re-entering s1 with shallow history falls back to initial child s12
          // rather than restoring s11 or s1Final.
          await machine.handle(MyEvent.toS1HistoryShallow);
          expect(
            machine.stateString,
            equals('State(MyState.root)/State(MyState.s1)/State(MyState.s12)'),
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

      final (compiled, errors) = blueprint.compile(
        observer: const TestPrintObserver(),
      );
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
}
