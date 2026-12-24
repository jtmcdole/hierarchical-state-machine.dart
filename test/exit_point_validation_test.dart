import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart'
    show ExitPointState, JunctionState, State;
import 'package:test/test.dart';

import 'shared_exit_port_fixture.dart' as other_lib;

enum _Ent { warm }

enum _Ext { success, abort, fail, reset, outerAbort }

enum SharedExitPort { done }

void main() {
  group('ExitPoint compiler and static validation', () {
    test(
      'compiles ExitPointState nodes on composite and parallel owners with '
      'debugLabel, StateType.exitPoint, requiredRegions, and isSynchronizing',
      () {
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                exitPoints: {.abort: .to(target: 'err')},
                children: [
                  .composite(
                    id: 's1',
                    on: {'fault': .to(exit: .abort)},
                  ),
                ],
              ),
              .parallel(
                id: 'par',
                exitPoints: {
                  .success: .to(target: 'err'),
                  .abort: .to(target: 'err'),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {
                          'dA': .to(exit: .success),
                          'preempt': .to(exit: .abort),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'dB': .to(exit: .success)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'err'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);

        final s1 = machine!.getState('s1')! as State<String, String>;
        final compExit =
            s1.handlers['fault']!.single.target!
                as ExitPointState<String, String>;
        expect(compExit.type, StateType.exitPoint);
        expect(compExit.debugLabel, 'comp::exit(abort)');
        expect(compExit.isActive, isFalse);
        expect(compExit.isSynchronizing, isFalse);
        expect(compExit.toString(), 'comp::exit(abort)');

        final a1 = machine.getState('a1')! as State<String, String>;
        final syncExit =
            a1.handlers['dA']!.single.target! as ExitPointState<String, String>;
        expect(syncExit.isSynchronizing, isTrue);
        expect(syncExit.requiredRegions, hasLength(2));
        expect(syncExit.storageKey, '_Ext.success');

        final preemptExit =
            a1.handlers['preempt']!.single.target!
                as ExitPointState<String, String>;
        expect(preemptExit.isSynchronizing, isFalse);
        expect(preemptExit.requiredRegions, hasLength(1));
      },
    );

    test('rejects invalid ExitPoint declarations and topologies', () {
      // Non-orthogonal > 1 incoming, defaultEntry() on ExitPoint, leaf
      // ExitPoint, inward target, unresolved exit, cross-region
      // RegionA.exit -> RegionB.entry, and duplicate parallel region incoming.
      final badBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'comp',
          children: [
            .composite(
              id: 'comp',
              initial: 's1',
              exitPoints: {
                .abort: .to(target: 's1'),
                .fail: .defaultEntry(),
                .success: .to(target: 'err'),
              },
              children: [
                .composite(
                  id: 's1',
                  exitPoints: {.reset: .to(target: 'err')},
                  on: {
                    'a': .to(exit: .success),
                    'b': .to(exit: .reset),
                  },
                ),
                .composite(
                  id: 's2',
                  on: {'a': .to(exit: .success)},
                ),
              ],
            ),
            .parallel(
              id: 'p',
              exitPoints: {.abort: .to(target: 'err')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  exitPoints: {.fail: .to(target: 'r2', entry: .warm)},
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'x': .to(exit: .abort)},
                    ),
                    .composite(
                      id: 'a2',
                      on: {'y': .to(exit: .abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  entryPoints: {.warm: .to(target: 'b1')},
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
            .composite(id: 'err'),
          ],
        ),
      );

      final (m, errors) = badBp.compile();
      expect(m, isNull);
      expect(
        errors.whereType<BorderPointValidationError<String>>().length,
        greaterThanOrEqualTo(6),
      );
      expect(errors.whereType<TransitionError<String>>(), isNotEmpty);
    });

    test(
      'rejects malformed border/transition port arguments, missing owners, '
      'JoinState targets, shallow parallel history, and ExitPoint cycles',
      () {
        final badArgsBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                entryPoints: {.warm: .any([])},
                exitPoints: {
                  .abort: .any([
                    .to(target: 'err', entry: .warm, exit: .fail),
                    .to(entry: .warm),
                    .to(target: 'err', exit: .fail),
                    .to(target: 'err', owner: 'root'),
                    .to(),
                    .to(target: 'other', entry: .warm, history: .deep),
                    .to(target: 'missingState'),
                    .to(target: 'joinNode'),
                    .to(target: 'p', history: .shallow),
                  ]),
                },
                children: [
                  .composite(
                    id: 's1',
                    on: {
                      'e1': .to(target: 'other', entry: .warm, exit: .abort),
                      'e2': .to(entry: .warm),
                      'e3': .to(target: 'other', entry: .warm, owner: 'comp'),
                      'e4': .to(target: 'err', exit: .abort),
                      'e5': .to(target: 'err', owner: 'comp'),
                      'e6': .to(target: 'noSuchState', entry: .warm),
                      'e7': .to(target: 'other', entry: .warm),
                      'e8': .to(exit: .abort, owner: 'noSuchOwner'),
                      'e9': .to(exit: .abort, owner: 'other'),
                      'e10': .to(exit: .reset, owner: 'comp'),
                    },
                  ),
                ],
              ),
              .composite(
                id: 'other',
                initial: 'o1',
                children: [.composite(id: 'o1')],
              ),
              .parallel(
                id: 'p',
                entryPoints: {.warm: .to(target: 'p')},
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
              .join(
                id: 'joinNode',
                defaultTransition: .to(target: 'err'),
              ),
              .composite(id: 'err'),
            ],
          ),
        );

        final (m1, e1) = badArgsBp.compile();
        expect(m1, isNull);
        expect(
          e1.whereType<BorderPointValidationError<String>>().length,
          greaterThanOrEqualTo(15),
        );
        expect(
          e1.whereType<MissingStateError<String>>().length,
          greaterThanOrEqualTo(3),
        );
        expect(e1.whereType<JoinValidationError<String>>(), isNotEmpty);
        expect(e1.whereType<TransitionError<String>>(), isNotEmpty);

        // Pure border cycle: ExitPoint -> Choice -> EntryPoint -> ExitPoint.
        final cycleBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                entryPoints: {.warm: .to(exit: .abort)},
                exitPoints: {.abort: .to(target: 'ch')},
                children: [
                  .composite(
                    id: 's1',
                    on: {'go': .to(exit: .abort)},
                  ),
                ],
              ),
              .choice(
                id: 'ch',
                transitions: [.to(target: 'comp', entry: .warm)],
                defaultTransition: .to(target: 'comp', entry: .warm),
              ),
            ],
          ),
        );
        final (m2, e2) = cycleBp.compile();
        expect(m2, isNull);
        expect(
          e2,
          contains(
            isA<BorderPointValidationError<String>>().having(
              (e) => e.message,
              'message',
              contains('cycle'),
            ),
          ),
        );

        // M1: ExitPoint -> enclosing ExitPoint rejects explicit kind: .local.
        final localChainBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'inner',
                exitPoints: {.outerAbort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 'inner',
                    initial: 's1',
                    exitPoints: {.abort: .to(exit: .outerAbort, kind: .local)},
                    children: [
                      .composite(
                        id: 's1',
                        on: {'go': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m3, e3) = localChainBp.compile();
        expect(m3, isNull);
        expect(
          e3,
          contains(
            isA<BorderPointValidationError<String>>().having(
              (e) => e.message,
              'message',
              contains('TransitionKind.local'),
            ),
          ),
        );

        // M4: colliding cross-library enum storage keys on the same state are
        // rejected at compile time (UML 2.5.1 §14.2.4.8).
        final collideBp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {
                  SharedExitPort.done: .to(target: 'done'),
                  other_lib.SharedExitPort.done: .to(target: 'done'),
                },
                children: [
                  .composite(id: 'r1'),
                  .composite(id: 'r2'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m4, e4) = collideBp.compile();
        expect(m4, isNull);
        expect(
          e4,
          contains(
            isA<BorderPointValidationError<String>>().having(
              (e) => e.message,
              'message',
              contains('colliding storage keys'),
            ),
          ),
        );

        // L1: Inner::entry -> Outer::exit and outer Junction -> Inner::exit
        // are both rejected with clear lineage errors.
        final badLineageBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'inner',
                exitPoints: {.outerAbort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 'inner',
                    initial: 's1',
                    entryPoints: {.warm: .to(exit: .outerAbort)},
                    exitPoints: {.abort: .to(target: 'done')},
                    children: [.composite(id: 's1')],
                  ),
                  .junction(
                    id: 'jOut',
                    transitions: [.to(exit: .abort)],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m5, e5) = badLineageBp.compile();
        expect(m5, isNull);
        expect(
          e5.whereType<BorderPointValidationError<String>>(),
          allOf(
            hasLength(2),
            contains(
              isA<BorderPointValidationError<String>>().having(
                (e) => e.message,
                'message',
                contains('ExitPoint on "inner"'),
              ),
            ),
          ),
        );

        // H7: ParallelState EntryPoint targeting its own ExitPoint returns
        // BorderPointValidationError cleanly instead of throwing TypeError.
        final parallelPassThrough =
            PortMachineBlueprint<String, String, _Ent, _Ext>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    entryPoints: {.warm: .to(exit: .abort)},
                    exitPoints: {.abort: .to(target: 'done')},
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
                  .composite(id: 'done'),
                ],
              ),
            );
        final (m6, e6) = parallelPassThrough.compile();
        expect(m6, isNull);
        expect(e6.whereType<BorderPointValidationError<String>>(), isNotEmpty);
      },
    );

    test(
      'rejects external and owner-external transitions into interior Junctions '
      'reaching ExitPoint, while accepting owner-local and EntryPoint paths '
      '(C1, H1)',
      () {
        // External state, transitive multi-hop junction, outer Choice, and
        // owner --(.external)--> j all rejected.
        final invalidBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {
                  'direct': .to(target: 'j1'),
                  'multi': .to(target: 'j0'),
                },
              ),
              .choice(
                id: 'outerCh',
                defaultTransition: .to(target: 'j1'),
              ),
              .composite(
                id: 'comp',
                initial: 's1',
                exitPoints: {.abort: .to(target: 'done')},
                on: {'extSelf': .to(target: 'j1', kind: .external)},
                children: [
                  .composite(id: 's1'),
                  .junction(
                    id: 'j0',
                    transitions: [.to(target: 'j1')],
                  ),
                  .junction(
                    id: 'j1',
                    transitions: [.to(exit: .abort)],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (mBad, eBad) = invalidBp.compile();
        expect(mBad, isNull);
        expect(
          eBad.whereType<BorderPointValidationError<String>>(),
          allOf(
            hasLength(4),
            contains(
              isA<BorderPointValidationError<String>>().having(
                (e) => e.message,
                'message',
                contains('TransitionKind.local'),
              ),
            ),
          ),
        );

        // Valid: owner --(.local)--> j -> owner::exit and
        // owner::entry -> j -> owner::exit.
        final validBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'warm': .to(target: 'comp', entry: .warm)},
              ),
              .composite(
                id: 'comp',
                initial: 's1',
                entryPoints: {.warm: .to(target: 'j1')},
                exitPoints: {.abort: .to(target: 'done')},
                on: {'localAbort': .to(target: 'j1', kind: .local)},
                children: [
                  .composite(id: 's1'),
                  .junction(
                    id: 'j1',
                    transitions: [.to(exit: .abort)],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (mOk, eOk) = validBp.compile();
        expect(eOk, isEmpty);
        final j1 = mOk!.getState('j1')! as JunctionState<String, String>;
        final exitState =
            j1.branches.single.target! as ExitPointState<String, String>;
        expect(exitState.port, _Ext.abort);
      },
    );

    test('validates Join and Fork paths to ExitPoint-reaching Junctions '
        'consistently with active-owner semantics (H4)', () {
      // 1. Outer Join sourced from ParallelState inside outer -> jInOuter ->
      //    outer::exit is VALID (outer is active when Join fires).
      final validJoinBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'p',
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
                          completion: [.to(target: 'joinOut')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          completion: [.to(target: 'joinOut')],
                        ),
                      ],
                    ),
                  ],
                ),
                .junction(
                  id: 'jInOuter',
                  transitions: [.to(exit: .abort)],
                ),
              ],
            ),
            .join(
              id: 'joinOut',
              defaultTransition: .to(target: 'jInOuter'),
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      expect(validJoinBp.compile().$2, isEmpty);

      // 2. Join placed inside outer whose sourceParallel p is OUTSIDE outer
      //    cannot target jInOuter -> outer::exit (outer is NOT active!).
      final invalidJoinBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
                      completion: [.to(target: 'joinIn')],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      completion: [.to(target: 'joinIn')],
                    ),
                  ],
                ),
              ],
            ),
            .composite(
              id: 'outer',
              initial: 's1',
              exitPoints: {.abort: .to(target: 'done')},
              children: [
                .composite(id: 's1'),
                .join(
                  id: 'joinIn',
                  defaultTransition: .to(target: 'jInOuter'),
                ),
                .junction(
                  id: 'jInOuter',
                  transitions: [.to(exit: .abort)],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mBadJoin, eBadJoin) = invalidJoinBp.compile();
      expect(mBadJoin, isNull);
      expect(
        eBadJoin.whereType<BorderPointValidationError<String>>(),
        isNotEmpty,
      );

      // 3. Fork -> jInsideSub (inside sub) -> sub::exit is VALID (Fork enters
      //    sub before jInsideSub), whereas Fork -> jOutsideSub -> jInsideSub
      //    -> sub::exit is REJECTED (sub is not active at jOutsideSub).
      final validForkBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'fk')},
            ),
            .fork(
              id: 'fk',
              transitions: [
                .to(target: 'jSub'),
                .to(target: 'b1'),
              ],
            ),
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'sub',
                  children: [
                    .composite(
                      id: 'sub',
                      initial: 'a1',
                      exitPoints: {.abort: .to(target: 'done')},
                      children: [
                        .composite(id: 'a1'),
                        .junction(
                          id: 'jSub',
                          transitions: [.to(exit: .abort)],
                        ),
                      ],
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
      expect(validForkBp.compile().$2, isEmpty);

      final invalidForkBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'fk')},
            ),
            .fork(
              id: 'fk',
              transitions: [
                .to(target: 'jOut'),
                .to(target: 'b1'),
              ],
            ),
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'sub',
                  children: [
                    .junction(
                      id: 'jOut',
                      transitions: [.to(target: 'jSub')],
                    ),
                    .composite(
                      id: 'sub',
                      initial: 'a1',
                      exitPoints: {.abort: .to(target: 'done')},
                      children: [
                        .composite(id: 'a1'),
                        .junction(
                          id: 'jSub',
                          transitions: [.to(exit: .abort)],
                        ),
                      ],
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
      final (mBadFork, eBadFork) = invalidForkBp.compile();
      expect(mBadFork, isNull);
      expect(
        eBadFork.whereType<BorderPointValidationError<String>>(),
        isNotEmpty,
      );

      // 4. ParallelState EntryPoint -> jSub (inside sub) -> sub::exit stays
      //    REJECTED because H3 collapses jSub without entering sub.
      final invalidEntryBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'p', entry: .warm)},
            ),
            .parallel(
              id: 'p',
              entryPoints: {
                .warm: .any([.to(target: 'jSub'), .to(target: 'b1')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'sub',
                  children: [
                    .composite(
                      id: 'sub',
                      initial: 'a1',
                      exitPoints: {.abort: .to(target: 'done')},
                      children: [
                        .composite(id: 'a1'),
                        .junction(
                          id: 'jSub',
                          transitions: [.to(exit: .abort)],
                        ),
                      ],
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
      final (mBadEntry, eBadEntry) = invalidEntryBp.compile();
      expect(mBadEntry, isNull);
      expect(
        eBadEntry.whereType<BorderPointValidationError<String>>(),
        isNotEmpty,
      );
    });

    test(
      'diamond Junction DAG reaching ExitPoint compiles in linear time (H5)',
      () {
        const depth = 22;
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .composite(id: 's1'),
                  for (var i = 0; i < depth; i++)
                    .junction(
                      id: 'j$i',
                      transitions: [
                        .to(
                          target: i == depth - 1 ? 'jEnd' : 'j${i + 1}',
                          guard: (_, _) => false,
                        ),
                        .to(
                          target: i == depth - 1 ? 'jEnd' : 'j${i + 1}',
                          guard: (_, _) => true,
                        ),
                      ],
                    ),
                  .junction(
                    id: 'jEnd',
                    transitions: [.to(exit: .abort)],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final sw = Stopwatch()..start();
        final (m, errors) = bp.compile();
        sw.stop();
        expect(errors, isEmpty);
        expect(m, isNotNull);
        expect(sw.elapsedMilliseconds, lessThan(200));
      },
    );
  });
}
