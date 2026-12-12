import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart' show State;
import 'package:test/test.dart';

enum _FinalEvents { next, stop, leave, resumeShallow, resumeDeep }

enum _FinalStates { root, s1, f1, s2 }

enum _ComplexFinalStates { root, s1, s11, s111, s112, s12, s1final, s2 }

enum _ParallelCompletionEvents { toF1, toF2, toF3, toF4 }

enum _ParallelCompletionStates {
  root,
  p,
  r1,
  r1s1,
  r1f1,
  r2,
  r2s1,
  r2f1,
  next,
  p2,
  r3,
  r3s1,
  r3f1,
  r4,
  r4s1,
  r4f1,
}

final class _RecordingObserver<S, E> extends MachineObserver<S, E> {
  final List<String> events = [];

  @override
  void onStateEnter(HsmState<S, E> state) {
    events.add('enter:${state.id}');
  }

  @override
  void onStateExit(HsmState<S, E> state) {
    events.add('exit:${state.id}');
  }

  @override
  void onTransition(
    HsmState<S, E> source,
    HsmState<S, E> target,
    E? event,
    Object? data,
    TransitionKind kind,
  ) {
    events.add('transition:${source.id}->${target.id}:${kind.name}');
  }

  @override
  void onInternalTransition(HsmState<S, E> state, E? event, Object? data) {
    events.add('internal:${state.id}');
  }
}

