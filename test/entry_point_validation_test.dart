import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart'
    show EntryPointState, State;
import 'package:test/test.dart';

import 'shared_exit_port_fixture.dart' as other_lib;

enum _Ent { warm, cold, fast, bad }

enum SharedExitPort { done }

void main() {
  group('EntryPoint compiler and static validation', () {
    test('compiles EntryPointState nodes on composite and parallel owners '
        'with debugLabel, StateType.entryPoint, and branches', () {
      final bp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'goComp': .to(target: 'comp', entry: .warm),
                'goDefault': .to(target: 'comp', entry: .cold),
                'goPar': .to(target: 'par', entry: .fast),
              },
            ),
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {
                .warm: .to(target: 's2'),
                .cold: .defaultEntry(),
              },
              children: [
                .composite(id: 's1'),
                .composite(id: 's2'),
              ],
            ),
            .parallel(
              id: 'par',
              entryPoints: {
                .fast: .any([.to(target: 'a2'), .to(target: 'b2')]),
              },
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(id: 'b1'),
                    .composite(id: 'b2'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);

      final idle = machine!.getState('idle')! as State<String, String>;
      final warm = idle.handlers['goComp']!.single.target!;
      expect(warm, isA<EntryPointState<String, String>>());
      expect(warm.type, StateType.entryPoint);
      expect(warm.debugLabel, 'comp::entry(warm)');
      expect(warm.port, _Ent.warm);
      expect(idle.port, isNull);
      expect(warm.isActive, isFalse);
      expect(warm.toString(), 'comp::entry(warm)');

      final cold =
          idle.handlers['goDefault']!.single.target!
              as EntryPointState<String, String>;
      expect(cold.isDefaultEntry, isTrue);
      expect(cold.branches, isEmpty);

      final fast =
          idle.handlers['goPar']!.single.target!
              as EntryPointState<String, String>;
      expect(fast.branches, hasLength(2));
    });

    test('rejects leaf EntryPoint, empty choice, undeclared port, missing owner, '
        'outward lineage, duplicate parallel region, incoming history, '
        'inward source, and pure EntryPoint cycles', () {
      final badBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'outside',
          children: [
            .composite(
              id: 'outside',
              entryPoints: {.bad: .to(target: 'outside')},
              on: {
                'e1': .to(target: 'comp', entry: .bad),
                'e2': .to(target: 'comp', entry: .warm, history: .deep),
                'e3': .to(target: 'noOwner', entry: .warm),
                'e4': .to(entry: .warm),
                'e5': .to(target: 'comp', entry: .warm, owner: 'comp'),
              },
            ),
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {
                .warm: .to(target: 'outside'),
                .cold: .any([]),
              },
              children: [
                .composite(
                  id: 's1',
                  on: {'inward': .to(target: 'comp', entry: .warm)},
                ),
              ],
            ),
            .parallel(
              id: 'par',
              entryPoints: {
                .fast: .any([.to(target: 'a1'), .to(target: 'a2')]),
              },
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
          ],
        ),
      );

      final (m1, e1) = badBp.compile();
      expect(m1, isNull);
      expect(
        e1.whereType<BorderPointValidationError<String>>().length,
        greaterThanOrEqualTo(8),
      );
      expect(e1.whereType<MissingStateError<String>>(), isNotEmpty);

      // Pure EntryPoint -> EntryPoint cycle.
      final cycleBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'inner',
              entryPoints: {.warm: .to(target: 'inner', entry: .fast)},
              children: [
                .composite(
                  id: 'inner',
                  initial: 'sub',
                  entryPoints: {.fast: .to(target: 'outer', entry: .warm)},
                  children: [.composite(id: 'sub')],
                ),
              ],
            ),
          ],
        ),
      );
      final (m2, e2) = cycleBp.compile();
      expect(m2, isNull);
      expect(e2.whereType<BorderPointValidationError<String>>(), isNotEmpty);

      // H1 & H8: self-transition to EntryPoint with .local and EntryPoint
      // outgoing branch with .external are both rejected at compile time.
      final badKindBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'comp',
          children: [
            .composite(
              id: 'comp',
              initial: 's1',
              on: {
                'localSelf': .to(target: 'comp', entry: .warm),
                'extSelf': .to(target: 'comp', entry: .warm, kind: .external),
              },
              entryPoints: {
                .warm: .to(target: 's1'),
                .cold: .to(target: 's1', kind: .external),
              },
              children: [.composite(id: 's1')],
            ),
          ],
        ),
      );
      final (m3, e3) = badKindBp.compile();
      expect(m3, isNull);
      final kindErrors = [
        for (final e in e3.whereType<BorderPointValidationError<String>>())
          e.message,
      ];
      expect(
        kindErrors,
        containsAll([
          contains('TransitionKind.external'),
          contains('TransitionKind.local'),
        ]),
      );

      // H1: invalid ChoiceBlueprint.defaultTransition alongside any border
      // point returns validation errors without throwing LateInitializationError.
      final badChoiceBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'comp',
          children: [
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {.warm: .to(target: 's1')},
              children: [.composite(id: 's1')],
            ),
            .choice(id: 'ch', defaultTransition: .to()),
          ],
        ),
      );
      final (m4, e4) = badChoiceBp.compile();
      expect(m4, isNull);
      expect(e4.whereType<TransitionError<String>>(), isNotEmpty);

      // H2: composite or parallel direct children of a ParallelState are
      // regions and cannot declare deferrals (UML 2.5.1 §14.2.2).
      final regionDeferBp = MachineBlueprint<String, String>(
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
                  defer: {'boom'},
                  children: [.composite(id: 'a1')],
                ),
                .parallel(
                  id: 'r2',
                  defer: {'boom'},
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
          ],
        ),
      );
      final (m5, e5) = regionDeferBp.compile();
      expect(m5, isNull);
      final regionErrors = [
        for (final e in e5.whereType<InvalidRegionError<String>>()) e.message,
      ];
      expect(regionErrors, hasLength(2));
      expect(
        regionErrors,
        everyElement(
          allOf(
            contains('regions'),
            contains('cannot have deferrals'),
            contains('14.2.2'),
          ),
        ),
      );
    });

    test('wires EntryPoint targets in Choice, Junction, Fork, Join, completion, '
        'after, and history defaults, and rejects duplicate Fork regions', () {
      final okBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'src',
          shallowHistoryDefault: .to(target: 'comp', entry: .warm),
          children: [
            .composite(
              id: 'src',
              completion: [.to(target: 'comp', entry: .warm)],
              after: [
                .to(
                  duration: const Duration(milliseconds: 10),
                  target: 'comp',
                  entry: .warm,
                ),
              ],
              on: {
                'toCh': .to(target: 'ch'),
                'toJ': .to(target: 'j'),
                'toFk': .to(target: 'fk'),
              },
            ),
            .choice(
              id: 'ch',
              defaultTransition: .to(target: 'comp', entry: .warm),
            ),
            .junction(
              id: 'j',
              transitions: [.to(target: 'comp', entry: .warm)],
            ),
            .fork(
              id: 'fk',
              transitions: [
                .to(target: 'inner', entry: .fast),
                .to(target: 'b2'),
              ],
            ),
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {.warm: .to(target: 's1')},
              children: [.composite(id: 's1')],
            ),
            .parallel(
              id: 'par',
              children: [
                .composite(
                  id: 'rA',
                  initial: 'inner',
                  children: [
                    .composite(
                      id: 'inner',
                      initial: 'a1',
                      entryPoints: {.fast: .to(target: 'a1')},
                      children: [
                        .composite(
                          id: 'a1',
                          completion: [.to(target: 'jn')],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(id: 'b1'),
                    .composite(
                      id: 'b2',
                      completion: [.to(target: 'jn')],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'jn',
              defaultTransition: .to(target: 'comp', entry: .warm),
            ),
          ],
        ),
      );
      final (okM, okE) = okBp.compile();
      expect(okE, isEmpty);
      expect(okM, isNotNull);

      // Fork targeting both innerP.entry and a state inside innerP is rejected.
      final badFork = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'src',
          children: [
            .composite(
              id: 'src',
              on: {'go': .to(target: 'fk')},
            ),
            .fork(
              id: 'fk',
              transitions: [
                .to(target: 'innerP', entry: .fast),
                .to(target: 'ia1'),
              ],
            ),
            .parallel(
              id: 'innerP',
              entryPoints: {.fast: .to(target: 'ia2')},
              children: [
                .composite(
                  id: 'ia',
                  initial: 'ia1',
                  children: [
                    .composite(id: 'ia1'),
                    .composite(id: 'ia2'),
                  ],
                ),
                .composite(
                  id: 'ib',
                  initial: 'ib1',
                  children: [.composite(id: 'ib1')],
                ),
              ],
            ),
          ],
        ),
      );
      final (bm, be) = badFork.compile();
      expect(bm, isNull);
      expect(be.whereType<ForkValidationError<String>>(), isNotEmpty);

      // M5: outer Join outside ancestor `outer` targeting `outer::entry(warm)`
      // compiles cleanly (and exits `outer` via external LCA), whereas an
      // interior Join inside `outer` targeting `outer::entry(warm)` is rejected.
      final outerJoinBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'p',
              entryPoints: {.warm: .to(target: 'ready')},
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
                          completion: [.to(target: 'jOut')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          completion: [.to(target: 'jOut')],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'ready'),
              ],
            ),
            .join(
              id: 'jOut',
              defaultTransition: .to(target: 'outer', entry: .warm),
            ),
          ],
        ),
      );
      final (om, oe) = outerJoinBp.compile();
      expect(oe, isEmpty);
      expect(om, isNotNull);

      final innerJoinBp = PortMachineBlueprint<String, String, _Ent, Enum>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'p',
              entryPoints: {.warm: .to(target: 'ready')},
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
                          completion: [.to(target: 'jIn')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          completion: [.to(target: 'jIn')],
                        ),
                      ],
                    ),
                  ],
                ),
                .join(
                  id: 'jIn',
                  defaultTransition: .to(target: 'outer', entry: .warm),
                ),
                .composite(id: 'ready'),
              ],
            ),
          ],
        ),
      );
      final (im, ie) = innerJoinBp.compile();
      expect(im, isNull);
      expect([
        for (final e in ie.whereType<BorderPointValidationError<String>>())
          e.message,
      ], contains(contains('must originate outside "outer"')));
    });

    test('rejects colliding cross-library entryPoints storage keys on the '
        'same owner state (L2)', () {
      final collideBp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'comp',
          children: [
            .composite(
              id: 'comp',
              initial: 's1',
              entryPoints: {
                SharedExitPort.done: .to(target: 's1'),
                other_lib.SharedExitPort.done: .to(target: 's2'),
              },
              children: [
                .composite(id: 's1'),
                .composite(id: 's2'),
              ],
            ),
          ],
        ),
      );
      final (m, errors) = collideBp.compile();
      expect(m, isNull);
      expect(
        errors,
        contains(
          isA<BorderPointValidationError<String>>().having(
            (e) => e.message,
            'message',
            contains('colliding storage keys'),
          ),
        ),
      );
    });
  });
}
