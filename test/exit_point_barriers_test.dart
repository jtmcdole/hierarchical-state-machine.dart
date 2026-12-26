import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

enum _Ent { warm }

enum _Ext { success, abort, fail, midAbort, outerAbort }

final class _Observer<S, E> extends MachineObserver<S, E> {
  final List<String> transitions = [];
  final List<String> handled = [];

  @override
  void onTransition(
    HsmState<S, E> source,
    HsmState<S, E> target,
    E? event,
    Object? data,
    TransitionKind kind,
  ) {
    transitions.add('$source -> $target (${kind.name})');
  }

  @override
  void onEventHandled(HsmState<S, E> state, E event, Object? data) {
    handled.add('${state.id}:$event');
  }
}

void main() {
  group('Orthogonal ExitPoint barriers, conflicts, and chaining', () {
    test('2-incoming ExitPoint synchronizes across regions, blocks on false '
        'guard, reports TransitionKind.local on both arrivals, and works with '
        'after timers (PSSM Exit 002)', () async {
      final observer = _Observer<String, String>();
      final trace = <String>[];
      var canExit = false;

      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exit: () => trace.add('exit(p)'),
              exitPoints: {
                .success: .to(
                  target: 'done',
                  guard: (_, _) => canExit,
                  action: (_, _) => trace.add('act(out)'),
                ),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      exit: () => trace.add('exit(a1)'),
                      on: {
                        'dA': .to(
                          exit: .success,
                          action: (_, _) => trace.add('act(inA)'),
                        ),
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
                      exit: () => trace.add('exit(b1)'),
                      on: {
                        'dB': .to(
                          exit: .success,
                          action: (_, _) => trace.add('act(inB)'),
                        ),
                      },
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done', entry: () => trace.add('entry(done)')),
          ],
        ),
      );

      final (machine, errors) = bp.compile(observer: observer);
      expect(errors, isEmpty);
      machine!.start();
      observer.transitions.clear();

      // Region 1 parks at barrier with TransitionKind.local.
      expect(await machine.handle('dA'), isTrue);
      expect(machine.getState('p')!.isActive, isTrue);
      expect(machine.getState('a1')!.isActive, isFalse);
      expect(machine.getState('b1')!.isActive, isTrue);
      expect(observer.transitions, ['State(a1) -> p::exit(success) (local)']);

      // Region 2 blocked when guard is false.
      expect(await machine.handle('dB'), isFalse);
      expect(machine.getState('b1')!.isActive, isTrue);

      // Guard true -> Region 2 completes barrier with TransitionKind.local.
      observer.transitions.clear();
      canExit = true;
      expect(await machine.handle('dB'), isTrue);
      expect(machine.getState('done')!.isActive, isTrue);
      expect(
        observer.transitions.first,
        'State(b1) -> p::exit(success) (local)',
      );
      expect(trace, [
        'exit(a1)',
        'act(inA)',
        'exit(b1)',
        'act(inB)',
        'exit(p)',
        'act(out)',
        'entry(done)',
      ]);

      // After timers synchronizing into a 2-incoming ExitPoint.
      fakeAsync((async) {
        final timerBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        after: [
                          .to(
                            duration: const Duration(milliseconds: 20),
                            exit: .abort,
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        after: [
                          .to(
                            duration: const Duration(milliseconds: 50),
                            exit: .abort,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (tm, te) = timerBp.compile();
        expect(te, isEmpty);
        tm!.start();
        async.elapse(const Duration(milliseconds: 20));
        expect(tm.getState('p')!.isActive, isTrue);
        async.elapse(const Duration(milliseconds: 30));
        expect(tm.getState('done')!.isActive, isTrue);
      });
    });

    test('simultaneous arrivals handle chained Inner.exit, false outgoing guard '
        '(no spurious onEventHandled), and higher-priority sibling conflict '
        '(C-03, M-05)', () async {
      final observer = _Observer<String, String>();
      var allowExit = false;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {
                .abort: .to(target: 'err', guard: (_, _) => allowExit),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'inner',
                  children: [
                    .composite(
                      id: 'inner',
                      initial: 'leaf',
                      exitPoints: {.fail: .to(exit: .abort)},
                      children: [
                        .composite(
                          id: 'leaf',
                          on: {'boom': .to(exit: .fail)},
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'boom': .to(exit: .abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'err'),
          ],
        ),
      );

      final (m1, e1) = bp.compile(observer: observer);
      expect(e1, isEmpty);
      m1!.start();

      // Guard false: r1 parks, r2 stays active without spurious onEventHandled.
      expect(await m1.handle('boom'), isTrue);
      expect(observer.handled, ['leaf:boom']);
      expect(m1.getState('r2a')!.isActive, isTrue);
      expect(m1.getState('outerP')!.isActive, isTrue);

      // Guard true: r2 completes barrier and exits outerP.
      allowExit = true;
      expect(await m1.handle('boom'), isTrue);
      expect(m1.getState('err')!.isActive, isTrue);

      // Simultaneous with guard true from the start exits in one RTC step.
      final (m2, _) = bp.compile();
      m2!.start();
      expect(await m2.handle('boom'), isTrue);
      expect(m2.getState('err')!.isActive, isTrue);

      // Higher-priority Region 1 non-escaping transition beats escaping
      // border round-trip (OuterP.exit -> OuterP.entry) in Region 2 (M-05).
      var outerExited = false;
      final conflictBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exit: () => outerExited = true,
              entryPoints: {
                .warm: .any([.to(target: 'r2b')]),
              },
              exitPoints: {.abort: .to(target: 'outerP', entry: .warm)},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1a',
                  children: [
                    .composite(
                      id: 'r1a',
                      on: {'go': .to(target: 'r1b')},
                    ),
                    .composite(id: 'r1b'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'go': .to(exit: .abort)},
                    ),
                    .composite(id: 'r2b'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (m3, e3) = conflictBp.compile();
      expect(e3, isEmpty);
      m3!.start();
      expect(await m3.handle('go'), isTrue);
      expect(outerExited, isFalse);
      expect(m3.getState('r1b')!.isActive, isTrue);
      expect(m3.getState('r2a')!.isActive, isTrue);
    });

    test(
      'Choice, Junction, Join, and actionless nested Parallel ExitPoint all '
      'synchronize cleanly into an enclosing 2-incoming ExitPoint (C-04, C-05)',
      () async {
        // 1. Choice -> 2-in ExitPoint.
        final choiceBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {.abort: .to(target: 'err')},
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'stepA': .to(target: 'ch')},
                      ),
                      .choice(
                        id: 'ch',
                        defaultTransition: .to(exit: .abort),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'stepB': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'err'),
            ],
          ),
        );
        final (mc, ec) = choiceBp.compile();
        expect(ec, isEmpty);
        mc!.start();
        await mc.handle('stepA');
        expect(mc.getState('p')!.isActive, isTrue);
        await mc.handle('stepB');
        expect(mc.getState('err')!.isActive, isTrue);

        // 2. Actionless nested InnerP.exit -> OuterP.exit + Junction -> OuterP.exit.
        final nestedBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                exitPoints: {.abort: .to(target: 'err')},
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'innerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        exitPoints: {.fail: .to(exit: .abort)},
                        children: [
                          .composite(
                            id: 'ia',
                            initial: 'ia1',
                            children: [
                              .composite(
                                id: 'ia1',
                                on: {'dIA': .to(exit: .fail)},
                              ),
                            ],
                          ),
                          .composite(
                            id: 'ib',
                            initial: 'ib1',
                            children: [
                              .composite(
                                id: 'ib1',
                                on: {'dIB': .to(exit: .fail)},
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2a',
                    children: [
                      .composite(
                        id: 'r2a',
                        on: {'dR2': .to(target: 'jR2')},
                      ),
                      .junction(
                        id: 'jR2',
                        transitions: [.to(exit: .abort)],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'err'),
            ],
          ),
        );
        final (mn, en) = nestedBp.compile();
        expect(en, isEmpty);
        mn!.start();
        await mn.handle('dIA');
        await mn.handle('dIB');
        expect(mn.getState('outerP')!.isActive, isTrue);
        expect(mn.getState('innerP')!.isActive, isFalse);
        await mn.handle('dR2');
        expect(mn.getState('err')!.isActive, isTrue);

        // 3. Join inside innerP targeting outerP's 2-in ExitPoint -> Terminate.
        final joinBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                exitPoints: {.abort: .to(target: 'term')},
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'innerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'ia',
                            initial: 'ia1',
                            children: [
                              .composite(
                                id: 'ia1',
                                on: {'goA': .to(target: 'ia2')},
                              ),
                              .composite(
                                id: 'ia2',
                                completion: [.to(target: 'join1')],
                              ),
                            ],
                          ),
                          .composite(
                            id: 'ib',
                            initial: 'ib1',
                            children: [
                              .composite(
                                id: 'ib1',
                                on: {'goB': .to(target: 'ib2')},
                              ),
                              .composite(
                                id: 'ib2',
                                completion: [.to(target: 'join1')],
                              ),
                            ],
                          ),
                        ],
                      ),
                      .join(
                        id: 'join1',
                        defaultTransition: .to(exit: .abort),
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2a',
                    children: [
                      .composite(
                        id: 'r2a',
                        on: {'goR2': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .terminate(id: 'term'),
            ],
          ),
        );
        var terminated = false;
        final (mj, ej) = joinBp.compile(onTerminated: () => terminated = true);
        expect(ej, isEmpty);
        mj!.start();
        await mj.handle('goA');
        await mj.handle('goB');
        expect(mj.getState('outerP')!.isActive, isTrue);
        expect(terminated, isFalse);
        await mj.handle('goR2');
        expect(terminated, isTrue);
        expect(mj.isRunning, isFalse);
      },
    );

    test('simultaneous arrival completes 2-level and 3-level chained '
        'synchronizing ExitPoints (H4, H5)', () async {
      // 2-level: innerP::exit(abort) -> outer::exit(outerAbort) -> done.
      final twoLevelBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'innerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .parallel(
                  id: 'innerP',
                  // Exit points in parallel regions are synchronizing for
                  // parallel regions; exiting directly to outerAbort would
                  // immediately exit all regions without synchronizing.
                  exitPoints: {.abort: .to(exit: .outerAbort)},
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'a1',
                      children: [
                        .composite(
                          id: 'a1',
                          on: {'boom': .to(exit: .abort)},
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          on: {'boom': .to(exit: .abort)},
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m2, e2) = twoLevelBp.compile();
      expect(e2, isEmpty);
      m2!.start();
      expect(await m2.handle('boom'), isTrue);
      expect(m2.getState('done')!.isActive, isTrue);

      // 3-level: innerP::exit(abort) -> midP::exit(midAbort) ->
      // outerP::exit(outerAbort) -> done, all regions arriving on one event.
      final threeLevelBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'midP',
                  children: [
                    .parallel(
                      id: 'midP',
                      exitPoints: {.midAbort: .to(exit: .outerAbort)},
                      children: [
                        .composite(
                          id: 'midR1',
                          initial: 'innerP',
                          children: [
                            .parallel(
                              id: 'innerP',
                              exitPoints: {.abort: .to(exit: .midAbort)},
                              children: [
                                .composite(
                                  id: 'ia',
                                  initial: 'ia1',
                                  children: [
                                    .composite(
                                      id: 'ia1',
                                      on: {'boom': .to(exit: .abort)},
                                    ),
                                  ],
                                ),
                                .composite(
                                  id: 'ib',
                                  initial: 'ib1',
                                  children: [
                                    .composite(
                                      id: 'ib1',
                                      on: {'boom': .to(exit: .abort)},
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                        .composite(
                          id: 'midR2',
                          initial: 'm2a',
                          children: [
                            .composite(
                              id: 'm2a',
                              on: {'boom': .to(exit: .midAbort)},
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'o2a',
                  children: [
                    .composite(
                      id: 'o2a',
                      on: {'boom': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m3, e3) = threeLevelBp.compile();
      expect(e3, isEmpty);
      m3!.start();
      expect(await m3.handle('boom'), isTrue);
      expect(m3.getState('done')!.isActive, isTrue);
    });

    test(
      'conflict priority blocks escaping descendant ExitPoint and ancestor '
      'barrier arrival when an earlier sibling region handles the event (H6)',
      () async {
        // Case 1: r2/innerComp::exit -> outside conflicts with r1 a1 -> a2.
        final case1Bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
                        on: {'go': .to(target: 'a2')},
                      ),
                      .composite(id: 'a2'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'innerComp',
                    children: [
                      .composite(
                        id: 'innerComp',
                        initial: 's1',
                        exitPoints: {.abort: .to(target: 'outside')},
                        children: [
                          .composite(
                            id: 's1',
                            on: {'go': .to(exit: .abort)},
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );
        final (m1, e1) = case1Bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('go'), isTrue);
        expect(m1.getState('p')!.isActive, isTrue);
        expect(m1.getState('a2')!.isActive, isTrue);
        expect(m1.getState('s1')!.isActive, isTrue);
        expect(m1.getState('outside')!.isActive, isFalse);

        // Case 2: innerP/ib parking outerR1 at outerP::exit conflicts with ia.
        final case2Bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                exitPoints: {.outerAbort: .to(target: 'outside')},
                children: [
                  .composite(
                    id: 'outerR1',
                    initial: 'innerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'ia',
                            initial: 'ia1',
                            children: [
                              .composite(
                                id: 'ia1',
                                on: {'go': .to(target: 'ia2')},
                              ),
                              .composite(id: 'ia2'),
                            ],
                          ),
                          .composite(
                            id: 'ib',
                            initial: 'ib1',
                            children: [
                              .composite(
                                id: 'ib1',
                                on: {'go': .to(exit: .outerAbort)},
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'o2a',
                    children: [
                      .composite(
                        id: 'o2a',
                        on: {'parkR2': .to(exit: .outerAbort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );
        final (m2, e2) = case2Bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        expect(await m2.handle('go'), isTrue);
        expect(m2.getState('innerP')!.isActive, isTrue);
        expect(m2.getState('ia2')!.isActive, isTrue);
        expect(m2.getState('ib1')!.isActive, isTrue);
      },
    );

    test('EntryPoint -> ExitPoint pass-through counts in requiredRegions, '
        'reopening a parked region prunes _arrivedRegions, and unreachable '
        '0-incoming exit chains do not block preemption (H9, H16)', () async {
      // 1. H9: r1 reaches outerP::exit via inner::entry -> inner::exit.
      final passBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a0',
                  children: [
                    .composite(
                      id: 'a0',
                      on: {'goR1': .to(target: 'inner', entry: .warm)},
                    ),
                    .composite(
                      id: 'inner',
                      entryPoints: {.warm: .to(exit: .fail)},
                      exitPoints: {.fail: .to(exit: .outerAbort)},
                      children: [.composite(id: 'leaf')],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'goR2': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mp, ep) = passBp.compile();
      expect(ep, isEmpty);
      mp!.start();
      expect(await mp.handle('goR2'), isTrue);
      expect(mp.getState('outerP')!.isActive, isTrue);
      expect(await mp.handle('goR1'), isTrue);
      expect(mp.getState('done')!.isActive, isTrue);

      // 2. H16 (#1): reopening a parked region locally prunes _arrivedRegions.
      final pruneBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              on: {'reopenR1': .to(target: 'a1', kind: .local)},
              exitPoints: {.abort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'parkR1': .to(exit: .abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'parkR2': .to(exit: .abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mPrune, ePrune) = pruneBp.compile();
      expect(ePrune, isEmpty);
      mPrune!.start();
      await mPrune.handle('parkR1');
      expect(mPrune.getState('a1')!.isActive, isFalse);
      await mPrune.handle('reopenR1');
      expect(mPrune.getState('a1')!.isActive, isTrue);
      // Because r1 reopened, r2 arriving alone must park instead of exiting p.
      await mPrune.handle('parkR2');
      expect(mPrune.getState('p')!.isActive, isTrue);
      expect(mPrune.getState('done')!.isActive, isFalse);
      await mPrune.handle('parkR1');
      expect(mPrune.getState('done')!.isActive, isTrue);

      // 3. H16 (#2): unreachable 0-incoming inner::exit -> outerP::exit does
      //    not turn outerP::exit into a 2-region barrier.
      final deadChainBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'inner',
                  children: [
                    .composite(
                      id: 'inner',
                      initial: 'leaf',
                      exitPoints: {.fail: .to(exit: .outerAbort)},
                      children: [.composite(id: 'leaf')],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'preempt': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mDead, eDead) = deadChainBp.compile();
      expect(eDead, isEmpty);
      mDead!.start();
      expect(await mDead.handle('preempt'), isTrue);
      expect(mDead.getState('done')!.isActive, isTrue);
    });

    test('switching barriers from a parked region prunes stale arrival from '
        'the first barrier (H2)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                .abort: .to(target: 'aborted'),
                .success: .to(target: 'succeeded'),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  on: {'switchSuccess': .to(exit: .success)},
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'parkAbortA': .to(exit: .abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {
                        'parkAbortB': .to(exit: .abort),
                        'parkSuccessB': .to(exit: .success),
                      },
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'aborted'),
            .composite(id: 'succeeded'),
          ],
        ),
      );

      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();

      // r1 parks at abort, then switches to success.
      expect(await m.handle('parkAbortA'), isTrue);
      expect(m.getState('a1')!.isActive, isFalse);
      expect(m.getState('r1')!.isActive, isTrue);
      expect(await m.handle('switchSuccess'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);

      // r2 arriving at abort must NOT exit p because r1's stale abort
      // arrival was pruned when r1 switched to success.
      expect(await m.handle('parkAbortB'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);
      expect(m.getState('aborted')!.isActive, isFalse);
    });

    test('dropped inner parallel transition does not poison outer tentative '
        'arrivals (H3)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'midP',
                  children: [
                    .parallel(
                      id: 'midP',
                      children: [
                        .composite(
                          id: 'midR1',
                          initial: 'm1',
                          children: [
                            .composite(
                              id: 'm1',
                              on: {'go': .to(target: 'm2')},
                            ),
                            .composite(id: 'm2'),
                          ],
                        ),
                        .composite(
                          id: 'midR2',
                          initial: 'innerP',
                          children: [
                            .parallel(
                              id: 'innerP',
                              children: [
                                .composite(
                                  id: 'ia',
                                  initial: 'ia1',
                                  children: [
                                    .composite(
                                      id: 'ia1',
                                      on: {'go': .to(exit: .outerAbort)},
                                    ),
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
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'o2a',
                  children: [
                    .composite(
                      id: 'o2a',
                      on: {'go': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();

      // midR1 handles 'go' locally, dropping midR2's attempt to reach
      // outerAbort. outerR2 must park cleanly without falsely saturating
      // outerAbort and exiting outerP.
      expect(await m.handle('go'), isTrue);
      expect(m.getState('outerP')!.isActive, isTrue);
      expect(m.getState('m2')!.isActive, isTrue);
      expect(m.getState('ia1')!.isActive, isTrue);
      expect(m.getState('o2a')!.isActive, isFalse);
      expect(m.getState('done')!.isActive, isFalse);
    });

    test(
      'conflict priority catches descendant ExitPoint -> Junction -> outside '
      'via O(1) transitionDomain (H4)',
      () async {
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
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'go': .to(target: 'a2')},
                      ),
                      .composite(id: 'a2'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'innerComp',
                    children: [
                      .composite(
                        id: 'innerComp',
                        initial: 's1',
                        exitPoints: {.abort: .to(target: 'jEscape')},
                        children: [
                          .composite(
                            id: 's1',
                            on: {'go': .to(exit: .abort)},
                          ),
                        ],
                      ),
                      .junction(
                        id: 'jEscape',
                        transitions: [.to(target: 'outside')],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'outside'),
            ],
          ),
        );

        final (m, errors) = bp.compile();
        expect(errors, isEmpty);
        m!.start();

        expect(await m.handle('go'), isTrue);
        expect(m.getState('p')!.isActive, isTrue);
        expect(m.getState('a2')!.isActive, isTrue);
        expect(m.getState('s1')!.isActive, isTrue);
        expect(m.getState('outside')!.isActive, isFalse);
      },
    );

    test(
      'concurrent parallel entry evaluates synchronizing ExitPoint guards '
      'during Phase 1 lookahead and backtracks across Junction branches (H5)',
      () async {
        // 1. Both regions immediately saturate a guarded ExitPoint via
        //    ParallelState EntryPoint. False guard keeps idle active cleanly.
        var allowExit = false;
        var idleExited = false;
        final guardBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                exit: () => idleExited = true,
                on: {'enter': .to(target: 'p', entry: .warm)},
              ),
              .parallel(
                id: 'p',
                entryPoints: {
                  .warm: .any([.to(target: 'j1'), .to(target: 'j2')]),
                },
                exitPoints: {
                  .abort: .to(target: 'done', guard: (_, _) => allowExit),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(id: 'a1'),
                      .junction(
                        id: 'j1',
                        transitions: [.to(exit: .abort)],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(id: 'b1'),
                      .junction(
                        id: 'j2',
                        transitions: [.to(exit: .abort)],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m1, e1) = guardBp.compile();
        expect(e1, isEmpty);
        m1!.start();

        expect(await m1.handle('enter'), isFalse);
        expect(idleExited, isFalse);
        expect(m1.getState('idle')!.isActive, isTrue);

        allowExit = true;
        expect(await m1.handle('enter'), isTrue);
        expect(m1.getState('done')!.isActive, isTrue);

        // 2. Backtracking: r1's initial junction j1 has Branch A -> abort and
        //    Branch B -> normal1. r2's initial junction j2 only goes to abort,
        //    whose guard is false. Lookahead must unwind Branch A and pick
        //    {r1: normal1, r2: parked at abort}.
        final backtrackBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'enter': .to(target: 'p')},
              ),
              .parallel(
                id: 'p',
                exitPoints: {
                  .abort: .to(target: 'done', guard: (_, _) => false),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'j1',
                    children: [
                      .junction(
                        id: 'j1',
                        transitions: [
                          .to(exit: .abort),
                          .to(target: 'normal1'),
                        ],
                      ),
                      .composite(id: 'normal1'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'j2',
                    children: [
                      .junction(
                        id: 'j2',
                        transitions: [.to(exit: .abort)],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m2, e2) = backtrackBp.compile();
        expect(e2, isEmpty);
        m2!.start();

        expect(await m2.handle('enter'), isTrue);
        expect(m2.getState('p')!.isActive, isTrue);
        expect(m2.getState('normal1')!.isActive, isTrue);
        expect(m2.getState('done')!.isActive, isFalse);
      },
    );

    test('exiting ParallelState clears ExitPoint barriers across direct exit, '
        'alternate exit, and deep-history re-entry (H8)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              on: {'leave': .to(target: 'idle')},
              exitPoints: {
                .abort: .to(target: 'done'),
                .fail: .to(target: 'idle'),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  on: {'parkA': .to(exit: .abort)},
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'stepA': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {
                        'parkB': .to(exit: .abort),
                        'fastExit': .to(exit: .fail),
                      },
                    ),
                  ],
                ),
              ],
            ),
            .composite(
              id: 'idle',
              on: {
                'reenter': .to(target: 'p'),
                'reenterDeep': .to(target: 'p', history: .deep),
              },
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();

      // 1. Direct external exit p -> idle clears barrier.
      expect(await m.handle('parkA'), isTrue);
      expect(await m.handle('leave'), isTrue);
      expect(m.getState('idle')!.isActive, isTrue);
      expect(await m.handle('reenter'), isTrue);
      expect(await m.handle('parkB'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);
      expect(m.getState('done')!.isActive, isFalse);

      // 2. Alternate non-sync exit (r2 fastExit) clears barrier.
      expect(await m.handle('leave'), isTrue);
      expect(await m.handle('reenter'), isTrue);
      expect(await m.handle('parkA'), isTrue);
      expect(await m.handle('fastExit'), isTrue);
      expect(m.getState('idle')!.isActive, isTrue);
      expect(await m.handle('reenter'), isTrue);
      expect(await m.handle('parkB'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);

      // 3. Deep-history re-entry restores a2 without leaking r1's old park.
      expect(await m.handle('leave'), isTrue);
      expect(await m.handle('reenter'), isTrue);
      expect(await m.handle('stepA'), isTrue);
      expect(m.getState('a2')!.isActive, isTrue);
      expect(await m.handle('parkA'), isTrue);
      expect(await m.handle('leave'), isTrue);
      expect(await m.handle('reenterDeep'), isTrue);
      expect(m.getState('a2')!.isActive, isTrue);
      expect(await m.handle('parkB'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);
      expect(await m.handle('parkA'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
    });

    test(
      'distinct synchronizing ExitPoints enforce conflict priority in both '
      'directions while allowing concurrent unsaturated parks (H9)',
      () async {
        // 1. r3 parked at abort; 'go' has r1 park at success (higher priority)
        //    vs r2 saturating abort (lower priority). r1 wins; r2 suppressed.
        final parkBeatsSaturateBp =
            PortMachineBlueprint<String, String, _Ent, _Ext>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    exitPoints: {
                      .success: .to(target: 'ok'),
                      .abort: .to(target: 'err'),
                    },
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'go': .to(exit: .success)},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'b1',
                        children: [
                          .composite(
                            id: 'b1',
                            on: {
                              'parkR2Success': .to(exit: .success),
                              'go': .to(exit: .abort),
                            },
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r3',
                        initial: 'c1',
                        children: [
                          .composite(
                            id: 'c1',
                            on: {'parkR3Abort': .to(exit: .abort)},
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'ok'),
                  .composite(id: 'err'),
                ],
              ),
            );
        final (m1, e1) = parkBeatsSaturateBp.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('parkR3Abort'), isTrue);
        expect(await m1.handle('go'), isTrue);
        expect(m1.getState('p')!.isActive, isTrue);
        expect(m1.getState('a1')!.isActive, isFalse);
        expect(m1.getState('b1')!.isActive, isTrue);
        expect(m1.getState('err')!.isActive, isFalse);

        // 2. Flipped priority: r2 parked at success; 'go' has r1 saturate
        //    success (higher priority) vs r3 trying to park at abort (lower
        //    priority). r1 exits p to ok, and r3's park action must NOT run.
        var r3ParkActionRan = false;
        final saturateBeatsParkBp =
            PortMachineBlueprint<String, String, _Ent, _Ext>(
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    exitPoints: {
                      .success: .to(target: 'ok'),
                      .abort: .to(target: 'err'),
                    },
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'go': .to(exit: .success)},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'b1',
                        children: [
                          .composite(
                            id: 'b1',
                            on: {
                              'parkR2Success': .to(exit: .success),
                              'parkR2Abort': .to(exit: .abort),
                            },
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r3',
                        initial: 'c1',
                        children: [
                          .composite(
                            id: 'c1',
                            on: {
                              'go': .to(
                                exit: .abort,
                                action: (_, _) => r3ParkActionRan = true,
                              ),
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'ok'),
                  .composite(id: 'err'),
                ],
              ),
            );
        final (m2, e2) = saturateBeatsParkBp.compile();
        expect(e2, isEmpty);
        m2!.start();
        expect(await m2.handle('parkR2Success'), isTrue);
        expect(await m2.handle('go'), isTrue);
        expect(m2.getState('ok')!.isActive, isTrue);
        expect(r3ParkActionRan, isFalse);

        // 3. Concurrent unsaturated parks at distinct barriers: r1 parks at
        //    success (1/2) and r3 parks at abort (1/2) on one event when r2
        //    has no handler for that event -> disjoint exit sets, both park!
        final concurrentBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {
                  .success: .to(target: 'ok'),
                  .abort: .to(target: 'err'),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'bothPark': .to(exit: .success)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {
                          'finSuccess': .to(exit: .success),
                          'finAbort': .to(exit: .abort),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r3',
                    initial: 'c1',
                    children: [
                      .composite(
                        id: 'c1',
                        on: {'bothPark': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'ok'),
              .composite(id: 'err'),
            ],
          ),
        );
        final (m3, e3) = concurrentBp.compile();
        expect(e3, isEmpty);
        m3!.start();
        expect(await m3.handle('bothPark'), isTrue);
        expect(m3.getState('p')!.isActive, isTrue);
        expect(m3.getState('a1')!.isActive, isFalse);
        expect(m3.getState('c1')!.isActive, isFalse);
        expect(m3.getState('b1')!.isActive, isTrue);
      },
    );

    test('nested parallel entry merges saturated inner barrier into outer '
        'ExitPoint and drops consumed parks (H2)', () async {
      var allowOuter = false;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {
                .outerAbort: .to(target: 'done', guard: (_, _) => allowOuter),
              },
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 's1',
                  children: [
                    .composite(
                      id: 's1',
                      on: {'go': .to(target: 'innerP')},
                    ),
                    .parallel(
                      id: 'innerP',
                      exitPoints: {.abort: .to(exit: .outerAbort)},
                      children: [
                        .composite(
                          id: 'ia',
                          initial: 'jIa',
                          children: [
                            .junction(
                              id: 'jIa',
                              transitions: [.to(exit: .abort)],
                            ),
                          ],
                        ),
                        .composite(
                          id: 'ib',
                          initial: 'jIb',
                          children: [
                            .junction(
                              id: 'jIb',
                              transitions: [.to(exit: .abort)],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'go': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();

      // outerR1 enters innerP (ia parks + ib saturates innerAbort -> outerAbort
      // parks outerR1 at outerAbort), AND outerR2 fires outerAbort simultaneously.
      // With allowOuter == false, outerR2's completion must see outerR1's
      // outerAbort park and fail Phase 1 cleanly instead of stranding!
      expect(await m.handle('go'), isTrue);
      // outerR1 parked at outerAbort (because outerR2's final arrival failed
      // guard), while outerR2 stayed in r2a.
      expect(m.getState('outerP')!.isActive, isTrue);
      expect(m.getState('r2a')!.isActive, isTrue);

      allowOuter = true;
      expect(await m.handle('go'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);

      // Case B: innerAbort saturates into a normal state inside outerR1;
      // consumed innerAbort park must NOT leak as a ghost park.
      var normalReached = false;
      final bpNormal = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'outerP')},
            ),
            .parallel(
              id: 'outerP',
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'innerP',
                  children: [
                    .parallel(
                      id: 'innerP',
                      exitPoints: {.abort: .to(target: 'afterInner')},
                      children: [
                        .composite(
                          id: 'ia',
                          initial: 'jIa',
                          children: [
                            .junction(
                              id: 'jIa',
                              transitions: [.to(exit: .abort)],
                            ),
                          ],
                        ),
                        .composite(
                          id: 'ib',
                          initial: 'jIb',
                          children: [
                            .junction(
                              id: 'jIb',
                              transitions: [.to(exit: .abort)],
                            ),
                          ],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'afterInner',
                      entry: () => normalReached = true,
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'r2a',
                  children: [.composite(id: 'r2a')],
                ),
              ],
            ),
          ],
        ),
      );
      final (mn, en) = bpNormal.compile();
      expect(en, isEmpty);
      mn!.start();
      expect(await mn.handle('go'), isTrue);
      expect(normalReached, isTrue);
      expect(mn.getState('afterInner')!.isActive, isTrue);
      expect(mn.getState('r2a')!.isActive, isTrue);
    });

    test('direct descendant entry into ParallelState coordinates tentative '
        'arrivals and backtracks across regions (H3)', () async {
      var allowExit = false;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'a2')},
            ),
            .parallel(
              id: 'p',
              exitPoints: {
                .abort: .to(target: 'done', guard: (_, _) => allowExit),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .composite(
                      id: 'a2',
                      initial: 'jA',
                      children: [
                        .junction(
                          id: 'jA',
                          transitions: [.to(exit: .abort)],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'jB',
                  children: [
                    .junction(
                      id: 'jB',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();

      // Both a2.initial and r2.initial hit p::exit(abort); guard is false so
      // idle -> a2 must stay disabled before idle exits!
      expect(await m.handle('go'), isFalse);
      expect(m.getState('idle')!.isActive, isTrue);

      allowExit = true;
      expect(await m.handle('go'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
    });

    test('deep history re-entry into non-initial composites with coupled '
        'synchronizing ExitPoints evaluates guards statically (H4)', () async {
      var allowExit = false;
      var exitOnReentry = false;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .composite(
              id: 'idle',
              on: {'restore': .to(target: 'p', history: .deep)},
            ),
            .parallel(
              id: 'p',
              exitPoints: {
                .abort: .to(target: 'done', guard: (_, _) => allowExit),
              },
              on: {'leave': .to(target: 'idle')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'prep': .to(target: 'aHist')},
                    ),
                    .composite(
                      id: 'aHist',
                      initial: 'jA',
                      children: [
                        .junction(
                          id: 'jA',
                          transitions: [
                            .to(exit: .abort, guard: (_, _) => exitOnReentry),
                            .to(
                              target: 'aHist',
                              kind: .local,
                              guard: (_, _) => !exitOnReentry,
                            ),
                            .to(target: 'aLeaf'),
                          ],
                        ),
                        .composite(id: 'aLeaf'),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'prep': .to(target: 'bHist')},
                    ),
                    .composite(
                      id: 'bHist',
                      initial: 'jB',
                      children: [
                        .junction(
                          id: 'jB',
                          transitions: [
                            .to(exit: .abort, guard: (_, _) => exitOnReentry),
                          ],
                          defaultTransition: .to(target: 'bHist', kind: .local),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();

      // Move both regions into their non-initial composite states (completed
      // with no child history recorded), then leave p.
      expect(await m.handle('prep'), isTrue);
      expect(m.getState('aHist')!.isActive, isTrue);
      expect(m.getState('bHist')!.isActive, isTrue);
      expect(await m.handle('leave'), isTrue);
      expect(m.getState('idle')!.isActive, isTrue);

      // On deep-history restore, r1 restores aHist (jA tries abort first, then
      // falls back to aLeaf) while r2 restores bHist (jB only hits abort whose
      // guard is false). CPS backtracking must backtrack jA to aLeaf while jB
      // parks at abort!
      exitOnReentry = true;
      expect(await m.handle('restore'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);
      expect(m.getState('aLeaf')!.isActive, isTrue);
      expect(m.getState('bHist')!.isActive, isFalse);
    });

    test('CPS backtracking unwinds across EntryPoint .any(), 2-level nested '
        'parallels, and Machine.start() (H5, H6)', () async {
      // 1. 2-level nested parallel: outerR1 enters innerP (where ia can
      //    either park at outerAbort OR go to iaSafe), while outerR2 only
      //    reaches outerAbort (guard: false). outerR2 failure must unwind
      //    back into innerP/ia to pick iaSafe!
      final nestedBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {
                .outerAbort: .to(target: 'done', guard: (_, _) => false),
              },
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'innerP',
                  children: [
                    .parallel(
                      id: 'innerP',
                      children: [
                        .composite(
                          id: 'ia',
                          initial: 'jIa',
                          children: [
                            .junction(
                              id: 'jIa',
                              transitions: [
                                .to(exit: .outerAbort),
                                .to(target: 'iaSafe'),
                              ],
                            ),
                            .composite(id: 'iaSafe'),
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
                .composite(
                  id: 'outerR2',
                  initial: 'jR2',
                  children: [
                    .junction(
                      id: 'jR2',
                      transitions: [.to(exit: .outerAbort)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mStart, eStart) = nestedBp.compile();
      expect(eStart, isEmpty);
      // Also verifies H6: Machine.start() runs full CPS lookahead!
      expect(mStart!.start(), isTrue);
      expect(mStart.getState('iaSafe')!.isActive, isTrue);
      expect(mStart.getState('ib1')!.isActive, isTrue);
      expect(mStart.getState('outerR2')!.isActive, isFalse);

      // 2. Composite EntryPoint .any() backtracking inside a parallel region.
      final bp2 = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'comp', entry: .warm)},
            ),
            .parallel(
              id: 'p',
              exitPoints: {.abort: .to(target: 'done', guard: (_, _) => false)},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'comp',
                  children: [
                    .composite(
                      id: 'comp',
                      entryPoints: {
                        .warm: .any([.to(target: 'jPark'), .to(target: 'sub')]),
                      },
                      children: [
                        .junction(
                          id: 'jPark',
                          transitions: [.to(exit: .abort)],
                        ),
                        .composite(id: 'sub'),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'jR2',
                  children: [
                    .junction(
                      id: 'jR2',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mEp2, eEp2) = bp2.compile();
      expect(eEp2, isEmpty);
      mEp2!.start();
      expect(await mEp2.handle('go'), isTrue);
      expect(mEp2.getState('sub')!.isActive, isTrue);
      expect(mEp2.getState('r2')!.isActive, isFalse);
    });

    test('O(1) transitionDomain suppresses lower-priority region escapes via '
        'Junction -> ExitPoint, nested ExitPoint -> outside, and EntryPoint -> '
        'Junction -> outside (H8)', () async {
      // 1. r1 transitions internally a1 -> a2; r2 escapes p via
      //    b1 -> jEsc -> p::exit(abort) (non-sync). r1 must win!
      var r2Escaped = false;
      final jExitBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                .abort: .to(target: 'done', action: (_, _) => r2Escaped = true),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'go': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'go': .to(target: 'jEsc')},
                    ),
                    .junction(
                      id: 'jEsc',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m1, e1) = jExitBp.compile();
      expect(e1, isEmpty);
      m1!.start();
      expect(await m1.handle('go'), isTrue);
      expect(m1.getState('a2')!.isActive, isTrue);
      expect(m1.getState('b1')!.isActive, isTrue);
      expect(r2Escaped, isFalse);

      // 2. r2 escapes p via nested composite ExitPoint -> outer ExitPoint.
      var nestedEscaped = false;
      final nestedExitBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                .outerAbort: .to(
                  target: 'done',
                  action: (_, _) => nestedEscaped = true,
                ),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'go': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'inner',
                  children: [
                    .composite(
                      id: 'inner',
                      initial: 'b1',
                      exitPoints: {.abort: .to(exit: .outerAbort)},
                      children: [
                        .composite(
                          id: 'b1',
                          on: {'go': .to(exit: .abort)},
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m2, e2) = nestedExitBp.compile();
      expect(e2, isEmpty);
      m2!.start();
      expect(await m2.handle('go'), isTrue);
      expect(m2.getState('a2')!.isActive, isTrue);
      expect(m2.getState('b1')!.isActive, isTrue);
      expect(nestedEscaped, isFalse);

      // 3. r2 escapes p via EntryPoint -> Junction -> outside.
      var epEscaped = false;
      final epEscBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
                      on: {'go': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'go': .to(target: 'inner', entry: .warm)},
                    ),
                    .composite(
                      id: 'inner',
                      entryPoints: {.warm: .to(target: 'jOut')},
                      children: [
                        .junction(
                          id: 'jOut',
                          transitions: [
                            .to(
                              target: 'done',
                              action: (_, _) => epEscaped = true,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m3, e3) = epEscBp.compile();
      expect(e3, isEmpty);
      m3!.start();
      expect(await m3.handle('go'), isTrue);
      expect(m3.getState('a2')!.isActive, isTrue);
      expect(m3.getState('b1')!.isActive, isTrue);
      expect(epEscaped, isFalse);
    });

    test('ParallelState owner --(.local)--> interior Junction -> synchronizing '
        'ExitPoint parks its region cleanly without RangeError (C1)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {.abort: .to(target: 'done')},
              on: {'parkR1': .to(target: 'j1', kind: .local)},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .junction(
                      id: 'j1',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'parkR2': .to(exit: .abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();
      expect(await m.handle('parkR1'), isTrue);
      expect(m.getState('p')!.isActive, isTrue);
      expect(m.getState('a1')!.isActive, isFalse);
      expect(m.getState('b1')!.isActive, isTrue);

      expect(await m.handle('parkR2'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
    });

    test(
      'Fork targeting a nested ParallelState threads tentative arrivals and '
      'backtracks through chained Junctions across outer sibling regions',
      () async {
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
                  .to(target: 'j1'),
                  .to(target: 'ib2'),
                ],
              ),
              .parallel(
                id: 'outerP',
                exitPoints: {
                  .outerAbort: .to(target: 'done', guard: (_, _) => false),
                },
                children: [
                  .composite(
                    id: 'outerR1',
                    initial: 'innerP',
                    children: [
                      .parallel(
                        id: 'innerP',
                        children: [
                          .composite(
                            id: 'ia',
                            initial: 'ia1',
                            children: [
                              .composite(id: 'ia1'),
                              .junction(
                                id: 'j1',
                                transitions: [
                                  .to(target: 'j2'),
                                  .to(target: 'iaSafe'),
                                ],
                              ),
                              .junction(
                                id: 'j2',
                                transitions: [.to(exit: .outerAbort)],
                              ),
                              .composite(id: 'iaSafe'),
                            ],
                          ),
                          .composite(
                            id: 'ib',
                            initial: 'ib1',
                            children: [
                              .composite(id: 'ib1'),
                              .composite(id: 'ib2'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'jR2',
                    children: [
                      .junction(
                        id: 'jR2',
                        transitions: [.to(exit: .outerAbort)],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();

        // Fork enters outerP -> innerP (ia -> j1 -> j2 -> outerAbort, ib -> ib2)
        // and default-enters outerR2 (jR2 -> outerAbort). Because outerAbort's
        // guard is false, CPS backtracks through j1 -> j2 to j1 -> iaSafe!
        expect(await m.handle('go'), isTrue);
        expect(m.getState('iaSafe')!.isActive, isTrue);
        expect(m.getState('ib2')!.isActive, isTrue);
        expect(m.getState('outerR2')!.isActive, isFalse);
      },
    );

    test(
      'Phase 1 tentative barrier state clears exited ParallelState barriers '
      'and prunes re-routed sibling barriers without stale live leakage (H1)',
      () async {
        // 1. Direct repro of H1: r1 is parked at abort (1/2); external resetP
        //    (and ancestor resetOuter) exits p and enters r1 -> a1 and
        //    r2 -> j2 -> abort (guard: false). Clearing exited parallel
        //    barriers in Phase 1 ensures r2 parks at abort (1/2) without
        //    seeing stale live {r1} or evaluating abort's guard!
        var enterR2ToAbort = false;
        var guardEvalCount = 0;
        final h1Bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'p',
                on: {'resetOuter': .to(target: 'outer', kind: .external)},
                children: [
                  .parallel(
                    id: 'p',
                    on: {'resetP': .to(target: 'p', kind: .external)},
                    exitPoints: {
                      .abort: .to(
                        target: 'done',
                        guard: (_, _) {
                          guardEvalCount++;
                          return false;
                        },
                      ),
                    },
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'parkR1': .to(exit: .abort)},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'j2',
                        children: [
                          .junction(
                            id: 'j2',
                            transitions: [
                              .to(
                                exit: .abort,
                                guard: (_, _) => enterR2ToAbort,
                              ),
                              .to(target: 'b1'),
                            ],
                          ),
                          .composite(
                            id: 'b1',
                            on: {'parkR2': .to(target: 'j2')},
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (mh1, eh1) = h1Bp.compile();
        expect(eh1, isEmpty);
        mh1!.start();
        expect(await mh1.handle('parkR1'), isTrue);
        expect(mh1.getState('a1')!.isActive, isFalse);

        // Fresh external re-entry into p: r1 enters a1, r2 parks at abort (1/2).
        enterR2ToAbort = true;
        guardEvalCount = 0;
        expect(await mh1.handle('resetP'), isTrue);
        expect(guardEvalCount, 0);
        expect(mh1.getState('a1')!.isActive, isTrue);
        expect(mh1.getState('b1')!.isActive, isFalse);

        // Ancestor resetOuter exits outer (and p) and re-enters cleanly too.
        guardEvalCount = 0;
        expect(await mh1.handle('resetOuter'), isTrue);
        expect(guardEvalCount, 0);
        expect(mh1.getState('a1')!.isActive, isTrue);
        expect(mh1.getState('b1')!.isActive, isFalse);

        // 2. Barrier self-loop p::exit(abort) -> p clears stale barrier state
        //    so re-entry parking r2 at abort (1/2) does not falsely saturate.
        var loopEnterR2ToAbort = false;
        var loopAbortCalls = 0;
        final loopBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {
                  .abort: .to(
                    target: 'p',
                    guard: (_, _) {
                      loopAbortCalls++;
                      return loopAbortCalls == 1;
                    },
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'parkR1': .to(exit: .abort)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'j2',
                    children: [
                      .junction(
                        id: 'j2',
                        transitions: [
                          .to(
                            exit: .abort,
                            guard: (_, _) => loopEnterR2ToAbort,
                          ),
                          .to(target: 'b1'),
                        ],
                      ),
                      .composite(
                        id: 'b1',
                        on: {'parkR2': .to(target: 'j2')},
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
        final (mLoop, eLoop) = loopBp.compile();
        expect(eLoop, isEmpty);
        mLoop!.start();
        // Park r2 first via j2, then have r1 complete abort -> p (guard passes
        // once). On fresh entry into p, r2 enters j2 -> abort (1/2) without
        // seeing stale {r2} or evaluating abort's guard a second time!
        loopEnterR2ToAbort = true;
        expect(await mLoop.handle('parkR2'), isTrue);
        expect(mLoop.getState('b1')!.isActive, isFalse);

        expect(await mLoop.handle('parkR1'), isTrue);
        expect(loopAbortCalls, 1);
        expect(mLoop.getState('a1')!.isActive, isTrue);
        expect(mLoop.getState('b1')!.isActive, isFalse);

        // 3. Re-routing parked region r1 to a sibling barrier via p --(.local)-->
        //    j1 prunes r1 from abort in tentative state as well as live state.
        var allowAbort = false;
        final pruneBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                on: {'rerouteR1': .to(target: 'j1', kind: .local)},
                exitPoints: {
                  .abort: .to(target: 'done', guard: (_, _) => allowAbort),
                  .fail: .to(target: 'done'),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'parkAbort': .to(exit: .abort)},
                      ),
                      .junction(
                        id: 'j1',
                        transitions: [.to(exit: .fail)],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {
                          'parkR2Abort': .to(exit: .abort),
                          'parkR2Fail': .to(exit: .fail),
                        },
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (mp, ep) = pruneBp.compile();
        expect(ep, isEmpty);
        mp!.start();
        expect(await mp.handle('parkAbort'), isTrue);
        expect(await mp.handle('rerouteR1'), isTrue);
        expect(mp.getState('p')!.isActive, isTrue);
        expect(await mp.handle('parkR2Fail'), isTrue);
        expect(mp.getState('done')!.isActive, isTrue);
      },
    );

    test(
      'deep nested synchronizing ExitPoint chain resolves in linear time (M1)',
      () async {
        const depth = 20;
        PortBasicBlueprint<String, String, _Ent, _Ext> buildNested(int level) {
          if (level == depth) {
            return .composite(
              id: 'leaf',
              on: {'go': .to(exit: .abort)},
            );
          }
          return .parallel(
            id: 'p$level',
            exitPoints: {
              .abort: level == 0
                  ? .to(target: 'done')
                  : .to(exit: .abort, owner: 'p${level - 1}'),
            },
            children: [
              .composite(
                id: 'rA$level',
                initial: level + 1 == depth ? 'leaf' : 'p${level + 1}',
                children: [buildNested(level + 1)],
              ),
              .composite(
                id: 'rB$level',
                initial: 'b$level',
                children: [
                  .composite(
                    id: 'b$level',
                    on: {'go': .to(exit: .abort)},
                  ),
                ],
              ),
            ],
          );
        }

        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p0',
            children: [
              buildNested(0),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m, errors) = bp.compile();
        expect(errors, isEmpty);
        m!.start();

        final sw = Stopwatch()..start();
        expect(await m.handle('go'), isTrue);
        sw.stop();
        expect(m.getState('done')!.isActive, isTrue);
        expect(sw.elapsedMilliseconds, lessThan(200));
      },
    );

    test(
      'owner --(.local)--> interior Junction -> synchronizing p::exit executes '
      'incoming actions before exiting the arriving region on both parking and '
      'final arrivals (M2 / PSSM Transition 011-D)',
      () async {
        final trace = <String>[];
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exit: () => trace.add('exit(p)'),
                exitPoints: {
                  .abort: .to(
                    target: 'done',
                    action: (_, _) => trace.add('act(abort->done)'),
                  ),
                },
                on: {
                  'park1': .to(
                    target: 'j1',
                    kind: .local,
                    action: (_, _) => trace.add('act(p->j1)'),
                  ),
                  'finish2': .to(
                    target: 'j2',
                    kind: .local,
                    action: (_, _) => trace.add('act(p->j2)'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    exit: () => trace.add('exit(r1)'),
                    children: [
                      .composite(id: 'a1', exit: () => trace.add('exit(a1)')),
                      .junction(
                        id: 'j1',
                        transitions: [
                          .to(
                            exit: .abort,
                            action: (_, _) => trace.add('act(j1->abort)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    exit: () => trace.add('exit(r2)'),
                    children: [
                      .composite(id: 'b1', exit: () => trace.add('exit(b1)')),
                      .junction(
                        id: 'j2',
                        transitions: [
                          .to(
                            exit: .abort,
                            action: (_, _) => trace.add('act(j2->abort)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => trace.add('entry(done)')),
            ],
          ),
        );
        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();

        // First (parking) arrival: incoming actions run BEFORE exiting a1.
        expect(await m.handle('park1'), isTrue);
        expect(m.getState('p')!.isActive, isTrue);
        expect(m.getState('r1')!.isActive, isTrue);
        expect(m.getState('a1')!.isActive, isFalse);
        expect(m.getState('b1')!.isActive, isTrue);
        expect(trace, ['act(p->j1)', 'act(j1->abort)', 'exit(a1)']);

        // Second (final) arrival: incoming actions run BEFORE exiting r1/b1/r2/p.
        trace.clear();
        expect(await m.handle('finish2'), isTrue);
        expect(m.getState('done')!.isActive, isTrue);
        expect(trace, [
          'act(p->j2)',
          'act(j2->abort)',
          'exit(r1)',
          'exit(b1)',
          'exit(r2)',
          'exit(p)',
          'act(abort->done)',
          'entry(done)',
        ]);
      },
    );

    test('entered Junction -> ParallelState (.local, .deep) preserves earlier '
        'region tentative barrier parks in Phase 1 (H2)', () async {
      // 3-region parallel: r1 enters abort (1/2), r2 enters j2 -> p (.local,
      // .deep), r3 enters abort (2/2, guard: false). Phase 1 must preserve
      // r1's tentative park across r2's region-scoped deep history so r3 sees
      // saturation, fails guard: false, and disables the transition cleanly!
      var allowAbort = false;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'p')},
            ),
            .parallel(
              id: 'p',
              exitPoints: {
                .abort: .to(target: 'done', guard: (_, _) => allowAbort),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'j1',
                  children: [
                    .junction(
                      id: 'j1',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'j2',
                  deepHistoryDefault: .to(target: 'b1'),
                  children: [
                    .junction(
                      id: 'j2',
                      transitions: [
                        .to(target: 'p', kind: .local, history: .deep),
                      ],
                    ),
                    .composite(id: 'b1'),
                  ],
                ),
                .composite(
                  id: 'r3',
                  initial: 'j3',
                  children: [
                    .junction(
                      id: 'j3',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();
      expect(await m.handle('go'), isFalse);
      expect(m.getState('idle')!.isActive, isTrue);

      allowAbort = true;
      expect(await m.handle('go'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
      await _assertSerializerRoundTrip(bp, m, ['done']);
    });

    test(
      'simultaneous local reopen of parked region and sibling barrier arrival '
      'prunes tentative barrier state without spurious guard calls (H4)',
      () async {
        var guardCalls = 0;
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exitPoints: {
                  .abort: .to(
                    target: 'done',
                    guard: (_, _) {
                      guardCalls++;
                      return true;
                    },
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    on: {'swap': .to(target: 'a1', kind: .local)},
                    children: [
                      .composite(
                        id: 'a1',
                        on: {'parkR1': .to(exit: .abort)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        on: {'swap': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();
        expect(await m.handle('parkR1'), isTrue);
        expect(m.getState('a1')!.isActive, isFalse);

        guardCalls = 0;
        expect(await m.handle('swap'), isTrue);
        expect(guardCalls, 0);
        expect(m.getState('a1')!.isActive, isTrue);
        expect(m.getState('b1')!.isActive, isFalse);
        expect(m.getState('done')!.isActive, isFalse);
      },
    );

    test(
      '_mergeExitPointArrivals clears sibling barrier parks from exited inner '
      'parallels during 3-level nested simultaneous barrier completions (H5)',
      () async {
        // Test both region orders: ir3 parking at fail BEFORE ir1/ir2 saturate
        // abort, and ir3 parking at fail AFTER ir1/ir2 saturate abort.
        for (final parkFirst in [true, false]) {
          final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
            root: .composite(
              id: 'root',
              initial: 'outerP',
              children: [
                .parallel(
                  id: 'outerP',
                  exitPoints: {.outerAbort: .to(target: 'done')},
                  children: [
                    .parallel(
                      id: 'midP',
                      exitPoints: {.midAbort: .to(exit: .outerAbort)},
                      children: [
                        .composite(
                          id: 'midR1',
                          initial: 'waitInner',
                          children: [
                            .composite(
                              id: 'waitInner',
                              on: {'go': .to(target: 'innerP')},
                            ),
                            .parallel(
                              id: 'innerP',
                              exitPoints: {
                                .abort: .to(exit: .midAbort),
                                .fail: .to(target: 'done'),
                              },
                              children: [
                                if (parkFirst)
                                  .composite(
                                    id: 'ir3',
                                    initial: 'jIr3',
                                    children: [
                                      .junction(
                                        id: 'jIr3',
                                        transitions: [.to(exit: .fail)],
                                      ),
                                    ],
                                  ),
                                .composite(
                                  id: 'ir1',
                                  initial: 'jIr1',
                                  children: [
                                    .junction(
                                      id: 'jIr1',
                                      transitions: [.to(exit: .abort)],
                                    ),
                                  ],
                                ),
                                .composite(
                                  id: 'ir2',
                                  initial: 'jIr2',
                                  children: [
                                    .junction(
                                      id: 'jIr2',
                                      transitions: [.to(exit: .abort)],
                                    ),
                                  ],
                                ),
                                if (!parkFirst)
                                  .composite(
                                    id: 'ir3',
                                    initial: 'jIr3',
                                    children: [
                                      .junction(
                                        id: 'jIr3',
                                        transitions: [.to(exit: .fail)],
                                      ),
                                    ],
                                  ),
                                .composite(
                                  id: 'ir4',
                                  initial: 'ir4a',
                                  children: [
                                    .composite(
                                      id: 'ir4a',
                                      on: {'ir4Fail': .to(exit: .fail)},
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                        .composite(
                          id: 'midR2',
                          initial: 'm2a',
                          children: [
                            .composite(
                              id: 'm2a',
                              on: {'go': .to(exit: .midAbort)},
                            ),
                          ],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'outerR2',
                      initial: 'o2a',
                      children: [
                        .composite(
                          id: 'o2a',
                          on: {'go': .to(exit: .outerAbort)},
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );
          final (m, e) = bp.compile();
          expect(e, isEmpty);
          m!.start();
          expect(await m.handle('go'), isTrue);
          expect(m.getState('done')!.isActive, isTrue);
          await _assertSerializerRoundTrip(bp, m, ['done']);
        }
      },
    );

    test(
      'ParallelState CPS lookahead deduplicates failed tentative barrier '
      'states to avoid O(B^R) backtracking on wide parallel states (H6)',
      () async {
        const regions = 18;
        var lastCalls = 0;
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'enter': .to(target: 'p')},
              ),
              .parallel(
                id: 'p',
                children: [
                  for (var i = 0; i < regions; i++)
                    .composite(
                      id: 'r$i',
                      initial: 'j$i',
                      children: [
                        .junction(
                          id: 'j$i',
                          transitions: i == regions - 1
                              ? [
                                  .to(
                                    target: 's${i}_a',
                                    guard: (_, _) {
                                      lastCalls++;
                                      return false;
                                    },
                                  ),
                                ]
                              : [
                                  .to(target: 's${i}_a'),
                                  .to(target: 's${i}_b'),
                                ],
                        ),
                        .composite(id: 's${i}_a'),
                        .composite(id: 's${i}_b'),
                      ],
                    ),
                ],
              ),
              .parallel(
                id: 'unrelated',
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 'ur1',
                    initial: 'us1',
                    children: [
                      .composite(
                        id: 'us1',
                        on: {'ux': .to(exit: .abort)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'ur2',
                    initial: 'us2',
                    children: [
                      .composite(
                        id: 'us2',
                        on: {'ux': .to(exit: .abort)},
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();
        final sw = Stopwatch()..start();
        expect(await m.handle('enter'), isFalse);
        sw.stop();
        expect(lastCalls, 1);
        expect(sw.elapsedMilliseconds, lessThan(200));
      },
    );

    test('local transition into parked region preserves join-parked sibling '
        'without spurious barrier saturation (M3)', () async {
      // r2 arrives at join while r1 parks at abort (1/2). Firing
      // p --(.local)--> a1 reopens r1 cleanly while keeping r2 parked at join
      // without triggering abort's guard.
      var r2EnterAbort = false;
      var abortGuards = 0;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              on: {'reopenR1': .to(target: 'a1', kind: .local)},
              exitPoints: {
                .abort: .to(
                  target: 'done',
                  guard: (_, _) {
                    abortGuards++;
                    return false;
                  },
                ),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  completion: [.to(target: 'join')],
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'parkR1': .to(exit: .abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'j2',
                  completion: [.to(target: 'join')],
                  children: [
                    .junction(
                      id: 'j2',
                      transitions: [
                        .to(exit: .abort, guard: (_, _) => r2EnterAbort),
                        .to(target: 'b1'),
                      ],
                    ),
                    .composite(
                      id: 'b1',
                      on: {'finishR2': .to(target: 'r2Done')},
                    ),
                    .finish(id: 'r2Done'),
                  ],
                ),
              ],
            ),
            .join(
              id: 'join',
              defaultTransition: .to(target: 'done'),
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();
      expect(await m.handle('finishR2'), isTrue);
      expect(m.getState('r2')!.isActive, isFalse);
      expect(await m.handle('parkR1'), isTrue);
      expect(m.getState('a1')!.isActive, isFalse);

      r2EnterAbort = true;
      abortGuards = 0;
      expect(await m.handle('reopenR1'), isTrue);
      expect(abortGuards, 0);
      expect(m.getState('a1')!.isActive, isTrue);
      expect(m.getState('b1')!.isActive, isFalse);
    });

    test('CPS parallel lookahead isolates visiting across sibling regions '
        'without poisoning failedStates (H1)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'jStart')},
            ),
            .junction(
              id: 'jStart',
              transitions: [.to(target: 'p')],
            ),
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'j1',
                  children: [
                    .junction(
                      id: 'j1',
                      transitions: [
                        .to(target: 'sharedC', entry: .warm),
                        .to(target: 'r1a'),
                      ],
                    ),
                    .composite(id: 'r1a'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'j2',
                  children: [
                    .junction(
                      id: 'j2',
                      transitions: [.to(target: 'sharedC', entry: .warm)],
                    ),
                  ],
                ),
              ],
            ),
            .composite(
              id: 'sharedC',
              initial: 'sc1',
              entryPoints: {.warm: .to(target: 'sc1')},
              children: [.composite(id: 'sc1')],
            ),
            // Unrelated synchronizing ExitPoint activates CPS mode.
            .parallel(
              id: 'unrelated',
              exitPoints: {.abort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'ur1',
                  initial: 'us1',
                  children: [
                    .composite(
                      id: 'us1',
                      on: {'u': .to(exit: .abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'ur2',
                  initial: 'us2',
                  children: [
                    .composite(
                      id: 'us2',
                      on: {'u': .to(exit: .abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();
      expect(await m.handle('go'), isTrue);
      expect(m.getState('sc1')!.isActive, isTrue);
      await _assertSerializerRoundTrip(bp, m, ['sharedC', 'sc1']);
    });

    test('cycle through ExitPointState on an earlier branch does not disable '
        'a valid later branch (H2)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'top', entry: .warm)},
            ),
            .composite(
              id: 'top',
              initial: 'p',
              entryPoints: {
                .warm: .any([
                  .to(target: 'p'),
                  .to(target: 's3', entry: .warm),
                ]),
              },
              children: [
                .parallel(
                  id: 'p',
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'jR1',
                      children: [
                        .junction(
                          id: 'jR1',
                          transitions: [.to(target: 's1', entry: .warm)],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'jDead',
                      children: [
                        .junction(
                          id: 'jDead',
                          transitions: [
                            .to(target: 'r2a', guard: (_, _) => false),
                          ],
                        ),
                        .composite(id: 'r2a'),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 's1',
                  initial: 's1a',
                  entryPoints: {
                    .warm: .any([.to(target: 'wrap'), .to(target: 's1a')]),
                  },
                  children: [
                    .composite(id: 's1a'),
                    .composite(
                      id: 'wrap',
                      initial: 'jWrap',
                      children: [
                        .junction(
                          id: 'jWrap',
                          transitions: [.to(target: 's3', entry: .warm)],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 's3',
                  initial: 's3a',
                  entryPoints: {.warm: .to(exit: .abort)},
                  exitPoints: {.abort: .to(target: 's1', entry: .warm)},
                  children: [.composite(id: 's3a')],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();
      expect(await m.handle('go'), isTrue);
      expect(m.getState('s1a')!.isActive, isTrue);
      await _assertSerializerRoundTrip(bp, m, ['s1', 's1a']);
    });

    test('fresh nested parallel entry canonicalizes empty tentative barriers '
        'so failedStates deduplicates wide parallel states (H5)', () async {
      const regions = 14;
      var lastCalls = 0;
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'enter': .to(target: 'p')},
            ),
            .parallel(
              id: 'p',
              children: [
                for (var i = 0; i < regions - 1; i++)
                  .composite(
                    id: 'r$i',
                    initial: 'j$i',
                    children: [
                      .junction(
                        id: 'j$i',
                        transitions: [
                          .to(target: 'np$i'),
                          .to(target: 'leaf$i'),
                        ],
                      ),
                      .parallel(
                        id: 'np$i',
                        exitPoints: {.abort: .to(target: 'done')},
                        children: [
                          .composite(
                            id: 'np${i}_a',
                            initial: 'np${i}_a1',
                            children: [
                              .composite(
                                id: 'np${i}_a1',
                                on: {'np$i': .to(exit: .abort)},
                              ),
                            ],
                          ),
                          .composite(
                            id: 'np${i}_b',
                            initial: 'np${i}_b1',
                            children: [
                              .composite(
                                id: 'np${i}_b1',
                                on: {'np$i': .to(exit: .abort)},
                              ),
                            ],
                          ),
                        ],
                      ),
                      .composite(id: 'leaf$i'),
                    ],
                  ),
                .composite(
                  id: 'rLast',
                  initial: 'jLast',
                  children: [
                    .junction(
                      id: 'jLast',
                      transitions: [
                        .to(
                          target: 'lastLeaf',
                          guard: (_, _) {
                            lastCalls++;
                            return false;
                          },
                        ),
                      ],
                    ),
                    .composite(id: 'lastLeaf'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();
      expect(await m.handle('enter'), isFalse);
      expect(lastCalls, 1);
    });

    test('ParallelState EntryPoint defers unentered sibling actions and '
        'notifications when earlier branches hit an enclosing or saturating '
        'synchronizing ExitPoint (M1)', () async {
      // 1. Enclosing synchronizing ExitPoint: innerP::entry -> [j1 ->
      //    outerP::exit(outerAbort), b2]. Exiting innerP must not notify or
      //    run b2's action.
      final trace1 = <String>[];
      final obs1 = _Observer<String, String>();
      final bp1 = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {.outerAbort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'idle',
                  children: [
                    .composite(
                      id: 'idle',
                      on: {'go': .to(target: 'innerP', entry: .warm)},
                    ),
                    .parallel(
                      id: 'innerP',
                      entryPoints: {
                        .warm: .any([
                          .to(
                            target: 'j1',
                            action: (_, _) => trace1.add('act(b1)'),
                          ),
                          .to(
                            target: 'b2',
                            action: (_, _) => trace1.add('act(b2)'),
                          ),
                        ]),
                      },
                      children: [
                        .composite(
                          id: 'ir1',
                          initial: 'a1',
                          children: [
                            .composite(id: 'a1'),
                            .junction(
                              id: 'j1',
                              transitions: [
                                .to(
                                  exit: .outerAbort,
                                  action: (_, _) => trace1.add('act(j1)'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        .composite(
                          id: 'ir2',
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
                .composite(
                  id: 'outerR2',
                  initial: 'or2a',
                  children: [
                    .composite(
                      id: 'or2a',
                      on: {'parkR2': .to(exit: .outerAbort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m1, e1) = bp1.compile(observer: obs1);
      expect(e1, isEmpty);
      m1!.start();
      obs1.transitions.clear();
      expect(await m1.handle('go'), isTrue);
      expect(trace1, ['act(b1)', 'act(j1)']);
      expect(obs1.transitions.any((t) => t.contains('b2')), isFalse);
      expect(m1.getState('innerP')!.isActive, isFalse);

      // 2. Cumulative saturation on parallel's own synchronizing ExitPoint:
      //    3-region p::entry -> [j1 -> p::exit(abort), j2 -> p::exit(abort),
      //    c2]. r1 + r2 saturate abort and exit p, so c2 must not notify or
      //    run act(b3).
      final trace2 = <String>[];
      final obs2 = _Observer<String, String>();
      final bp2 = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
                .warm: .any([
                  .to(target: 'j1', action: (_, _) => trace2.add('act(b1)')),
                  .to(target: 'j2', action: (_, _) => trace2.add('act(b2)')),
                  .to(target: 'c2', action: (_, _) => trace2.add('act(b3)')),
                ]),
              },
              exitPoints: {
                .abort: .to(
                  target: 'done',
                  action: (_, _) => trace2.add('act(out)'),
                ),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .junction(
                      id: 'j1',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(id: 'b1'),
                    .junction(
                      id: 'j2',
                      transitions: [.to(exit: .abort)],
                    ),
                  ],
                ),
                .composite(
                  id: 'r3',
                  initial: 'c1',
                  children: [
                    .composite(id: 'c1'),
                    .composite(id: 'c2'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m2, e2) = bp2.compile(observer: obs2);
      expect(e2, isEmpty);
      m2!.start();
      obs2.transitions.clear();
      expect(await m2.handle('go'), isTrue);
      expect(m2.getState('done')!.isActive, isTrue);
      expect(trace2, ['act(b1)', 'act(b2)', 'act(out)']);
      expect(obs2.transitions.any((t) => t.contains('c2')), isFalse);
    });
  });
}

Future<void> _assertSerializerRoundTrip<Ent extends Enum, Ext extends Enum>(
  PortMachineBlueprint<String, String, Ent, Ext> bp,
  Machine<String, String> source,
  List<String> expectedActive,
) async {
  final encoded = await source.serializer.encode(source);
  final (restored, errors) = bp.compile();
  expect(errors, isEmpty);
  await restored!.serializer.decode(
    restored,
    encoded,
    stateFactory: (v) => '$v',
    eventFactory: (v) => '$v',
    dataFactory: (v) => v,
  );
  for (final id in expectedActive) {
    expect(restored.getState(id)!.isActive, isTrue);
  }
}