void main() {
  group('FinalState Semantics', () {
    test(
      'FinalState entry triggers CompletionHandler in Composite State',
      () async {
        final machineDef = MachineBlueprint<_FinalStates, _FinalEvents>(
          root: .composite(
            id: _FinalStates.root,
            initial: _FinalStates.s1,
            completion: [.to(target: _FinalStates.s2)],
            children: [
              .composite(
                id: _FinalStates.s1,
                on: {_FinalEvents.stop: .to(target: _FinalStates.f1)},
              ),
              .finish(id: _FinalStates.f1),
              .composite(id: _FinalStates.s2),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState(_FinalStates.s1)!.isActive, isTrue);

        await machine.handle(_FinalEvents.stop);

        // Should automatically move to s2
        expect(machine.getState(_FinalStates.s2)!.isActive, isTrue);
      },
    );

    test(
      'CompletionHandler guard blocks transition and halts root per Final 001',
      () async {
        final machineDef = MachineBlueprint<_FinalStates, _FinalEvents>(
          root: .composite(
            id: _FinalStates.root,
            initial: _FinalStates.s1,
            completion: [.to(target: _FinalStates.s2, guard: () => false)],
            children: [
              .composite(
                id: _FinalStates.s1,
                on: {_FinalEvents.stop: .to(target: _FinalStates.f1)},
              ),
              .finish(id: _FinalStates.f1),
              .composite(id: _FinalStates.s2),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle(_FinalEvents.stop);

        // Guard blocked root's completion transition, so reaching root's
        // FinalState halts the machine per PSSM Final 001.
        expect(machine.isRunning, isFalse);
        expect(machine.getState(_FinalStates.s2)!.isActive, isFalse);
      },
    );

    test(
      'CompletionHandler guard blocks transition on non-root composite',
      () async {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 's1',
                completion: [.to(target: 's2', guard: () => false)],
                children: [
                  .composite(
                    id: 's1',
                    on: {'stop': .to(target: 'f1')},
                  ),
                  .finish(id: 'f1'),
                ],
              ),
              .composite(id: 's2'),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('stop');

        // Non-root composite stays active in f1 because its completion guard failed.
        expect(machine.isRunning, isTrue);
        expect(machine.getState('f1')!.isActive, isTrue);
        expect(machine.getState('s2')!.isActive, isFalse);
      },
    );

    test('Entering FinalState clears parent and descendant history', () async {
      final machineDef = MachineBlueprint<_ComplexFinalStates, _FinalEvents>(
        root: .composite(
          id: .root,
          initial: .s1,
          children: [
            .composite(
              id: .s1,
              initial: .s11,
              completion: [.to(target: .s2)],
              on: {.leave: .to(target: .s2)},
              children: [
                .composite(
                  id: .s11,
                  initial: .s111,
                  children: [
                    .composite(
                      id: .s111,
                      on: {.next: .to(target: .s112)},
                    ),
                    .composite(
                      id: .s112,
                      on: {
                        .next: .to(target: .s12),
                        .stop: .to(target: .s1final),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: .s12,
                  on: {.stop: .to(target: .s1final)},
                ),
                .finish(id: .s1final),
              ],
            ),
            .composite(
              id: .s2,
              on: {
                .resumeShallow: .to(target: .s1, history: .shallow),
                .resumeDeep: .to(target: .s1, history: .deep),
              },
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      // Advance to s112, leave s1, and verify deep history restores s112.
      await machine.handle(.next);
      expect(machine.getState(.s112)!.isActive, isTrue);

      await machine.handle(.leave);
      expect(machine.getState(.s2)!.isActive, isTrue);

      await machine.handle(.resumeDeep);
      expect(machine.getState(.s112)!.isActive, isTrue);

      // Enter FinalState; completion moves to s2 and clears s1 + s11 history.
      await machine.handle(.stop);
      expect(machine.getState(.s2)!.isActive, isTrue);

      // Deep history now falls back to s1 -> s11 -> s111.
      await machine.handle(.resumeDeep);
      expect(
        machine.stateString,
        equals(
          'State(_ComplexFinalStates.root)/State(_ComplexFinalStates.s1)/'
          'State(_ComplexFinalStates.s11)/State(_ComplexFinalStates.s111)',
        ),
      );

      // Visit s12, enter FinalState, and confirm shallow history also resets.
      await machine.handle(.next);
      await machine.handle(.next);
      expect(machine.getState(.s12)!.isActive, isTrue);

      await machine.handle(.stop);
      expect(machine.getState(.s2)!.isActive, isTrue);

      await machine.handle(.resumeShallow);
      expect(
        machine.stateString,
        equals(
          'State(_ComplexFinalStates.root)/State(_ComplexFinalStates.s1)/'
          'State(_ComplexFinalStates.s11)/State(_ComplexFinalStates.s111)',
        ),
      );
    });
  });

  group('ParallelState Completion', () {
    test('ParallelState completes only when all regions are final', () async {
      final machineDef =
          MachineBlueprint<
            _ParallelCompletionStates,
            _ParallelCompletionEvents
          >(
            root: .composite(
              id: _ParallelCompletionStates.root,
              initial: _ParallelCompletionStates.p,
              children: [
                .parallel(
                  id: _ParallelCompletionStates.p,
                  completion: [.to(target: _ParallelCompletionStates.next)],
                  children: [
                    .composite(
                      id: _ParallelCompletionStates.r1,
                      initial: _ParallelCompletionStates.r1s1,
                      children: [
                        .composite(
                          id: _ParallelCompletionStates.r1s1,
                          on: {
                            _ParallelCompletionEvents.toF1: .to(
                              target: _ParallelCompletionStates.r1f1,
                            ),
                          },
                        ),
                        .finish(id: _ParallelCompletionStates.r1f1),
                      ],
                    ),
                    .composite(
                      id: _ParallelCompletionStates.r2,
                      initial: _ParallelCompletionStates.r2s1,
                      children: [
                        .composite(
                          id: _ParallelCompletionStates.r2s1,
                          on: {
                            _ParallelCompletionEvents.toF2: .to(
                              target: _ParallelCompletionStates.r2f1,
                            ),
                          },
                        ),
                        .finish(id: _ParallelCompletionStates.r2f1),
                      ],
                    ),
                  ],
                ),
                .composite(id: _ParallelCompletionStates.next),
              ],
            ),
          );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      // Initial state: p is active, r1s1 and r2s1 are active.
      expect(
        machine.stateString,
        contains('ParallelState(_ParallelCompletionStates.p)'),
      );
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r1s1)'),
      );
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r2s1)'),
      );

      // Move R1 to final
      await machine.handle(_ParallelCompletionEvents.toF1);
      expect(
        machine.stateString,
        contains('FinalState(_ParallelCompletionStates.r1f1)'),
      );
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r2s1)'),
      );
      expect(
        machine.stateString,
        contains('ParallelState(_ParallelCompletionStates.p)'),
      );

      // Move R2 to final
      await machine.handle(_ParallelCompletionEvents.toF2);

      // Now both are final. p should complete and transition to next.
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.next)'),
      );
    });

    test('Nested ParallelStates complete correctly', () async {
      final machineDef =
          MachineBlueprint<
            _ParallelCompletionStates,
            _ParallelCompletionEvents
          >(
            root: .composite(
              id: _ParallelCompletionStates.root,
              initial: _ParallelCompletionStates.p,
              children: [
                .parallel(
                  id: _ParallelCompletionStates.p,
                  completion: [.to(target: _ParallelCompletionStates.next)],
                  children: [
                    .composite(
                      id: _ParallelCompletionStates.r1,
                      initial: _ParallelCompletionStates.r1s1,
                      children: [
                        .composite(
                          id: _ParallelCompletionStates.r1s1,
                          on: {
                            _ParallelCompletionEvents.toF1: .to(
                              target: _ParallelCompletionStates.r1f1,
                            ),
                          },
                        ),
                        .finish(id: _ParallelCompletionStates.r1f1),
                      ],
                    ),
                    .parallel(
                      id: _ParallelCompletionStates.p2,
                      children: [
                        .composite(
                          id: _ParallelCompletionStates.r3,
                          initial: _ParallelCompletionStates.r3s1,
                          children: [
                            .composite(
                              id: _ParallelCompletionStates.r3s1,
                              on: {
                                _ParallelCompletionEvents.toF3: .to(
                                  target: _ParallelCompletionStates.r3f1,
                                ),
                              },
                            ),
                            .finish(id: _ParallelCompletionStates.r3f1),
                          ],
                        ),
                        .composite(
                          id: _ParallelCompletionStates.r4,
                          initial: _ParallelCompletionStates.r4s1,
                          children: [
                            .composite(
                              id: _ParallelCompletionStates.r4s1,
                              on: {
                                _ParallelCompletionEvents.toF4: .to(
                                  target: _ParallelCompletionStates.r4f1,
                                ),
                              },
                            ),
                            .finish(id: _ParallelCompletionStates.r4f1),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(id: _ParallelCompletionStates.next),
              ],
            ),
          );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      // All active
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r1s1)'),
      );
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r3s1)'),
      );
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.r4s1)'),
      );

      // 1. Move R1 to final. P1 not complete.
      await machine.handle(_ParallelCompletionEvents.toF1);
      expect(
        machine.stateString,
        contains('FinalState(_ParallelCompletionStates.r1f1)'),
      );
      expect(
        machine.stateString,
        contains('ParallelState(_ParallelCompletionStates.p)'),
      );

      // 2. Move R3 to final. P2 not complete, P1 not complete.
      await machine.handle(_ParallelCompletionEvents.toF3);
      expect(
        machine.stateString,
        contains('FinalState(_ParallelCompletionStates.r3f1)'),
      );
      expect(
        machine.stateString,
        contains('ParallelState(_ParallelCompletionStates.p2)'),
      );
      expect(
        machine.stateString,
        contains('ParallelState(_ParallelCompletionStates.p)'),
      );

      // 3. Move R4 to final. P2 completes! P1 completes!
      await machine.handle(_ParallelCompletionEvents.toF4);

      // Transition to next should have happened
      expect(
        machine.stateString,
        contains('State(_ParallelCompletionStates.next)'),
      );
    });
  });

  group('Completion action ordering and observer events', () {
    test(
      'targeting completion runs action after exit and before entry without onInternalTransition',
      () async {
        final callbacks = <String>[];
        final observer = _RecordingObserver<String, String>();

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                initial: 's1_work',
                exit: () => callbacks.add('exit:s1'),
                completion: [
                  .to(target: 's2', action: () => callbacks.add('action:comp')),
                ],
                children: [
                  .composite(
                    id: 's1_work',
                    on: {'finish': .to(target: 's1_final')},
                  ),
                  .finish(id: 's1_final'),
                ],
              ),
              .composite(id: 's2', entry: () => callbacks.add('enter:s2')),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        callbacks.clear();
        observer.events.clear();

        await machine.handle('finish');

        expect(machine.getState('s2')!.isActive, isTrue);
        expect(callbacks, ['exit:s1', 'action:comp', 'enter:s2']);
        expect(observer.events, isNot(contains('internal:s1')));
        expect(observer.events, contains('transition:s1->s2:external'));
      },
    );

    test(
      'internal completion handler runs action and notifies onInternalTransition',
      () async {
        final callbacks = <String>[];
        final observer = _RecordingObserver<String, String>();

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 's1',
            children: [
              .composite(
                id: 's1',
                initial: 's1_work',
                exit: () => callbacks.add('exit:s1'),
                completion: [
                  .to(action: () => callbacks.add('action:internal')),
                ],
                children: [
                  .composite(
                    id: 's1_work',
                    on: {'finish': .to(target: 's1_final')},
                  ),
                  .finish(id: 's1_final'),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);
        machine!.start();

        callbacks.clear();
        observer.events.clear();

        await machine.handle('finish');

        expect(machine.getState('s1')!.isActive, isTrue);
        expect(machine.getState('s1_final')!.isActive, isTrue);
        expect(callbacks, ['action:internal']);
        expect(observer.events, contains('internal:s1'));
      },
    );
  });

  group('Local LCA for completion and choice transitions', () {
    test(
      'local completion transition parent -> child does not exit parent',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 'work',
                entry: () => log.add('enter:parent'),
                exit: () => log.add('exit:parent'),
                completion: [
                  .to(
                    target: 'after',
                    kind: .local,
                    action: () => log.add('action:comp'),
                  ),
                ],
                children: [
                  .composite(
                    id: 'work',
                    on: {'done': .to(target: 'parent_final')},
                  ),
                  .finish(id: 'parent_final'),
                  .composite(id: 'after', entry: () => log.add('enter:after')),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('done');

        expect(machine.getState('parent')!.isActive, isTrue);
        expect(machine.getState('after')!.isActive, isTrue);
        expect(log, ['action:comp', 'enter:after']);
      },
    );

    test(
      'external completion transition parent -> child exits and re-enters parent',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 'work',
                entry: () => log.add('enter:parent'),
                exit: () => log.add('exit:parent'),
                completion: [
                  .to(
                    target: 'after',
                    kind: .external,
                    action: () => log.add('action:comp'),
                  ),
                ],
                children: [
                  .composite(
                    id: 'work',
                    on: {'done': .to(target: 'parent_final')},
                  ),
                  .finish(id: 'parent_final'),
                  .composite(id: 'after', entry: () => log.add('enter:after')),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('done');

        expect(machine.getState('parent')!.isActive, isTrue);
        expect(machine.getState('after')!.isActive, isTrue);
        expect(log, [
          'exit:parent',
          'action:comp',
          'enter:parent',
          'enter:after',
        ]);
      },
    );

    test(
      'local choice default transition choice -> parent completes parent without re-entering initial',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 's1',
                entry: () => log.add('enter:parent'),
                exit: () => log.add('exit:parent'),
                completion: [
                  .to(target: 'done', action: () => log.add('comp:parent')),
                ],
                children: [
                  .composite(
                    id: 's1',
                    entry: () => log.add('enter:s1'),
                    exit: () => log.add('exit:s1'),
                    on: {'decide': .to(target: 'c')},
                  ),
                  .composite(id: 's2'),
                  .choice(
                    id: 'c',
                    defaultTransition: .to(
                      target: 'parent',
                      kind: .local,
                      action: (_, _) => log.add('action:default'),
                    ),
                    transitions: [
                      .to(target: 's2', guard: (_, data) => data == 'to_s2'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => log.add('enter:done')),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('decide', 'fallback');

        expect(machine.getState('done')!.isActive, isTrue);
        expect(machine.getState('parent')!.isActive, isFalse);
        expect(machine.getState('s1')!.isActive, isFalse);
        expect(log, [
          'exit:s1',
          'action:default',
          'exit:parent',
          'comp:parent',
          'enter:done',
        ]);
      },
    );

    test(
      'local choice option transition choice -> parent completes parent without re-entering initial',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 's1',
                entry: () => log.add('enter:parent'),
                exit: () => log.add('exit:parent'),
                children: [
                  .composite(
                    id: 's1',
                    entry: () => log.add('enter:s1'),
                    exit: () => log.add('exit:s1'),
                    on: {'decide': .to(target: 'c')},
                  ),
                  .composite(id: 's2'),
                  .choice(
                    id: 'c',
                    defaultTransition: .to(target: 's2'),
                    transitions: [
                      .to(
                        target: 'parent',
                        kind: .local,
                        guard: (_, data) => data == 'loop',
                        action: (_, _) => log.add('action:option'),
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
        machine!.start();

        log.clear();
        await machine.handle('decide', 'loop');

        expect(machine.getState('parent')!.isActive, isTrue);
        expect(machine.getState('s1')!.isActive, isFalse);
        expect(log, ['exit:s1', 'action:option']);
      },
    );

    test(
      'external choice transition choice -> parent exits and re-enters parent',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'parent',
            children: [
              .composite(
                id: 'parent',
                initial: 's1',
                entry: () => log.add('enter:parent'),
                exit: () => log.add('exit:parent'),
                children: [
                  .composite(
                    id: 's1',
                    entry: () => log.add('enter:s1'),
                    exit: () => log.add('exit:s1'),
                    on: {'decide': .to(target: 'c')},
                  ),
                  .choice(
                    id: 'c',
                    defaultTransition: .to(
                      target: 'parent',
                      kind: .external,
                      action: (_, _) => log.add('action:default'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        log.clear();
        await machine.handle('decide');

        expect(machine.getState('parent')!.isActive, isTrue);
        expect(machine.getState('s1')!.isActive, isTrue);
        expect(log, [
          'exit:s1',
          'exit:parent',
          'action:default',
          'enter:parent',
          'enter:s1',
        ]);
      },
    );
  });

  group('Scoped completion to direct FinalState', () {
    Machine<String, String> buildParallelNestedComposite() {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              completion: [.to(target: 'done')],
              children: [
                .composite(
                  id: 'r1',
                  initial: 'sub',
                  children: [
                    .composite(
                      id: 'sub',
                      initial: 'sub_work',
                      on: {'finish_r1': .to(target: 'r1_final')},
                      children: [
                        .composite(
                          id: 'sub_work',
                          on: {'finish_sub': .to(target: 'sub_final')},
                        ),
                        .finish(id: 'sub_final'),
                      ],
                    ),
                    .finish(id: 'r1_final'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2_work',
                  children: [
                    .composite(
                      id: 'r2_work',
                      on: {'finish_r2': .to(target: 'r2_final')},
                    ),
                    .finish(id: 'r2_final'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();
      expect(errors, isEmpty);
      machine!.start();
      return machine;
    }

    test(
      'sub-composite reaching sub_final after r2_final does not complete parallel state',
      () async {
        final machine = buildParallelNestedComposite();

        await machine.handle('finish_r2');
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r2_final')!.isActive, isTrue);

        // sub enters its own FinalState, but r1 has NOT reached r1_final.
        await machine.handle('finish_sub');
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('sub_final')!.isActive, isTrue);
        expect(machine.getState('done')!.isActive, isFalse);

        // Only when r1 reaches r1_final should p complete.
        await machine.handle('finish_r1');
        expect(machine.getState('done')!.isActive, isTrue);
        expect(machine.getState('p')!.isActive, isFalse);
      },
    );

    test(
      'r2 reaching r2_final after sub_final does not complete parallel state',
      () async {
        final machine = buildParallelNestedComposite();

        await machine.handle('finish_sub');
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('sub_final')!.isActive, isTrue);

        await machine.handle('finish_r2');
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('r2_final')!.isActive, isTrue);
        expect(machine.getState('done')!.isActive, isFalse);

        await machine.handle('finish_r1');
        expect(machine.getState('done')!.isActive, isTrue);
        expect(machine.getState('p')!.isActive, isFalse);
      },
    );

    test(
      'sub-composite reaching sub_final does not complete enclosing composite state',
      () async {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'sub',
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'sub',
                    initial: 'sub_work',
                    on: {'finish_outer': .to(target: 'outer_final')},
                    children: [
                      .composite(
                        id: 'sub_work',
                        on: {'finish_sub': .to(target: 'sub_final')},
                      ),
                      .finish(id: 'sub_final'),
                    ],
                  ),
                  .finish(id: 'outer_final'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('finish_sub');
        expect(machine.getState('outer')!.isActive, isTrue);
        expect(machine.getState('sub_final')!.isActive, isTrue);
        expect(machine.getState('done')!.isActive, isFalse);

        await machine.handle('finish_outer');
        expect(machine.getState('done')!.isActive, isTrue);
        expect(machine.getState('outer')!.isActive, isFalse);
      },
    );

    test(
      'internal completion handler on parallel region still notifies enclosing ParallelState when finishing last',
      () async {
        final log = <String>[];
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                completion: [
                  .to(target: 'done', action: () => log.add('p:complete')),
                ],
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1_work',
                    completion: [
                      .to(action: () => log.add('r1:internal1')),
                      .to(action: () => log.add('r1:internal2')),
                    ],
                    children: [
                      .composite(
                        id: 'r1_work',
                        on: {'f1': .to(target: 'r1_final')},
                      ),
                      .finish(id: 'r1_final'),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'r2_work',
                    children: [
                      .composite(
                        id: 'r2_work',
                        on: {'f2': .to(target: 'r2_final')},
                      ),
                      .finish(id: 'r2_final'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        await machine.handle('f2');
        expect(machine.getState('p')!.isActive, isTrue);
        expect(machine.getState('done')!.isActive, isFalse);

        await machine.handle('f1');
        expect(log, ['r1:internal1', 'p:complete']);
        expect(machine.getState('p')!.isActive, isFalse);
        expect(machine.getState('done')!.isActive, isTrue);
      },
    );

    test(
      'FinalState never records itself in parent history and preserves untouched inner composite history',
      () async {
        HsmState<String, String>? historyDuringFinalEnter;
        late Machine<String, String> machine;

        final observer = _FinalEnterObserver(
          finalId: 'outer_final',
          onFinalEnter: () {
            final outer = machine.getState('outer') as State<String, String>;
            historyDuringFinalEnter = outer.history;
          },
        );

        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'inner',
                completion: [.to(target: 'outside')],
                children: [
                  .composite(
                    id: 'inner',
                    initial: 'inner_a',
                    children: [
                      .composite(
                        id: 'inner_a',
                        on: {'step': .to(target: 'inner_b')},
                      ),
                      .composite(
                        id: 'inner_b',
                        on: {'finish': .to(target: 'outer_final')},
                      ),
                    ],
                  ),
                  .finish(id: 'outer_final'),
                ],
              ),
              .composite(
                id: 'outside',
                on: {
                  'resume_outer': .to(target: 'outer', history: .shallow),
                  'resume_inner': .to(target: 'inner', history: .shallow),
                },
              ),
            ],
          ),
        );

        final (compiled, errors) = blueprint.compile(observer: observer);
        expect(errors, isEmpty);
        machine = compiled!;
        machine.start();

        await machine.handle('step');
        expect(machine.getState('inner_b')!.isActive, isTrue);

        await machine.handle('finish');
        expect(machine.getState('outside')!.isActive, isTrue);

        // During FinalState entry, outer.history must not have been overwritten
        // with outer_final.
        expect(historyDuringFinalEnter?.id, isNot('outer_final'));

        final outer = machine.getState('outer') as State<String, String>;
        final inner = machine.getState('inner') as State<String, String>;
        expect(outer.history, isNull);
        expect(inner.history?.id, 'inner_b');

        // Re-entering inner directly with shallow history restores inner_b!
        await machine.handle('resume_inner');
        expect(machine.getState('inner_b')!.isActive, isTrue);
      },
    );
  });

  group(
    'Pooled completion, simple-state auto-completion, and root halt (PSSM Final 001)',
    () {
      test(
        'simple leaf state auto-completes and respects completion guards',
        () async {
          var allowSecond = false;
          final log = <String>[];
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'a',
              children: [
                .composite(
                  id: 'a',
                  entry: () => log.add('enter:a'),
                  exit: () => log.add('exit:a'),
                  completion: [
                    .to(target: 'b', action: () => log.add('comp:a->b')),
                  ],
                ),
                .composite(
                  id: 'b',
                  entry: () => log.add('enter:b'),
                  completion: [
                    .to(
                      target: 'c',
                      guard: () => allowSecond,
                      action: () => log.add('comp:b->c'),
                    ),
                  ],
                  on: {'retry': .to(target: 'b', kind: .external)},
                ),
                .composite(id: 'c', entry: () => log.add('enter:c')),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(machine.getState('b')!.isActive, isTrue);
          expect(log, ['enter:a', 'exit:a', 'comp:a->b', 'enter:b']);

          // External self-transition re-triggers simple-state completion.
          allowSecond = true;
          await machine.handle('retry');
          expect(machine.getState('c')!.isActive, isTrue);
          expect(log, [
            'enter:a',
            'exit:a',
            'comp:a->b',
            'enter:b',
            'enter:b',
            'comp:b->c',
            'enter:c',
          ]);
        },
      );

      test(
        'leaf parallel regions do not spuriously complete enclosing ParallelState',
        () {
          var parallelCompleted = false;
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  completion: [
                    .to(target: 'done', action: () => parallelCompleted = true),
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

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(parallelCompleted, isFalse);
          expect(machine.isRunning, isTrue);
          expect(machine.getState('p')!.isActive, isTrue);
          expect(machine.getState('r1')!.isActive, isTrue);
          expect(machine.getState('r2')!.isActive, isTrue);
          expect(machine.getState('done')!.isActive, isFalse);
        },
      );

      test('simple leaf root does not spuriously halt on startup', () {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(id: 'root'),
        );
        final (machine, errors) = blueprint.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.isRunning, isTrue);
        expect(machine.root.isActive, isTrue);
      });

      test(
        'ParallelState root halts automatically without running root.onExit when all regions reach FinalState (Final 001)',
        () async {
          var rootExited = false;
          var observerStopped = false;
          final observer = _StoppedObserver(() => observerStopped = true);

          final blueprint = MachineBlueprint<String, String>(
            root: .parallel(
              id: 'root',
              exit: () => rootExited = true,
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1a',
                  children: [
                    .composite(
                      id: 'r1a',
                      on: {'f1': .to(target: 'r1f')},
                    ),
                    .finish(id: 'r1f'),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'f2': .to(target: 'r2f')},
                    ),
                    .finish(id: 'r2f'),
                  ],
                ),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile(observer: observer);
          expect(errors, isEmpty);
          machine!.start();

          await machine.handle('f1');
          expect(machine.isRunning, isTrue);
          expect(observerStopped, isFalse);

          await machine.handle('f2');
          expect(machine.isRunning, isFalse);
          expect(observerStopped, isTrue);
          expect(rootExited, isFalse);
        },
      );

      test(
        'ParallelState fires completion exactly once when both regions finish simultaneously',
        () async {
          var completionCount = 0;
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  completion: [
                    .to(target: 'done', action: () => completionCount++),
                  ],
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'r1a',
                      children: [
                        .composite(
                          id: 'r1a',
                          on: {'both': .to(target: 'r1f')},
                        ),
                        .finish(id: 'r1f'),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2a',
                      children: [
                        .composite(
                          id: 'r2a',
                          on: {'both': .to(target: 'r2f')},
                        ),
                        .finish(id: 'r2f'),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();

          await machine.handle('both');
          expect(completionCount, 1);
          expect(machine.getState('done')!.isActive, isTrue);
        },
      );

      test(
        'iterative completion queue drains deep 500-state chain without stack overflow',
        () {
          const count = 500;
          final blueprint = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 's0',
              children: [
                for (var i = 0; i < count; i++)
                  .composite(
                    id: 's$i',
                    completion: i + 1 < count
                        ? [.to(target: 's${i + 1}')]
                        : null,
                  ),
              ],
            ),
          );

          final (machine, errors) = blueprint.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(machine.getState('s${count - 1}')!.isActive, isTrue);
        },
      );

      test(
        'Serializer persists upward-local _regionCompleted across encode/decode',
        () async {
          final blueprint = MachineBlueprint<String, String>(
            name: 'UpwardLocalSerialize',
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  completion: [.to(target: 'done')],
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'r1a',
                      children: [
                        .composite(
                          id: 'r1a',
                          on: {'complete_r1': .to(target: 'p', kind: .local)},
                        ),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2a',
                      children: [
                        .composite(
                          id: 'r2a',
                          on: {'complete_r2': .to(target: 'r2f')},
                        ),
                        .finish(id: 'r2f'),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (m1, e1) = blueprint.compile();
          expect(e1, isEmpty);
          m1!.start();

          await m1.handle('complete_r1');
          expect(m1.getState('r1')!.isActive, isTrue);
          expect(m1.getState('r1a')!.isActive, isFalse);
          expect(m1.getState('r2a')!.isActive, isTrue);

          final snapshot = await m1.serializer.encode(m1);
          expect(snapshot, contains('"completed":true'));

          final (m2, e2) = blueprint.compile();
          expect(e2, isEmpty);
          await m2!.serializer.decode(
            m2,
            snapshot,
            stateFactory: (id) => id as String,
            eventFactory: (e) => e as String,
            dataFactory: (d) => d,
          );

          // Finishing r2 on the decoded machine completes p because r1's
          // Upward-local completion flag was restored.
          await m2.handle('complete_r2');
          expect(m2.getState('done')!.isActive, isTrue);
          expect(m2.getState('p')!.isActive, isFalse);
        },
      );

      test('reopening a completed region resets enclosing ParallelState '
          'completion dispatch flag for FinalState and upward local', () async {
        for (final useUpwardLocal in [false, true]) {
          var allowComplete = false;
          final bp = MachineBlueprint<String, String>(
            root: .composite(
              id: 'root',
              initial: 'p',
              children: [
                .parallel(
                  id: 'p',
                  completion: [.to(target: 'done', guard: () => allowComplete)],
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'r1_work',
                      on: {'reopen': .to(target: 'r1_work', kind: .local)},
                      children: [
                        .composite(
                          id: 'r1_work',
                          on: {
                            'finish1': useUpwardLocal
                                ? .to(target: 'r1', kind: .local)
                                : .to(target: 'r1_fin'),
                          },
                        ),
                        if (!useUpwardLocal) .finish(id: 'r1_fin'),
                      ],
                    ),
                    .composite(
                      id: 'r2',
                      initial: 'r2_work',
                      children: [
                        .composite(
                          id: 'r2_work',
                          on: {'finish2': .to(target: 'r2_fin')},
                        ),
                        .finish(id: 'r2_fin'),
                      ],
                    ),
                  ],
                ),
                .composite(id: 'done'),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();

          await machine.handle('finish1');
          await machine.handle('finish2');
          // Guard was false -> p stayed active with _completionDispatched.
          expect(machine.getState('p')!.isActive, isTrue);
          expect(machine.getState('done')!.isActive, isFalse);

          // Reopen r1 locally, flip guard true, and re-complete r1.
          await machine.handle('reopen');
          expect(machine.getState('r1_work')!.isActive, isTrue);
          allowComplete = true;
          await machine.handle('finish1');
          expect(machine.getState('done')!.isActive, isTrue);
          expect(machine.getState('p')!.isActive, isFalse);
        }
      });

      test('reopening a resting region of a nested ParallelState after a '
          'failed outer completion guard lets outer completion fire on '
          're-completion', () async {
        var allowOuter = false;
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outerP',
            children: [
              .parallel(
                id: 'outerP',
                completion: [.to(target: 'done', guard: () => allowOuter)],
                children: [
                  .parallel(
                    id: 'innerP',
                    on: {'reopen': .to(target: 'innerR1', kind: .local)},
                    children: [
                      .composite(
                        id: 'innerR1',
                        on: {
                          'complete_inner': .to(target: 'outerP', kind: .local),
                        },
                      ),
                      .composite(id: 'innerR2'),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'r2_work',
                    children: [
                      .composite(
                        id: 'r2_work',
                        on: {'finish_r2': .to(target: 'r2_fin')},
                      ),
                      .finish(id: 'r2_fin'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Complete innerP (upward-local to outerP) and outerR2 while guard is
        // false so outerP records completion dispatch without transitioning.
        await machine.handle('complete_inner');
        await machine.handle('finish_r2');
        expect(machine.getState('outerP')!.isActive, isTrue);
        expect(machine.getState('done')!.isActive, isFalse);

        // Reopen innerP locally to innerR1, flip guard true, and re-complete.
        await machine.handle('reopen');
        expect(machine.getState('innerR1')!.isActive, isTrue);
        expect(machine.getState('innerR2')!.isActive, isTrue);
        allowOuter = true;
        await machine.handle('complete_inner');
        expect(machine.getState('done')!.isActive, isTrue);
        expect(machine.getState('outerP')!.isActive, isFalse);
      });
    },
  );
}

final class _StoppedObserver extends MachineObserver<String, String> {
  final void Function() onStopped;
  _StoppedObserver(this.onStopped);

  @override
  void onMachineStopped(Machine<String, String> machine) => onStopped();
}

final class _FinalEnterObserver extends MachineObserver<String, String> {
  final String finalId;
  final void Function() onFinalEnter;

  _FinalEnterObserver({required this.finalId, required this.onFinalEnter});

  @override
  void onStateEnter(HsmState<String, String> state) {
    if (state.id == finalId) {
      onFinalEnter();
    }
  }
}
