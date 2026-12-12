import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'test_observer.dart';

// Test types
enum MyState { root, a1, choice, targetB, targetC, targetD, targetE, missing }

enum MyEvent { e1 }

void main() {
  group('PRD 2.0: ChoiceState Logic', () {
    late Machine<MyState, MyEvent> machine;
    int counter = 0;

    setUp(() {
      counter = 0;
      final machineDef = MachineBlueprint<MyState, MyEvent>(
        name: 'choice-test',
        root: .composite(
          id: MyState.root,
          initial: MyState.a1,
          children: [
            .composite(
              id: MyState.a1,
              on: {MyEvent.e1: .to(target: MyState.choice)},
            ),
            .composite(id: MyState.targetB),
            .composite(id: MyState.targetD),
            .choice(
              id: MyState.choice,
              defaultTransition: .to(
                target: MyState.targetD,
                action: (e, d) => counter++,
              ),
              options: [
                .to(target: MyState.targetB, guard: (e, d) => (d as int) > 10),
              ],
            ),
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

    test('Case 1: Dynamic Guard Selection (Happy Path)', () async {
      // 1. Start in A1
      expect(machine.stateString, contains('State(MyState.a1)'));

      // 2. Dispatch E1 with value 20 (> 10)
      await machine.handle(MyEvent.e1, 20);

      // 3. Should end up in TargetB
      expect(machine.stateString, contains('State(MyState.targetB)'));
      expect(counter, equals(0));
    });

    test('Case 2: Fallback to Default (Else Behavior)', () async {
      // 1. Start in A1
      expect(machine.stateString, contains('State(MyState.a1)'));

      // 2. Dispatch E1 with value 5 (<= 10)
      await machine.handle(MyEvent.e1, 5);

      // 3. Should end up in TargetD (Default)
      expect(machine.stateString, contains('State(MyState.targetD)'));
      // The default handler has the action attached
      expect(counter, equals(1));
    });
  });

  group('ChoiceBlueprint options with TransitionBlueprint.any', () {
    Machine<MyState, MyEvent> compileAndStart(
      List<TransitionBlueprint<MyState, MyEvent>> options, {
      ActionFunction<MyEvent?, Object?>? defaultAction,
    }) {
      final blueprint = MachineBlueprint<MyState, MyEvent>(
        name: 'choice-any-test',
        root: .composite(
          id: .root,
          initial: .a1,
          children: [
            .composite(
              id: .a1,
              on: {.e1: .to(target: .choice)},
            ),
            .composite(id: .targetB),
            .composite(id: .targetC),
            .composite(id: .targetD),
            .composite(id: .targetE),
            .choice(
              id: .choice,
              defaultTransition: .to(target: .targetD, action: defaultAction),
              options: options,
            ),
          ],
        ),
      );
      final (compiled, errors) = blueprint.compile(
        observer: const TestPrintObserver(),
      );
      expect(errors, isEmpty);
      return compiled!..start();
    }

    test(
      'flat TransitionBlueprint.any routes guarded branches and falls back to default',
      () async {
        final actions = <String>[];
        final options = <TransitionBlueprint<MyState, MyEvent>>[
          .any([
            .to(
              target: .targetB,
              guard: (_, d) => (d as int) > 20,
              action: (_, _) => actions.add('B'),
            ),
            .to(
              target: .targetC,
              guard: (_, d) => (d as int) > 10,
              action: (_, _) => actions.add('C'),
            ),
          ]),
        ];

        final hsmB = compileAndStart(
          options,
          defaultAction: (_, _) => actions.add('D'),
        );
        await hsmB.handle(.e1, 25);
        expect(hsmB.getState(.targetB)!.isActive, isTrue);

        final hsmC = compileAndStart(
          options,
          defaultAction: (_, _) => actions.add('D'),
        );
        await hsmC.handle(.e1, 15);
        expect(hsmC.getState(.targetC)!.isActive, isTrue);

        final hsmD = compileAndStart(
          options,
          defaultAction: (_, _) => actions.add('D'),
        );
        await hsmD.handle(.e1, 5);
        expect(hsmD.getState(.targetD)!.isActive, isTrue);

        expect(actions, equals(['B', 'C', 'D']));
      },
    );

    test(
      'nested TransitionBlueprint.any expands branches in declaration order',
      () async {
        final options = <TransitionBlueprint<MyState, MyEvent>>[
          .any([
            .any([
              .to(target: .targetB, guard: (_, d) => (d as int) >= 30),
              .to(target: .targetC, guard: (_, d) => (d as int) >= 20),
            ]),
            .to(target: .targetE, guard: (_, d) => (d as int) >= 10),
          ]),
        ];

        final hsmB = compileAndStart(options);
        await hsmB.handle(.e1, 30);
        expect(hsmB.getState(.targetB)!.isActive, isTrue);

        final hsmC = compileAndStart(options);
        await hsmC.handle(.e1, 20);
        expect(hsmC.getState(.targetC)!.isActive, isTrue);

        final hsmE = compileAndStart(options);
        await hsmE.handle(.e1, 10);
        expect(hsmE.getState(.targetE)!.isActive, isTrue);

        final hsmD = compileAndStart(options);
        await hsmD.handle(.e1, 0);
        expect(hsmD.getState(.targetD)!.isActive, isTrue);
      },
    );

    test(
      'unguarded fallback branch inside TransitionBlueprint.any runs before defaultTransition',
      () async {
        final options = <TransitionBlueprint<MyState, MyEvent>>[
          .any([
            .to(target: .targetB, guard: (_, d) => (d as int) > 10),
            .to(target: .targetC),
          ]),
        ];

        final hsmGuarded = compileAndStart(options);
        await hsmGuarded.handle(.e1, 20);
        expect(hsmGuarded.getState(.targetB)!.isActive, isTrue);

        final hsmFallback = compileAndStart(options);
        await hsmFallback.handle(.e1, 5);
        expect(hsmFallback.getState(.targetC)!.isActive, isTrue);
      },
    );

    test(
      'empty TransitionBlueprint.any compiles cleanly and falls through',
      () async {
        final options = <TransitionBlueprint<MyState, MyEvent>>[
          .any([]),
          .any([.any([])]),
          .to(target: .targetB, guard: (_, d) => (d as int) > 10),
        ];

        final hsmB = compileAndStart(options);
        await hsmB.handle(.e1, 20);
        expect(hsmB.getState(.targetB)!.isActive, isTrue);

        final hsmD = compileAndStart(options);
        await hsmD.handle(.e1, 5);
        expect(hsmD.getState(.targetD)!.isActive, isTrue);
      },
    );

    test(
      'invalid target inside TransitionBlueprint.any reports MissingStateError',
      () {
        final blueprint = MachineBlueprint<MyState, MyEvent>(
          name: 'choice-any-missing-test',
          root: .composite(
            id: .root,
            initial: .a1,
            children: [
              .composite(
                id: .a1,
                on: {.e1: .to(target: .choice)},
              ),
              .composite(id: .targetD),
              .choice(
                id: .choice,
                defaultTransition: .to(target: .targetD),
                options: [
                  .any([.to(target: .missing, guard: (_, _) => true)]),
                ],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(compiled, isNull);
        expect(
          errors,
          contains(
            isA<MissingStateError<MyState>>()
                .having((e) => e.id, 'id', MyState.missing)
                .having((e) => e.sourceId, 'sourceId', MyState.choice),
          ),
        );
      },
    );

    test(
      'choice option with null target reports TransitionError instead of MissingStateError',
      () {
        final blueprint = MachineBlueprint<MyState, MyEvent>(
          name: 'choice-null-target-test',
          root: .composite(
            id: .root,
            initial: .a1,
            children: [
              .composite(
                id: .a1,
                on: {.e1: .to(target: .choice)},
              ),
              .composite(id: .targetD),
              .choice(
                id: .choice,
                defaultTransition: .to(target: .targetD),
                options: [.to(guard: (_, _) => true)],
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile();
        expect(compiled, isNull);
        expect(errors, hasLength(1));
        expect(
          errors,
          contains(
            isA<TransitionError<MyState>>()
                .having((e) => e.baseId, 'baseId', MyState.choice)
                .having((e) => e.targetId, 'targetId', isNull)
                .having(
                  (e) => e.details,
                  'details',
                  'choice option must specify a target state',
                )
                .having(
                  (e) => e.toString(),
                  'toString',
                  'ValidationError: Transition from "${MyState.choice}" '
                      'validation failed: choice option must specify a target state',
                ),
          ),
        );
      },
    );
  });
}
