import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

void main() {
  group('PlantUmlEncoder Foundation', () {
    test('MachineBlueprint extension toPlantUml exists', () {
      final blueprint = MachineBlueprint(
        name: 'SimpleMachine',
        root: .composite(
          id: 'Root',
          children: [.composite(id: 'State1')],
          initial: 'State1',
        ),
      );

      final plantUml = blueprint.toPlantUml();
      expect(plantUml, contains('@startuml'));
      expect(plantUml, contains('state Root {'));
      expect(plantUml, contains('state State1'));
      expect(plantUml, contains('@enduml'));
    });

    test('PlantUmlEncoder basic encoding', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'SimpleMachine',
        root: .composite(
          id: 'Root',
          children: [.composite(id: 'State1')],
          initial: 'State1',
        ),
      );

      final encoder = PlantUmlEncoder<String, String>();
      final result = encoder.encode(blueprint);

      expect(result, contains('@startuml'));
      expect(result, contains('title SimpleMachine'));
      expect(result, contains('state Root {'));
      expect(result, contains('state State1'));
      expect(result, contains('@enduml'));
    });

    test('PlantUmlEncoder with direction and skinparams', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'Root',
          children: [.composite(id: 'State1')],
        ),
      );

      final encoder = PlantUmlEncoder<String, String>(
        direction: 'left to right',
        skinparams: ['monochrome true', 'shadowing false'],
      );
      final result = encoder.encode(blueprint);

      expect(result, contains('left to right direction'));
      expect(result, contains('skinparam monochrome true'));
      expect(result, contains('skinparam shadowing false'));
      expect(result, contains('state Root {'));
      expect(result, contains('state State1'));
    });

    test('PlantUmlEncoder nested hierarchy and initial states', () {
      final blueprint = MachineBlueprint(
        name: 'NestedMachine',
        root: .composite(
          id: 'Root',
          initial: 'Parent',
          children: [
            .composite(
              id: 'Parent',
              initial: 'Child1',
              children: [
                .composite(id: 'Child1'),
                .composite(id: 'Child2'),
              ],
            ),
          ],
        ),
      );

      final result = blueprint.toPlantUml();

      expect(result, contains('state Root {'));
      expect(result, contains('[*] --> Parent'));
      expect(result, contains('  state Parent {'));
      expect(result, contains('  [*] --> Child1'));
      expect(result, contains('    state Child1'));
      expect(result, contains('    state Child2'));
      expect(result, contains('  }'));
      expect(result, contains('}'));
    });

    test('PlantUmlEncoder parallel states', () {
      final blueprint = MachineBlueprint(
        name: 'ParallelMachine',
        root: .parallel(
          id: 'Root',
          children: [
            .composite(id: 'Region1'),
            .composite(id: 'Region2'),
          ],
        ),
      );

      final result = blueprint.toPlantUml(
        parallelSeparator: ParallelSeparator.vertical,
      );

      expect(result, contains('state Root {'));
      expect(result, contains('  ||'));
      expect(result, contains('  state Region1'));
      expect(result, contains('  state Region2'));
      expect(result, contains('}'));
    });
  });

  group('Verification', () {
    test('Visualize Parallel Machine', () {
      final blueprint = MachineBlueprint(
        name: 'ParallelMachine',
        root: .parallel(
          id: 'Root',
          children: [
            .composite(
              id: 'Region1',
              entry: () {},
              exit: () {},
              defer: {'event1', 'event2'},
              on: {'event1': .to(guard: (_, _) => true, action: (_, _) {})},
              children: [.composite(id: 'Sub1')],
            ),
            .composite(
              id: 'Region2',
              children: [.composite(id: 'Sub2')],
            ),
          ],
        ),
      );

      final result = blueprint.toPlantUml(
        parallelSeparator: ParallelSeparator.vertical,
      );
      expect(result, contains('state Root {'));
      expect(result, contains('  ||'));
      expect(result, contains('    Region1 : onEnter: Action()'));
      expect(result, contains('    Region1 : onExit: Action()'));
      expect(result, contains('    Region1 : event1: [Guard()] / Action()'));
      expect(result, contains(r'    Region1 : defer:\l  event1,\l  event2,'));
    });

    test('PlantUmlEncoder transitions and labels', () {
      final blueprint = MachineBlueprint(
        name: 'TransitionMachine',
        root: .composite(
          id: 'Root',
          children: [
            .composite(
              id: 'A',
              on: {
                'E1': .to(target: 'B'),
                'E2': .to(
                  target: 'A',
                  guard: (_, data) => true,
                  action: (_, data) {},
                ),
              },
            ),
            .composite(id: 'B'),
          ],
        ),
      );

      final result = blueprint.toPlantUml();

      expect(result, contains('A --> B : E1'));
      expect(result, contains('A --> A : E2 [Guard()] / Action()'));
    });

    test('PlantUmlEncoder pseudo-states: Choice and History', () {
      final blueprint = MachineBlueprint(
        name: 'PseudoMachine',
        root: .composite(
          id: 'Root',
          initial: 'MyChoice',
          initialAction: () => {},
          children: [
            .composite(id: 'A'),
            .choice(
              id: 'MyChoice',
              defaultTransition: .to(target: 'A', action: (_, _) {}),
              transitions: [
                .to(
                  target: 'B',
                  guard: (_, _) => true,
                  action: (_, _) {},
                  history: HistoryType.shallow,
                ),
                .to(
                  target: 'B',
                  guard: (_, _) => true,
                  action: (_, _) {},
                  history: HistoryType.deep,
                ),
              ],
            ),
            .composite(
              id: 'B',
              children: [
                .composite(
                  id: 'B1',
                  children: [
                    .composite(id: 'B11'),
                    .composite(id: 'B12'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final result = blueprint.toPlantUml();

      expect(result, contains('state MyChoice <<choice>>'));
      expect(result, contains('MyChoice --> B[H]'));
      expect(result, contains('MyChoice --> B[H*]'));
    });

    test(
      'PlantUmlEncoder pseudo-states: Final, Terminate, Fork with History',
      () {
        final blueprint = MachineBlueprint(
          name: 'ComplexPseudoMachine',
          root: .composite(
            id: 'Root',
            children: [
              .composite(
                id: 'Source',
                on: {'ForkEvent': .to(target: 'MyFork')},
              ),
              .fork(
                id: 'MyFork',
                transitions: [
                  .to(target: 'Region1', history: HistoryType.shallow),
                  .to(target: 'Region2', history: HistoryType.deep),
                ],
              ),
              .parallel(
                id: 'DestParallel',
                children: [
                  .composite(
                    id: 'Region1',
                    children: [
                      .composite(
                        id: 'r1a',
                        on: {
                          'finish': .to(target: 'Done'),
                          'event': .to(target: 'r1b'),
                        },
                      ),
                      .composite(id: 'r1b'),
                      .finish(id: 'Done'),
                    ],
                  ),
                  .composite(
                    id: 'Region2',
                    children: [
                      .composite(
                        id: 'r2a',
                        on: {
                          'die': .to(target: 'Kill'),
                          'event': .to(target: 'r2b'),
                        },
                      ),
                      .composite(id: 'r2b'),
                      .terminate(id: 'Kill'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final result = blueprint.toPlantUml();

        expect(result, contains('state MyFork <<fork>>'));
        expect(result, contains('state Done <<end>>'));
        expect(result, contains('state Kill <<end>>'));
        expect(result, contains('Source --> MyFork : ForkEvent'));
        expect(result, contains('MyFork --> Region1[H]'));
        expect(result, contains('MyFork --> Region2[H*]'));
      },
    );

    test('PlantUmlEncoder initial action', () {
      final blueprint = MachineBlueprint(
        name: 'InitialActionMachine',
        root: .composite(
          id: 'Root',
          initial: 'A',
          initialAction: () {},
          children: [.composite(id: 'A')],
        ),
      );

      final result = blueprint.toPlantUml();

      expect(result, contains('[*] --> A : / Action()'));
    });

    test(
      'PlantUmlEncoder encodes TransitionBlueprint.any including nested and internal branches',
      () {
        final blueprint = MachineBlueprint<String, String>(
          name: 'MultiTransitionMachine',
          root: .composite(
            id: 'Root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                on: {
                  'ev': .any([
                    .to(target: 's2', guard: (_, _) => true),
                    .any([.to(target: 's3'), .to(action: (_, _) {})]),
                  ]),
                },
              ),
              .composite(id: 's2'),
              .composite(id: 's3'),
            ],
          ),
        );

        final result = blueprint.toPlantUml();
        final lines = result.split('\n');

        expect(result, contains('s1 --> s2 : ev [Guard()]'));
        expect(result, contains('s1 --> s3 : ev'));
        expect(result, contains('s1 : ev: / Action()'));
        expect(lines, isNot(contains(matches(RegExp(r's1 : ev:\s*$')))));
      },
    );

    test(
      'PlantUmlEncoder encodes CompletionBlueprint on composite and parallel states',
      () {
        final blueprint = MachineBlueprint<String, String>(
          name: 'CompletionMachine',
          root: .composite(
            id: 'Root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                initial: 's1a',
                completion: [
                  .to(target: 'done', guard: () => true, action: () {}),
                  .to(target: 'p1', history: .deep),
                  .to(guard: () => false, action: () {}),
                ],
                children: [
                  .composite(
                    id: 's1a',
                    on: {'finish': .to(target: 's1End')},
                  ),
                  .finish(id: 's1End'),
                ],
              ),
              .parallel(
                id: 'p1',
                on: {'abort': .to(target: 'done')},
                completion: [
                  .to(target: 'done', action: () {}),
                  .to(),
                ],
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1End',
                    children: [.finish(id: 'r1End')],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2End',
                    children: [.finish(id: 'r2End')],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final result = blueprint.toPlantUml();

        expect(result, contains('s1 --> done : [Guard()] / Action()'));
        expect(result, contains('s1 --> p1[H*]'));
        expect(result, contains('s1 : [Guard()] / Action()'));
        expect(result, contains('p1 --> done : abort'));
        expect(result, contains('p1 --> done : / Action()'));
        expect(result, contains('p1 : completion'));
      },
    );

    test(
      'PlantUmlEncoder does not leak fork detection across encode calls',
      () {
        final withFork = MachineBlueprint<String, String>(
          root: .composite(
            id: 'Root',
            children: [
              .fork(
                id: 'MyFork',
                transitions: [
                  .to(target: 'R1'),
                  .to(target: 'R2'),
                ],
              ),
              .parallel(
                id: 'P',
                children: [
                  .composite(id: 'R1'),
                  .composite(id: 'R2'),
                ],
              ),
            ],
          ),
        );

        final withoutFork = MachineBlueprint<String, String>(
          root: .parallel(
            id: 'P',
            children: [
              .composite(id: 'R1'),
              .composite(id: 'R2'),
            ],
          ),
        );

        final encoder = PlantUmlEncoder<String, String>();
        final first = encoder.encode(withFork);
        final second = encoder.encode(withoutFork);

        expect(first, isNot(contains('  --')));
        expect(second, contains('  --'));
      },
    );

    test(
      'PlantUmlEncoder aliases non-identifier IDs cleanly with collision safety',
      () {
        final blueprint = MachineBlueprint<String, String>(
          name: 'QuotedIds',
          root: .composite(
            id: 'root',
            initial: 'grand-child',
            children: [
              .composite(
                id: 'parent state',
                entry: () {},
                exit: () {},
                defer: {'hold'},
                on: {
                  'internal_ev': .to(action: (_, _) {}),
                  'go_other': .to(target: 'parent-state'),
                },
                children: [
                  .composite(
                    id: 'grand-child',
                    on: {'choose': .to(target: 'my choice')},
                  ),
                  .choice(
                    id: 'my choice',
                    defaultTransition: .to(target: 'parent_state'),
                  ),
                ],
              ),
              // Plain identifier that matches sanitized form of 'parent state'
              .composite(id: 'parent_state'),
              // Second non-identifier colliding with 'parent state'
              .composite(id: 'parent-state'),
            ],
          ),
        );

        final result = blueprint.toPlantUml();

        // Plain identifier keeps its own bare name; colliding non-identifiers
        // get deterministic collision-safe aliases.
        expect(result, contains('  state parent_state {'));
        expect(result, contains('  state "parent state" as parent_state_2 {'));
        expect(result, contains('  state "parent-state" as parent_state_3 {'));
        expect(result, contains('    state "grand-child" as grand_child {'));
        expect(
          result,
          contains('    state "my choice" as my_choice <<choice>>'),
        );

        // Internals and deferrals reference the alias, never raw spaces.
        expect(result, contains('    parent_state_2 : onEnter: Action()'));
        expect(result, contains('    parent_state_2 : onExit: Action()'));
        expect(
          result,
          contains('    parent_state_2 : internal_ev: / Action()'),
        );
        expect(result, contains(r'    parent_state_2 : defer:\l  hold,'));

        // Arrows and initial pointers use aliases.
        expect(
          result,
          contains('parent_state_2 --> parent_state_3 : go_other'),
        );
        expect(result, contains('grand_child --> my_choice : choose'));
        expect(result, contains('my_choice --> parent_state : [else]'));
        expect(result, contains('  [*] --> grand_child'));
      },
    );

    test(
      'PlantUmlEncoder emits deep initial pointer after nested child declarations',
      () {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'grand-child',
            children: [
              .composite(
                id: 'parent state',
                children: [.composite(id: 'grand-child')],
              ),
            ],
          ),
        );

        final result = blueprint.toPlantUml();
        final childDeclIndex = result.indexOf(
          'state "grand-child" as grand_child {',
        );
        final initialArrowIndex = result.indexOf('[*] --> grand_child');

        expect(childDeclIndex, isNonNegative);
        expect(initialArrowIndex, greaterThan(childDeclIndex));
      },
    );

    test(
      'deduplicates distinct state IDs that format to the same valid identifier',
      () {
        const id1 = _SameStringId(1, 'dup');
        const id2 = _SameStringId(2, 'dup');
        final blueprint = MachineBlueprint<_SameStringId, String>(
          root: .composite(
            id: const _SameStringId(0, 'root'),
            initial: id1,
            children: [
              .composite(
                id: id1,
                on: {'go': .to(target: id2)},
              ),
              .composite(id: id2),
            ],
          ),
        );

        final uml = blueprint.toPlantUml();
        expect(uml, contains('state dup {'));
        expect(uml, contains('state "dup" as dup_2 {'));
        expect(uml, contains('dup --> dup_2 : go'));
      },
    );

    test('aliases PlantUML reserved keywords, punctuation-only, non-ASCII, and '
        'CRLF state IDs safely', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: '---',
          children: [
            .composite(
              id: '---',
              on: {'next': .to(target: 'state')},
            ),
            .composite(
              id: 'state',
              on: {'next': .to(target: 'END')},
            ),
            .composite(
              id: 'END',
              on: {'next': .to(target: '状態')},
            ),
            .composite(
              id: '状態',
              on: {'next': .to(target: 'café')},
            ),
            .composite(
              id: 'café',
              on: {'next': .to(target: 'a\r\nb')},
            ),
            .composite(id: 'a\r\nb'),
          ],
        ),
      );

      final uml = blueprint.toPlantUml();
      expect(uml, contains('state "---" as s_state {'));
      expect(uml, contains('state "state" as s_state_2 {'));
      expect(uml, contains('state "END" as s_END {'));
      expect(uml, contains('state "状態" as s_state_3 {'));
      expect(uml, contains('state "café" as caf {'));
      expect(uml, contains(r'state "a\r\nb" as a_b {'));
      expect(uml, isNot(contains('\r')));
      expect(uml, contains('[*] --> s_state'));
      expect(uml, contains('s_state --> s_state_2 : next'));
      expect(uml, contains('s_state_2 --> s_END : next'));
      expect(uml, contains('s_END --> s_state_3 : next'));
      expect(uml, contains('s_state_3 --> caf : next'));
      expect(uml, contains('caf --> a_b : next'));
    });
  });
}

final class _SameStringId {
  final int tag;
  final String label;
  const _SameStringId(this.tag, this.label);

  @override
  String toString() => label;
}
