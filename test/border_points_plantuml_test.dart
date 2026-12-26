import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

enum _Ent { warm, cold }

enum _EntA { done }

enum _EntB { done }

enum _Ext { ok, abort }

void main() {
  group('PlantUmlEncoder border point rendering', () {
    test('emits <<entryPoint>> and <<exitPoint>> nodes, defaultEntry, choice '
        'default exits, and explicit owner disambiguation without history '
        'suffixes on border aliases', () {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        name: 'BorderUml',
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'start': .to(target: 'outer', entry: .warm),
                'def': .to(target: 'outer', entry: .cold),
              },
            ),
            .composite(
              id: 'outer',
              initial: 'inner',
              entryPoints: {
                .warm: .to(target: 'inner', entry: .warm),
                .cold: .defaultEntry(),
              },
              exitPoints: {.abort: .to(target: 'err')},
              children: [
                .composite(
                  id: 'inner',
                  initial: 's1',
                  entryPoints: {.warm: .to(target: 's1')},
                  exitPoints: {.abort: .to(target: 'idle')},
                  children: [
                    .composite(
                      id: 's1',
                      on: {'go': .to(target: 'ch')},
                    ),
                    .choice(
                      id: 'ch',
                      defaultTransition: .to(exit: .abort),
                    ),
                    .junction(
                      id: 'j',
                      defaultTransition: .to(exit: .abort, owner: 'outer'),
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'err'),
          ],
        ),
      );

      final uml = bp.toPlantUml();
      expect(uml, contains('state "warm" as outer_entry_warm <<entryPoint>>'));
      expect(uml, contains('state "cold" as outer_entry_cold <<entryPoint>>'));
      expect(uml, contains('state "abort" as outer_exit_abort <<exitPoint>>'));
      expect(uml, contains('idle --> outer_entry_warm : start'));
      expect(uml, contains('outer_entry_warm --> inner_entry_warm'));
      expect(uml, contains('ch --> inner_exit_abort : [else]'));
      expect(uml, contains('j --> outer_exit_abort : [else]'));
      expect(uml, isNot(contains('outer_entry_warm[H')));
    });

    test(
      'omits parallel region separators when a ParallelBlueprint or a nested '
      'composite inside it declares border points',
      () {
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'sub',
                    children: [
                      .composite(
                        id: 'sub',
                        entryPoints: {.warm: .to(target: 'leaf')},
                        children: [.composite(id: 'leaf')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [.composite(id: 'b1')],
                  ),
                ],
              ),
            ],
          ),
        );

        final uml = bp.toPlantUml();
        expect(uml, contains('state "warm" as sub_entry_warm <<entryPoint>>'));
        expect(uml, isNot(contains('\n    --\n')));
      },
    );

    test('validates explicit owner against ancestor chain when encoding', () {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [
            .composite(
              id: 'a',
              on: {'bad': .to(exit: .ok, owner: 'unrelated')},
            ),
            .composite(
              id: 'unrelated',
              exitPoints: {.ok: .to(target: 'a')},
              children: [.composite(id: 'child')],
            ),
          ],
        ),
      );

      final uml = bp.toPlantUml();
      expect(uml, isNot(contains('a --> unrelated_exit_ok')));
    });

    test('renders unshadowed and shadowed same-owner EntryPoint -> ExitPoint '
        'pass-through arrows accurately', () {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'enterComp': .to(target: 'comp', entry: .warm),
                'enterInner': .to(target: 'inner', entry: .warm),
              },
            ),
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {.warm: .to(exit: .abort)},
              exitPoints: {.abort: .to(target: 'err')},
              children: [.composite(id: 's1')],
            ),
            .composite(
              id: 'outer',
              initial: 'inner',
              exitPoints: {.abort: .to(target: 'err')},
              children: [
                .composite(
                  id: 'inner',
                  initial: 'i1',
                  entryPoints: {.warm: .to(exit: .abort)},
                  exitPoints: {.abort: .to(target: 'idle')},
                  children: [.composite(id: 'i1')],
                ),
              ],
            ),
            .composite(id: 'err'),
          ],
        ),
      );

      final (_, errors) = bp.compile();
      expect(errors, isEmpty);

      final uml = bp.toPlantUml();
      expect(uml, contains('comp_entry_warm --> comp_exit_abort'));
      expect(uml, contains('inner_entry_warm --> inner_exit_abort'));
      expect(uml, isNot(contains('inner_entry_warm --> outer_exit_abort')));
    });

    test('resolves JoinBlueprint outgoing exit-point edges via sourceParallel '
        'ancestors when join sits outside sourceParallel parent', () {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'p',
              exitPoints: {
                .ok: .to(target: 'done'),
                .abort: .to(target: 'err'),
              },
              children: [
                .parallel(
                  id: 'p',
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'a1',
                      children: [
                        .composite(
                          id: 'a1',
                          completion: [.to(target: 'j')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          completion: [.to(target: 'j')],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'j',
              transitions: [.to(exit: .ok, guard: () => true)],
              defaultTransition: .to(exit: .abort),
            ),
            .composite(id: 'done'),
            .composite(id: 'err'),
          ],
        ),
      );

      final (_, errors) = bp.compile();
      expect(errors, isEmpty);

      final uml = bp.toPlantUml();
      expect(uml, contains('j --> outer_exit_ok : [Guard()]'));
      expect(uml, contains('j --> outer_exit_abort : [else]'));
    });

    test(
      'omits parallel separators per ParallelBlueprint when edges cross into '
      'or out of its regions while preserving separators on clean parallels '
      '(Q1)',
      () {
        // 1. Outer composite entry/exit points targeting inside a borderless
        //    child ParallelBlueprint suppress `--` on that parallel state.
        final outerBorderBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'p',
                entryPoints: {.warm: .to(target: 'a1')},
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .parallel(
                    id: 'p',
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'fail': .to(exit: .abort)},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'b1',
                        children: [.composite(id: 'b1')],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final outerUml = outerBorderBp.toPlantUml();
        expect(outerUml, contains('outer_entry_warm --> a1'));
        expect(outerUml, contains('a1 --> outer_exit_abort : fail'));
        expect(outerUml, isNot(contains('a1 : fail:')));
        expect(outerUml, isNot(contains('      --\n')));

        // 2a. Incoming-only direct cross-boundary edge (idle -> a1) suppresses
        //     `--` on p (kills lib/plant_uml.dart:250).
        final incomingCrossBp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'a1')},
              ),
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [.composite(id: 'a1')],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [.composite(id: 'b1')],
                  ),
                ],
              ),
            ],
          ),
        );
        final incomingUml = incomingCrossBp.toPlantUml();
        expect(incomingUml, contains('idle --> a1 : go'));
        expect(incomingUml, isNot(contains('\n    --\n')));

        // 2b. Outgoing-only direct cross-boundary edge (a1 -> done) suppresses
        //     `--` on p (kills lib/plant_uml.dart:249).
        final outgoingCrossBp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'leave': .to(target: 'done')},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [.composite(id: 'b1')],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final outgoingUml = outgoingCrossBp.toPlantUml();
        expect(outgoingUml, contains('a1 --> done : leave'));
        expect(outgoingUml, isNot(contains('\n    --\n')));

        // 2c. ParallelBlueprint with defaultEntry() border point suppresses
        //     `--` even with no explicit cross-boundary edges (kills :192).
        final parallelDefaultEntryBp =
            PortMachineBlueprint<String, String, _Ent, _Ext>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    entryPoints: {.warm: .defaultEntry()},
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [.composite(id: 'a1')],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'b1',
                        children: [.composite(id: 'b1')],
                      ),
                    ],
                  ),
                ],
              ),
            );
        final parallelDefaultUml = parallelDefaultEntryBp.toPlantUml();
        expect(
          parallelDefaultUml,
          contains('state "warm" as p_entry_warm <<entryPoint>>'),
        );
        expect(parallelDefaultUml, isNot(contains('\n    --\n')));

        // 3. Unrelated clean ParallelBlueprint under an ancestor with border
        //    points retains its `--` separator.
        final cleanSiblingBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 's1',
                entryPoints: {.warm: .to(target: 's1')},
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 's1',
                    on: {
                      'toClean': .to(target: 'pClean'),
                      'fail': .to(exit: .abort),
                    },
                  ),
                  .parallel(
                    id: 'pClean',
                    children: [
                      .composite(
                        id: 'c1',
                        initial: 'x1',
                        children: [
                          .composite(
                            id: 'x1',
                            on: {'step': .to(target: 'x2')},
                          ),
                          .composite(id: 'x2'),
                        ],
                      ),
                      .composite(
                        id: 'c2',
                        initial: 'y1',
                        children: [.composite(id: 'y1')],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final cleanUml = cleanSiblingBp.toPlantUml();
        expect(cleanUml, contains('\n      --\n'));
      },
    );

    test('disambiguates colliding border aliases and emits historyDefault '
        'arrows targeting EntryPoint borders (L1)', () {
      // 1. State literally named outer_entry_done + two distinct enums sharing
      //    .done must produce distinct aliases outer_entry_done, _2, and _3
      //    (kills lib/plant_uml.dart:1375).
      final collideBp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'outer_entry_done',
          children: [
            .composite(
              id: 'outer_entry_done',
              on: {
                'a': .to(target: 'outer', entry: _EntA.done),
                'b': .to(target: 'outer', entry: _EntB.done),
              },
            ),
            .composite(
              id: 'outer',
              initial: 's1',
              entryPoints: {
                _EntA.done: .to(target: 's1'),
                _EntB.done: .to(target: 's2'),
              },
              children: [
                .composite(id: 's1'),
                .composite(id: 's2'),
              ],
            ),
          ],
        ),
      );
      final collideUml = collideBp.toPlantUml();
      expect(collideUml, contains('state outer_entry_done'));
      expect(
        collideUml,
        contains('state "done" as outer_entry_done_2 <<entryPoint>>'),
      );
      expect(
        collideUml,
        contains('state "done" as outer_entry_done_3 <<entryPoint>>'),
      );
      expect(collideUml, contains('outer_entry_done --> outer_entry_done_2'));
      expect(collideUml, contains('outer_entry_done --> outer_entry_done_3'));

      // 2. HistoryDefaultBlueprint targeting an EntryPoint emits the border
      //    alias arrow (kills lib/plant_uml.dart:638).
      final histDefaultBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'hist': .to(target: 'wrapper', history: .shallow)},
            ),
            .composite(
              id: 'wrapper',
              initial: 'comp',
              shallowHistoryDefault: .to(target: 'comp', entry: .warm),
              children: [
                .composite(
                  id: 'comp',
                  initial: 's1',
                  entryPoints: {.warm: .to(target: 's2')},
                  children: [
                    .composite(id: 's1'),
                    .composite(id: 's2'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final histUml = histDefaultBp.toPlantUml();
      expect(histUml, contains('[H] --> comp_entry_warm'));

      // 3. Exit-only completion and after transitions emit arrows without
      //    duplicating internal state-body lines (kills :728 and :749).
      final exitOnlyDetailsBp =
          PortMachineBlueprint<String, String, _Ent, _Ext>(
            root: .composite(
              id: 'root',
              initial: 'outer',
              children: [
                .composite(
                  id: 'outer',
                  initial: 's1',
                  exitPoints: {
                    .ok: .to(target: 'done'),
                    .abort: .to(target: 'done'),
                  },
                  children: [
                    .composite(
                      id: 's1',
                      completion: [.to(exit: .ok)],
                      after: [
                        .to(duration: const Duration(seconds: 1), exit: .abort),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );
      final exitOnlyUml = exitOnlyDetailsBp.toPlantUml();
      expect(exitOnlyUml, contains('s1 --> outer_exit_ok'));
      expect(exitOnlyUml, contains('s1 --> outer_exit_abort : after(1s)'));
      expect(exitOnlyUml, isNot(contains('s1 : completion')));
      expect(exitOnlyUml, isNot(contains('s1 : after(')));
    });
  });
}
