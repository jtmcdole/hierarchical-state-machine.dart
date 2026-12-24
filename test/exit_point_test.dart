import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart'
    show ExitPointState, State;
import 'package:test/test.dart';

enum _Ent { warm }

enum _Ext { abort, reset }

final class _Observer<S, E> extends MachineObserver<S, E> {
  final List<String> transitions = [];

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
}

void main() {
  group('ExitPoint action interleaving, static guards, and self-loops', () {
    test(
      'runs [exit(Sub), action(in), exit(Composite), action(out), '
      'entry(Outer)] and exposes ExitPointState metadata (PSSM Exiting 004)',
      () async {
        final trace = <String>[];
        final observer = _Observer<String, String>();

        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'running',
            children: [
              .composite(
                id: 'running',
                initial: 'ready',
                exit: () => trace.add('exit(Composite)'),
                exitPoints: {
                  .abort: .to(
                    target: 'error',
                    action: (_, _) => trace.add('action(out)'),
                  ),
                },
                children: [
                  .composite(
                    id: 'ready',
                    exit: () => trace.add('exit(Sub)'),
                    on: {
                      'fault': .to(
                        exit: .abort,
                        action: (_, _) => trace.add('action(in)'),
                      ),
                    },
                  ),
                ],
              ),
              .composite(id: 'error', entry: () => trace.add('entry(Outer)')),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);

        final ready = machine!.getState('ready')! as State<String, String>;
        final exitState = ready.handlers['fault']!.single.target!;
        expect(exitState, isA<ExitPointState<String, String>>());
        expect(exitState.type, StateType.exitPoint);
        expect(exitState.debugLabel, 'running::exit(abort)');

        machine.start();
        expect(await machine.handle('fault'), isTrue);
        expect(machine.getState('error')!.isActive, isTrue);
        expect(trace, [
          'exit(Sub)',
          'action(in)',
          'exit(Composite)',
          'action(out)',
          'entry(Outer)',
        ]);
        expect(
          observer.transitions,
          containsAllInOrder([
            'State(ready) -> running::exit(abort) (local)',
            'running::exit(abort) -> State(error) (external)',
          ]),
        );
      },
    );

    test('static guard lookahead on ExitPoint .any() blocks source exit when '
        'all outgoing guards return false (PSSM Exit 003)', () async {
      final trace = <String>[];
      var canRecover = false;
      var canAbort = false;

      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'running',
          children: [
            .composite(
              id: 'running',
              initial: 'ready',
              exit: () => trace.add('exit(running)'),
              exitPoints: {
                .abort: .any([
                  .to(
                    target: 'idle',
                    guard: (_, _) => canRecover,
                    action: (_, _) => trace.add('act(recover)'),
                  ),
                  .to(
                    target: 'error',
                    guard: (_, _) => canAbort,
                    action: (_, _) => trace.add('act(abort)'),
                  ),
                ]),
              },
              children: [
                .composite(
                  id: 'ready',
                  exit: () => trace.add('exit(ready)'),
                  on: {
                    'fault': .to(
                      exit: .abort,
                      action: (_, _) => trace.add('act(in)'),
                    ),
                  },
                ),
              ],
            ),
            .composite(id: 'idle'),
            .composite(id: 'error', entry: () => trace.add('entry(error)')),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(await machine.handle('fault'), isFalse);
      expect(machine.getState('ready')!.isActive, isTrue);
      expect(trace, isEmpty);

      canAbort = true;
      expect(await machine.handle('fault'), isTrue);
      expect(machine.getState('error')!.isActive, isTrue);
      expect(trace, [
        'exit(ready)',
        'act(in)',
        'exit(running)',
        'act(abort)',
        'entry(error)',
      ]);
    });

    test('ExitPoint self-loops and upward-local completion to strict composite '
        'ancestor follow UML external/local semantics', () async {
      final trace = <String>[];
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'comp',
              entry: () => trace.add('entry(outer)'),
              exit: () => trace.add('exit(outer)'),
              children: [
                .composite(
                  id: 'comp',
                  initial: 'sub',
                  entry: () => trace.add('entry(comp)'),
                  exit: () => trace.add('exit(comp)'),
                  entryPoints: {
                    .warm: .to(
                      target: 'alt',
                      action: (_, _) => trace.add('act(entryWarm)'),
                    ),
                  },
                  exitPoints: {
                    .reset: .to(target: 'comp'),
                    .abort: .to(
                      target: 'comp',
                      entry: .warm,
                      action: (_, _) => trace.add('act(exitAbort)'),
                    ),
                  },
                  children: [
                    .composite(
                      id: 'sub',
                      entry: () => trace.add('entry(sub)'),
                      exit: () => trace.add('exit(sub)'),
                      on: {
                        'loopSelf': .to(exit: .reset),
                        'loopEntry': .to(exit: .abort),
                      },
                    ),
                    .composite(id: 'alt', entry: () => trace.add('entry(alt)')),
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
      trace.clear();

      expect(await machine.handle('loopSelf'), isTrue);
      expect(trace, ['exit(sub)', 'exit(comp)', 'entry(comp)', 'entry(sub)']);

      trace.clear();
      expect(await machine.handle('loopEntry'), isTrue);
      expect(machine.getState('alt')!.isActive, isTrue);
      expect(trace, [
        'exit(sub)',
        'exit(comp)',
        'act(exitAbort)',
        'entry(comp)',
        'act(entryWarm)',
        'entry(alt)',
      ]);

      // Upward-local ExitPoint -> strict composite ancestor completes outer
      // without exiting outer.
      trace.clear();
      final localBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'inner',
              entry: () => trace.add('entry(outer)'),
              exit: () => trace.add('exit(outer)'),
              children: [
                .composite(
                  id: 'inner',
                  initial: 's1',
                  exit: () => trace.add('exit(inner)'),
                  exitPoints: {
                    .reset: .to(
                      target: 'outer',
                      kind: .local,
                      action: (_, _) => trace.add('act(reset)'),
                    ),
                  },
                  children: [
                    .composite(
                      id: 's1',
                      exit: () => trace.add('exit(s1)'),
                      on: {'reset': .to(exit: .reset)},
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (ml, el) = localBp.compile();
      expect(el, isEmpty);
      ml!.start();
      trace.clear();
      expect(await ml.handle('reset'), isTrue);
      expect(ml.getState('outer')!.isActive, isTrue);
      expect(ml.getState('inner')!.isActive, isFalse);
      expect(trace, ['exit(s1)', 'exit(inner)', 'act(reset)']);
    });

    test(
      'DefaultTransitionBlueprint, explicit owner:, EntryPoint -> ExitPoint, '
      'ExitPoint -> Junction, and start() initial border chain all compose',
      () async {
        final trace = <String>[];
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'outer',
            children: [
              .composite(
                id: 'outer',
                initial: 'inner',
                exit: () => trace.add('exit(outer)'),
                exitPoints: {
                  .abort: .to(
                    target: 'outerJ',
                    action: (_, _) => trace.add('act(outerExit)'),
                  ),
                },
                children: [
                  .composite(
                    id: 'inner',
                    initial: 's1',
                    entry: () => trace.add('entry(inner)'),
                    exit: () => trace.add('exit(inner)'),
                    entryPoints: {
                      .warm: .to(
                        exit: .abort,
                        action: (_, _) => trace.add('act(passThrough)'),
                      ),
                    },
                    exitPoints: {.abort: .to(target: 'fallback')},
                    children: [
                      .composite(
                        id: 's1',
                        on: {
                          'viaChoice': .to(target: 'ch'),
                          'viaJunction': .to(target: 'j'),
                        },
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
              .junction(
                id: 'outerJ',
                transitions: [
                  .to(
                    target: 'done',
                    action: (_, _) => trace.add('act(outerJ)'),
                  ),
                ],
              ),
              .composite(
                id: 'fallback',
                on: {'pass': .to(target: 'inner', entry: .warm)},
              ),
              .composite(id: 'done', entry: () => trace.add('entry(done)')),
            ],
          ),
        );

        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        await m1.handle('viaChoice');
        expect(m1.getState('fallback')!.isActive, isTrue);

        trace.clear();
        await m1.handle('pass');
        expect(m1.getState('fallback')!.isActive, isTrue);
        expect(trace, [
          'entry(inner)',
          'act(passThrough)',
          'exit(inner)',
          'exit(outer)',
        ]);

        final (m2, e2) = bp.compile();
        expect(e2, isEmpty);
        m2!.start();
        trace.clear();
        await m2.handle('viaJunction');
        expect(m2.getState('done')!.isActive, isTrue);
        expect(trace, [
          'exit(inner)',
          'exit(outer)',
          'act(outerExit)',
          'act(outerJ)',
          'entry(done)',
        ]);

        final initBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'ch',
            children: [
              .choice(
                id: 'ch',
                defaultTransition: .to(target: 'comp', entry: .warm),
              ),
              .composite(
                id: 'comp',
                entryPoints: {.warm: .to(exit: .abort)},
                exitPoints: {.abort: .to(target: 'done')},
                children: [.composite(id: 'sub')],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m3, e3) = initBp.compile();
        expect(e3, isEmpty);
        m3!.start();
        expect(m3.getState('done')!.isActive, isTrue);
      },
    );

    test(
      '1 incoming ExitPoint preempts all parallel regions; direct-region '
      'ExitPoint with target: enclosingParallel and kind: .local exits region',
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
                    target: 'err',
                    action: (_, _) => trace.add('act(out)'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    exit: () => trace.add('exit(r1)'),
                    exitPoints: {.reset: .to(target: 'p', kind: .local)},
                    children: [
                      .composite(
                        id: 'a1',
                        exit: () => trace.add('exit(a1)'),
                        on: {
                          'fault': .to(
                            exit: .abort,
                            action: (_, _) => trace.add('act(in)'),
                          ),
                          'resetRegion': .to(exit: .reset),
                        },
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    children: [
                      .composite(id: 'b1', exit: () => trace.add('exit(b1)')),
                    ],
                  ),
                ],
              ),
              .composite(id: 'err', entry: () => trace.add('entry(err)')),
            ],
          ),
        );

        final (m1, e1) = bp.compile();
        expect(e1, isEmpty);
        m1!.start();
        expect(await m1.handle('fault'), isTrue);
        expect(m1.getState('err')!.isActive, isTrue);
        expect(trace, [
          'exit(a1)',
          'act(in)',
          'exit(r1)',
          'exit(b1)',
          'exit(p)',
          'act(out)',
          'entry(err)',
        ]);

        trace.clear();
        final (m2, _) = bp.compile();
        m2!.start();
        expect(await m2.handle('resetRegion'), isTrue);
        expect(trace, contains('exit(r1)'));
      },
    );

    test('ExitPoint or external Junction targeting an ancestor EntryPoint exits '
        'and re-enters the ancestor cleanly on composite and parallel owners '
        '(H3)', () async {
      // 1. Composite inner::exit -> outer::entry and inner -> outerJ -> outer::entry.
      final trace = <String>[];
      final compBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'inner',
              entry: () => trace.add('entry(outer)'),
              exit: () => trace.add('exit(outer)'),
              entryPoints: {
                .warm: .to(
                  target: 'alt',
                  action: (_, _) => trace.add('act(outerEntry)'),
                ),
              },
              children: [
                .composite(
                  id: 'inner',
                  initial: 's1',
                  exit: () => trace.add('exit(inner)'),
                  exitPoints: {
                    .abort: .to(
                      target: 'outer',
                      entry: .warm,
                      action: (_, _) => trace.add('act(innerExit)'),
                    ),
                  },
                  children: [
                    .composite(
                      id: 's1',
                      exit: () => trace.add('exit(s1)'),
                      on: {
                        'viaExit': .to(exit: .abort),
                        'viaOuterJ': .to(target: 'outerJ'),
                      },
                    ),
                  ],
                ),
                .composite(id: 'alt', entry: () => trace.add('entry(alt)')),
              ],
            ),
            .junction(
              id: 'outerJ',
              transitions: [.to(target: 'outer', entry: .warm)],
            ),
          ],
        ),
      );
      final (m1, e1) = compBp.compile();
      expect(e1, isEmpty);
      m1!.start();
      trace.clear();
      expect(await m1.handle('viaExit'), isTrue);
      expect(m1.getState('alt')!.isActive, isTrue);
      expect(trace, [
        'exit(s1)',
        'exit(inner)',
        'exit(outer)',
        'act(innerExit)',
        'entry(outer)',
        'act(outerEntry)',
        'entry(alt)',
      ]);

      final (m2, _) = compBp.compile();
      m2!.start();
      trace.clear();
      expect(await m2.handle('viaOuterJ'), isTrue);
      expect(m2.getState('alt')!.isActive, isTrue);
      expect(trace, [
        'exit(s1)',
        'exit(inner)',
        'exit(outer)',
        'entry(outer)',
        'act(outerEntry)',
        'entry(alt)',
      ]);

      // 2. Parallel direct-region ExitPoint -> enclosing Parallel EntryPoint
      //    compiles without false cross-region error and exits/re-enters outerP.
      final parTrace = <String>[];
      final parBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              entry: () => parTrace.add('entry(outerP)'),
              exit: () => parTrace.add('exit(outerP)'),
              entryPoints: {
                .warm: .any([.to(target: 'a2'), .to(target: 'b2')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  exitPoints: {.abort: .to(target: 'outerP', entry: .warm)},
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'go': .to(exit: .abort)},
                    ),
                    .composite(id: 'a2'),
                  ],
                ),
                .composite(
                  id: 'r2',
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
      final (m3, e3) = parBp.compile();
      expect(e3, isEmpty);
      m3!.start();
      parTrace.clear();
      expect(await m3.handle('go'), isTrue);
      expect(m3.getState('a2')!.isActive, isTrue);
      expect(m3.getState('b2')!.isActive, isTrue);
      expect(parTrace, ['exit(outerP)', 'entry(outerP)']);
    });

    test('upward-local ExitPoint -> ancestor skips ancestor initial junction '
        'lookahead (H6 / PSSM Transition 011-C)', () async {
      var allowInitialEntry = true;
      var guardEvaluations = 0;

      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'j',
              completion: [.to(target: 'done')],
              children: [
                .junction(
                  id: 'j',
                  transitions: [
                    .to(
                      target: 'inner',
                      guard: (_, _) {
                        guardEvaluations++;
                        return allowInitialEntry;
                      },
                    ),
                  ],
                ),
                .composite(
                  id: 'inner',
                  initial: 's1',
                  exitPoints: {.abort: .to(target: 'outer', kind: .local)},
                  children: [
                    .composite(
                      id: 's1',
                      entry: () => allowInitialEntry = false,
                      on: {'reset': .to(exit: .abort)},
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
      expect(guardEvaluations, 1);

      expect(await m.handle('reset'), isTrue);
      expect(guardEvaluations, 1);
      expect(m.getState('done')!.isActive, isTrue);
    });

    test(
      'EntryPoint -> ExitPoint pass-through and chained ExitPoint -> ExitPoint '
      'emit exact single-segment observer traces with .external on chained '
      'exits (M1 & M2)',
      () async {
        final observer = _Observer<String, String>();
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'outer', entry: .warm)},
              ),
              .composite(
                id: 'outer',
                entryPoints: {.warm: .to(target: 'inner', entry: .warm)},
                exitPoints: {.reset: .to(target: 'done')},
                children: [
                  .composite(
                    id: 'inner',
                    entryPoints: {.warm: .to(exit: .abort)},
                    exitPoints: {.abort: .to(exit: .reset)},
                    children: [.composite(id: 's1')],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (m, e) = bp.compile(observer: observer);
        expect(e, isEmpty);
        m!.start();
        observer.transitions.clear();

        expect(await m.handle('go'), isTrue);
        expect(observer.transitions, [
          'State(idle) -> outer::entry(warm) (external)',
          'outer::entry(warm) -> inner::entry(warm) (local)',
          'inner::entry(warm) -> inner::exit(abort) (local)',
          'inner::exit(abort) -> outer::exit(reset) (external)',
          'outer::exit(reset) -> State(done) (external)',
        ]);
      },
    );

    test(
      'owner --(.local)--> interior Junction -> owner::exit works cleanly for '
      'both Composite and ParallelState without RangeError (C1, H1)',
      () async {
        final compTrace = <String>[];
        final compBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                exit: () => compTrace.add('exit(comp)'),
                exitPoints: {
                  .abort: .to(
                    target: 'done',
                    action: (_, _) => compTrace.add('act(abort->done)'),
                  ),
                },
                on: {
                  'boom': .to(
                    target: 'j',
                    kind: .local,
                    action: (_, _) => compTrace.add('act(comp->j)'),
                  ),
                },
                children: [
                  .composite(id: 's1', exit: () => compTrace.add('exit(s1)')),
                  .junction(
                    id: 'j',
                    transitions: [
                      .to(
                        exit: .abort,
                        action: (_, _) => compTrace.add('act(j->abort)'),
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => compTrace.add('entry(done)')),
            ],
          ),
        );
        final (cm, ce) = compBp.compile();
        expect(ce, isEmpty);
        cm!.start();
        expect(await cm.handle('boom'), isTrue);
        expect(cm.getState('done')!.isActive, isTrue);
        expect(compTrace, [
          'act(comp->j)',
          'act(j->abort)',
          'exit(s1)',
          'exit(comp)',
          'act(abort->done)',
          'entry(done)',
        ]);

        // ParallelState owner --(.local)--> interior Junction -> p::exit.
        final parTrace = <String>[];
        final parBp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                exit: () => parTrace.add('exit(p)'),
                exitPoints: {
                  .abort: .to(
                    target: 'done',
                    action: (_, _) => parTrace.add('act(abort->done)'),
                  ),
                },
                on: {
                  'boom': .to(
                    target: 'j1',
                    kind: .local,
                    action: (_, _) => parTrace.add('act(p->j1)'),
                  ),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    exit: () => parTrace.add('exit(r1)'),
                    children: [
                      .composite(
                        id: 'a1',
                        exit: () => parTrace.add('exit(a1)'),
                      ),
                      .junction(
                        id: 'j1',
                        transitions: [
                          .to(
                            exit: .abort,
                            action: (_, _) => parTrace.add('act(j1->abort)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    exit: () => parTrace.add('exit(r2)'),
                    children: [
                      .composite(
                        id: 'b1',
                        exit: () => parTrace.add('exit(b1)'),
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => parTrace.add('entry(done)')),
            ],
          ),
        );
        final (pm, pe) = parBp.compile();
        expect(pe, isEmpty);
        pm!.start();
        expect(await pm.handle('boom'), isTrue);
        expect(pm.getState('done')!.isActive, isTrue);
        expect(parTrace, [
          'act(p->j1)',
          'act(j1->abort)',
          'exit(a1)',
          'exit(r1)',
          'exit(b1)',
          'exit(r2)',
          'exit(p)',
          'act(abort->done)',
          'entry(done)',
        ]);
      },
    );

    test(
      'multi-segment ExitPoint and concurrent ParallelState transitions replay '
      'deferred events in strict FIFO arrival order (M2)',
      () async {
        final replayed = <String>[];
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          root: .composite(
            id: 'root',
            initial: 'comp',
            children: [
              .composite(
                id: 'comp',
                initial: 's1',
                defer: {'e2'},
                exitPoints: {.abort: .to(target: 'done')},
                children: [
                  .composite(
                    id: 's1',
                    defer: {'e1'},
                    on: {'go': .to(exit: .abort)},
                  ),
                ],
              ),
              .composite(
                id: 'done',
                on: {
                  'e1': .to(action: (_, _) => replayed.add('e1')),
                  'e2': .to(action: (_, _) => replayed.add('e2')),
                },
              ),
            ],
          ),
        );
        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();
        await m.handle('e1');
        await m.handle('e2');
        await m.handle('go');
        await m.settled;
        expect(replayed, ['e1', 'e2']);

        // Concurrent orthogonal transitions releasing deferred events in one
        // RTC step also replay in arrival ID order.
        final parReplayed = <String>[];
        final parBp = MachineBlueprint<String, String>(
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
                        defer: {'e1'},
                        on: {'step': .to(target: 'a2')},
                      ),
                      .composite(
                        id: 'a2',
                        on: {
                          'e1': .to(action: (_, _) => parReplayed.add('e1')),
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
                        defer: {'e2'},
                        on: {'step': .to(target: 'b2')},
                      ),
                      .composite(
                        id: 'b2',
                        on: {
                          'e2': .to(action: (_, _) => parReplayed.add('e2')),
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
        final (pm, pe) = parBp.compile();
        expect(pe, isEmpty);
        pm!.start();
        await pm.handle('e1');
        await pm.handle('e2');
        await pm.handle('step');
        await pm.settled;
        expect(parReplayed, ['e1', 'e2']);
      },
    );

    test('ExitPoint -> Junction -> ExitPoint collapses static junction hop in '
        'observer notifications (M4)', () async {
      final observer = _Observer<String, String>();
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'inner',
              exitPoints: {.reset: .to(target: 'done')},
              children: [
                .composite(
                  id: 'inner',
                  initial: 's1',
                  exitPoints: {.abort: .to(target: 'jOuter')},
                  children: [
                    .composite(
                      id: 's1',
                      on: {'go': .to(exit: .abort)},
                    ),
                  ],
                ),
                .junction(
                  id: 'jOuter',
                  transitions: [.to(exit: .reset)],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m, e) = bp.compile(observer: observer);
      expect(e, isEmpty);
      m!.start();
      observer.transitions.clear();

      expect(await m.handle('go'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
      expect(observer.transitions, [
        'State(s1) -> inner::exit(abort) (local)',
        'inner::exit(abort) -> outer::exit(reset) (external)',
        'outer::exit(reset) -> State(done) (external)',
      ]);
    });

    test('ParallelState EntryPoint -> nested Junction -> p::exit collapses '
        'junction hop without entering intermediate composite (H3)', () async {
      final trace = <String>[];
      final observer = _Observer<String, String>();
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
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
              entry: () => trace.add('entry(p)'),
              exit: () => trace.add('exit(p)'),
              entryPoints: {
                .warm: .any([
                  .to(
                    target: 'jSub',
                    action: (_, _) => trace.add('act(warm->jSub)'),
                  ),
                ]),
              },
              exitPoints: {
                .abort: .to(
                  target: 'done',
                  action: (_, _) => trace.add('act(abort->done)'),
                ),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  entry: () => trace.add('entry(r1)'),
                  children: [
                    .composite(id: 'a1'),
                    .composite(
                      id: 'sub1',
                      entry: () => trace.add('entry(sub1)'),
                      exit: () => trace.add('exit(sub1)'),
                      children: [
                        .junction(
                          id: 'jSub',
                          transitions: [
                            .to(
                              exit: .abort,
                              action: (_, _) => trace.add('act(jSub->abort)'),
                            ),
                          ],
                        ),
                        .composite(id: 'leaf'),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  entry: () => trace.add('entry(r2)'),
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
            .composite(id: 'done', entry: () => trace.add('entry(done)')),
          ],
        ),
      );

      final (m, e) = bp.compile(observer: observer);
      expect(e, isEmpty);
      m!.start();
      trace.clear();
      observer.transitions.clear();

      expect(await m.handle('go'), isTrue);
      expect(m.getState('done')!.isActive, isTrue);
      expect(trace, [
        'entry(p)',
        'act(warm->jSub)',
        'act(jSub->abort)',
        'exit(p)',
        'act(abort->done)',
        'entry(done)',
      ]);
      expect(observer.transitions, [
        'State(idle) -> p::entry(warm) (external)',
        'p::entry(warm) -> p::exit(abort) (local)',
        'p::exit(abort) -> State(done) (external)',
      ]);
    });
  });
}
