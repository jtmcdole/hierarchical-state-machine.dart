import 'package:fake_async/fake_async.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart'
    show EntryPointState, State;
import 'package:test/test.dart';

enum _S {
  root,
  idle,
  running,
  ready,
  cachedInit,
  fullInit,
  error,
  outer,
  inner,
  leaf,
  regionA,
  a1,
  a2,
  regionB,
  b1,
  b2,
  regionC,
  c1,
  j,
  j1,
  j2,
  ch,
  fk,
  outerP,
  innerP,
  ia,
  ia1,
  ia2,
  ib,
  ib1,
  ib2,
}

enum _E { start, coldStart, go, resetInner, viaChoice, viaFork, viaHist }

enum _Ent { warm, cold, fast }

final class _TransitionRecorder<S, E> extends MachineObserver<S, E> {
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
  group('EntryPoint first-class ownership and PSSM action interleaving', () {
    test(
      'attaches EntryPointState to owner and runs [exit(Outer), action(in), '
      'entry(Composite), action(out), entry(Sub)] (PSSM Entering 009)',
      () async {
        final trace = <String>[];
        final observer = _TransitionRecorder<_S, _E>();

        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                exit: () => trace.add('exit(Outer)'),
                on: {
                  .start: .to(
                    target: .running,
                    kind: .external,
                    entry: .warm,
                    action: (_, _) => trace.add('action(in)'),
                  ),
                },
              ),
              .composite(
                id: .running,
                entry: () => trace.add('entry(Composite)'),
                entryPoints: {
                  .warm: .to(
                    target: .ready,
                    action: (_, _) => trace.add('action(out)'),
                  ),
                },
                children: [
                  .composite(id: .ready, entry: () => trace.add('entry(Sub)')),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile(observer: observer);
        expect(errors, isEmpty);

        final idle = machine!.getState(.idle)! as State<_S, _E>;
        final entryState = idle.handlers[_E.start]!.single.target!;
        expect(entryState, isA<EntryPointState<_S, _E>>());
        expect(entryState.type, StateType.entryPoint);
        expect(entryState.id, _S.running);
        expect(entryState.parent, same(machine.getState(.running)));
        expect(entryState.debugLabel, '_S.running::entry(warm)');

        machine.start();
        expect(await machine.handle(.start), isTrue);
        expect(machine.getState(.ready)!.isActive, isTrue);
        expect(trace, [
          'exit(Outer)',
          'action(in)',
          'entry(Composite)',
          'action(out)',
          'entry(Sub)',
        ]);
        expect(
          observer.transitions,
          containsAllInOrder([
            'State(_S.idle) -> _S.running::entry(warm) (external)',
            '_S.running::entry(warm) -> State(_S.ready) (local)',
          ]),
        );
      },
    );

    test(
      'defaultEntry() performs default entry on composite and parallel states '
      '(PSSM Entry 002-A & Entry 002-D)',
      () async {
        final trace = <String>[];
        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                on: {
                  .start: .to(
                    target: .running,
                    entry: .warm,
                    action: (_, _) => trace.add('act(inComp)'),
                  ),
                  .go: .to(
                    target: .outerP,
                    entry: .fast,
                    action: (_, _) => trace.add('act(inPar)'),
                  ),
                },
              ),
              .composite(
                id: .running,
                initial: .ready,
                entry: () => trace.add('entry(running)'),
                initialAction: () => trace.add('init(running)'),
                entryPoints: {.warm: .defaultEntry()},
                on: {.coldStart: .to(target: .idle)},
                children: [
                  .composite(
                    id: .ready,
                    entry: () => trace.add('entry(ready)'),
                  ),
                ],
              ),
              .parallel(
                id: .outerP,
                entry: () => trace.add('entry(outerP)'),
                entryPoints: {.fast: .defaultEntry()},
                children: [
                  .composite(
                    id: .regionA,
                    initial: .a1,
                    children: [
                      .composite(id: .a1, entry: () => trace.add('entry(a1)')),
                    ],
                  ),
                  .composite(
                    id: .regionB,
                    initial: .b1,
                    children: [
                      .composite(id: .b1, entry: () => trace.add('entry(b1)')),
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

        expect(await machine.handle(.start), isTrue);
        expect(machine.getState(.ready)!.isActive, isTrue);
        expect(trace, [
          'act(inComp)',
          'entry(running)',
          'init(running)',
          'entry(ready)',
        ]);

        trace.clear();
        await machine.handle(.coldStart);
        expect(await machine.handle(.go), isTrue);
        expect(machine.getState(.a1)!.isActive, isTrue);
        expect(machine.getState(.b1)!.isActive, isTrue);
        expect(trace, [
          'act(inPar)',
          'entry(outerP)',
          'entry(a1)',
          'entry(b1)',
        ]);
      },
    );
  });

  group(
    'EntryPoint static lookahead, Choice, Junction, and nested chaining',
    () {
      test(
        'composite EntryPoint .any() evaluates guards statically before '
        'source exit and bubbles when all guards fail (PSSM Entry 002-F)',
        () async {
          final trace = <String>[];
          var isCached = false;
          var allowFull = false;
          var bubbled = false;

          final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
            root: .composite(
              id: .root,
              initial: .idle,
              on: {.coldStart: .to(action: (_, _) => bubbled = true)},
              children: [
                .composite(
                  id: .idle,
                  exit: () => trace.add('exit(idle)'),
                  on: {
                    .coldStart: .to(
                      target: .running,
                      entry: .cold,
                      action: (_, _) {
                        isCached = true;
                        trace.add('action(in)');
                      },
                    ),
                  },
                ),
                .composite(
                  id: .running,
                  entry: () => trace.add('entry(running)'),
                  entryPoints: {
                    .cold: .any([
                      .to(
                        target: .cachedInit,
                        guard: (_, _) => isCached,
                        action: (_, _) => trace.add('action(cached)'),
                      ),
                      .to(
                        target: .fullInit,
                        guard: (_, _) => allowFull,
                        action: (_, _) => trace.add('action(full)'),
                      ),
                    ]),
                  },
                  children: [
                    .composite(id: .cachedInit),
                    .composite(
                      id: .fullInit,
                      entry: () => trace.add('entry(fullInit)'),
                    ),
                  ],
                ),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(await machine.handle(.coldStart), isTrue);
          expect(bubbled, isTrue);
          expect(machine.getState(.idle)!.isActive, isTrue);
          expect(isCached, isFalse);
          expect(trace, isEmpty);

          allowFull = true;
          bubbled = false;
          expect(await machine.handle(.coldStart), isTrue);
          expect(bubbled, isFalse);
          expect(machine.getState(.fullInit)!.isActive, isTrue);
          expect(trace, [
            'exit(idle)',
            'action(in)',
            'entry(running)',
            'action(full)',
            'entry(fullInit)',
          ]);
        },
      );

      test(
        'EntryPoint targeting internal Choice runs owner.entry before Choice '
        'guards, and internal Junction redirecting outside exits owner cleanly',
        () async {
          final trace = <String>[];
          var ownerEntered = false;
          var redirectOut = false;

          final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
            root: .composite(
              id: .root,
              initial: .idle,
              children: [
                .composite(
                  id: .idle,
                  exit: () => trace.add('exit(idle)'),
                  on: {
                    .viaChoice: .to(target: .running, entry: .warm),
                    .go: .to(
                      target: .running,
                      entry: .cold,
                      action: (_, _) => trace.add('act(in)'),
                    ),
                  },
                ),
                .composite(
                  id: .running,
                  entry: () {
                    ownerEntered = true;
                    trace.add('entry(running)');
                  },
                  exit: () => trace.add('exit(running)'),
                  entryPoints: {
                    .warm: .to(target: .ch),
                    .cold: .to(
                      target: .j,
                      action: (_, _) => trace.add('act(entryOut)'),
                    ),
                  },
                  children: [
                    .choice(
                      id: .ch,
                      defaultTransition: .to(target: .fullInit),
                      transitions: [
                        .to(
                          target: .ready,
                          guard: (_, _) {
                            trace.add('guard(ownerEntered=$ownerEntered)');
                            return ownerEntered;
                          },
                        ),
                      ],
                    ),
                    .junction(
                      id: .j,
                      defaultTransition: .to(target: .ready),
                      transitions: [
                        .to(
                          target: .error,
                          guard: (_, _) => redirectOut,
                          action: (_, _) => trace.add('act(jOut)'),
                        ),
                      ],
                    ),
                    .composite(
                      id: .ready,
                      on: {.start: .to(target: .idle)},
                    ),
                    .composite(id: .fullInit),
                  ],
                ),
                .composite(id: .error, entry: () => trace.add('entry(error)')),
              ],
            ),
          );

          final (machine, errors) = bp.compile();
          expect(errors, isEmpty);
          machine!.start();

          expect(await machine.handle(.viaChoice), isTrue);
          expect(machine.getState(.ready)!.isActive, isTrue);
          expect(trace, [
            'exit(idle)',
            'entry(running)',
            'guard(ownerEntered=true)',
          ]);

          trace.clear();
          await machine.handle(.start);
          trace.clear();
          redirectOut = true;
          expect(await machine.handle(.go), isTrue);
          expect(machine.getState(.running)!.isActive, isFalse);
          expect(machine.getState(.error)!.isActive, isTrue);
          expect(trace, [
            'exit(idle)',
            'act(in)',
            'entry(running)',
            'exit(running)',
            'act(entryOut)',
            'act(jOut)',
            'entry(error)',
          ]);
        },
      );

      test(
        'nested Outer.entry -> Inner.entry and shallowHistoryDefault -> '
        'EntryPoint interleave all entries and actions in strict order',
        () async {
          final trace = <String>[];
          final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
            root: .composite(
              id: .root,
              initial: .idle,
              children: [
                .composite(
                  id: .idle,
                  on: {
                    .start: .to(
                      target: .outer,
                      entry: .warm,
                      action: (_, _) => trace.add('act(in)'),
                    ),
                    .viaHist: .to(target: .outer, history: .shallow),
                  },
                ),
                .composite(
                  id: .outer,
                  initial: .ready,
                  entry: () => trace.add('entry(outer)'),
                  shallowHistoryDefault: .to(
                    target: .inner,
                    entry: .fast,
                    action: () => trace.add('act(histDef)'),
                  ),
                  entryPoints: {
                    .warm: .to(
                      target: .inner,
                      entry: .fast,
                      action: (_, _) => trace.add('act(outer->inner)'),
                    ),
                  },
                  children: [
                    .composite(id: .ready),
                    .composite(
                      id: .inner,
                      entry: () => trace.add('entry(inner)'),
                      entryPoints: {
                        .fast: .to(
                          target: .leaf,
                          action: (_, _) => trace.add('act(inner->leaf)'),
                        ),
                      },
                      children: [
                        .composite(
                          id: .leaf,
                          entry: () => trace.add('entry(leaf)'),
                          on: {.go: .to(target: .idle)},
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          );

          final (m1, e1) = bp.compile();
          expect(e1, isEmpty);
          m1!.start();
          await m1.handle(.viaHist);
          expect(m1.getState(.leaf)!.isActive, isTrue);
          expect(trace, [
            'entry(outer)',
            'act(histDef)',
            'entry(inner)',
            'act(inner->leaf)',
            'entry(leaf)',
          ]);

          trace.clear();
          await m1.handle(.go);
          await m1.handle(.start);
          expect(m1.getState(.leaf)!.isActive, isTrue);
          expect(trace, [
            'act(in)',
            'entry(outer)',
            'act(outer->inner)',
            'entry(inner)',
            'act(inner->leaf)',
            'entry(leaf)',
          ]);
        },
      );
    },
  );

  group('ParallelState EntryPoint fan-out, Fork, and nested parallels', () {
    test(
      'fans out across two regions while untargeted third region takes default '
      'initial and requires ALL branch guards true (PSSM Entry 002-E)',
      () async {
        final trace = <String>[];
        var allowB = false;

        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                exit: () => trace.add('exit(idle)'),
                on: {
                  .start: .to(
                    target: .running,
                    entry: .fast,
                    action: (_, _) => trace.add('act(in)'),
                  ),
                },
              ),
              .parallel(
                id: .running,
                entry: () => trace.add('entry(running)'),
                entryPoints: {
                  .fast: .any([
                    .to(
                      target: .j,
                      guard: (_, _) => true,
                      action: (_, _) => trace.add('act(toA)'),
                    ),
                    .to(
                      target: .b2,
                      guard: (_, _) => allowB,
                      action: (_, _) => trace.add('act(toB)'),
                    ),
                  ]),
                },
                children: [
                  .composite(
                    id: .regionA,
                    initial: .a1,
                    children: [
                      .composite(id: .a1),
                      .composite(id: .a2, entry: () => trace.add('entry(a2)')),
                      .junction(
                        id: .j,
                        transitions: [
                          .to(
                            target: .a2,
                            action: (_, _) => trace.add('act(j)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: .regionB,
                    initial: .b1,
                    children: [
                      .composite(id: .b1),
                      .composite(id: .b2, entry: () => trace.add('entry(b2)')),
                    ],
                  ),
                  .composite(
                    id: .regionC,
                    initial: .c1,
                    children: [
                      .composite(id: .c1, entry: () => trace.add('entry(c1)')),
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

        expect(await machine.handle(.start), isFalse);
        expect(machine.getState(.idle)!.isActive, isTrue);
        expect(trace, isEmpty);

        allowB = true;
        expect(await machine.handle(.start), isTrue);
        expect(machine.getState(.a2)!.isActive, isTrue);
        expect(machine.getState(.b2)!.isActive, isTrue);
        expect(machine.getState(.c1)!.isActive, isTrue);
        expect(trace, [
          'exit(idle)',
          'act(in)',
          'entry(running)',
          'act(toA)',
          'act(j)',
          'act(toB)',
          'entry(a2)',
          'entry(b2)',
          'entry(c1)',
        ]);
      },
    );

    test(
      'outer Fork and local re-entry work cleanly with direct-child '
      'ParallelState EntryPoint and Fork -> Junction -> EntryPoint',
      () async {
        final trace = <String>[];
        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                on: {.viaFork: .to(target: .fk)},
              ),
              .fork(
                id: .fk,
                transitions: [
                  .to(target: .innerP, entry: .fast),
                  .to(target: .j),
                ],
              ),
              .parallel(
                id: .outerP,
                on: {
                  .resetInner: .to(target: .innerP, entry: .fast, kind: .local),
                },
                children: [
                  .parallel(
                    id: .innerP,
                    entry: () => trace.add('entry(innerP)'),
                    entryPoints: {
                      .fast: .any([.to(target: .ia2), .to(target: .ib2)]),
                    },
                    children: [
                      .composite(
                        id: .ia,
                        initial: .ia1,
                        children: [
                          .composite(id: .ia1),
                          .composite(id: .ia2),
                        ],
                      ),
                      .composite(
                        id: .ib,
                        initial: .ib1,
                        children: [
                          .composite(id: .ib1),
                          .composite(id: .ib2),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: .regionB,
                    initial: .b1,
                    entry: () => trace.add('entry(regionB)'),
                    exit: () => trace.add('exit(regionB)'),
                    children: [
                      .junction(
                        id: .j,
                        transitions: [.to(target: .inner, entry: .warm)],
                      ),
                      .composite(id: .b1),
                      .composite(
                        id: .inner,
                        entry: () => trace.add('entry(inner)'),
                        entryPoints: {
                          .warm: .to(
                            target: .leaf,
                            action: (_, _) => trace.add('act(warm)'),
                          ),
                        },
                        children: [
                          .composite(
                            id: .leaf,
                            entry: () => trace.add('entry(leaf)'),
                          ),
                        ],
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

        expect(await machine.handle(.viaFork), isTrue);
        expect(machine.getState(.ia2)!.isActive, isTrue);
        expect(machine.getState(.ib2)!.isActive, isTrue);
        expect(machine.getState(.leaf)!.isActive, isTrue);
        expect(trace, [
          'entry(innerP)',
          'entry(regionB)',
          'entry(inner)',
          'act(warm)',
          'entry(leaf)',
        ]);

        // Local re-entry into innerP exits innerP without touching regionB.
        expect(await machine.handle(.resetInner), isTrue);
        expect(machine.getState(.ia1)!.isActive, isFalse);
        expect(machine.getState(.ia2)!.isActive, isTrue);
        expect(machine.getState(.ib2)!.isActive, isTrue);
        expect(machine.getState(.leaf)!.isActive, isTrue);
      },
    );

    test('after timer and Join can target EntryPoint', () {
      fakeAsync((async) {
        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                after: [
                  .to(
                    duration: const Duration(milliseconds: 25),
                    target: .running,
                    entry: .warm,
                  ),
                ],
              ),
              .composite(
                id: .running,
                entryPoints: {.warm: .to(target: .ready)},
                children: [.composite(id: .ready)],
              ),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();
        async.elapse(const Duration(milliseconds: 25));
        expect(machine.getState(.ready)!.isActive, isTrue);
      });
    });

    test('ParallelState external self-transition to own EntryPoint exits and '
        're-enters all regions, and start() via Fork enforces EntryPoint guards '
        'and nested parallel sibling lookahead (H1, H10, H16)', () async {
      // 1. H1: external self-transition on ParallelState to own EntryPoint.
      final trace = <String>[];
      final observer = _TransitionRecorder<_S, _E>();
      final selfBp = PortMachineBlueprint<_S, _E, _Ent, Never>(
        root: .composite(
          id: .root,
          initial: .outerP,
          children: [
            .parallel(
              id: .outerP,
              entry: () => trace.add('entry(p)'),
              exit: () => trace.add('exit(p)'),
              on: {.go: .to(target: .outerP, entry: .fast, kind: .external)},
              entryPoints: {
                .fast: .any([.to(target: .a2), .to(target: .b2)]),
              },
              children: [
                .composite(
                  id: .regionA,
                  initial: .a1,
                  children: [
                    .composite(id: .a1, exit: () => trace.add('exit(a1)')),
                    .composite(id: .a2, entry: () => trace.add('entry(a2)')),
                  ],
                ),
                .composite(
                  id: .regionB,
                  initial: .b1,
                  children: [
                    .composite(id: .b1, exit: () => trace.add('exit(b1)')),
                    .composite(id: .b2, entry: () => trace.add('entry(b2)')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (m1, e1) = selfBp.compile(observer: observer);
      expect(e1, isEmpty);
      m1!.start();
      trace.clear();
      observer.transitions.clear();
      expect(await m1.handle(.go), isTrue);
      expect(m1.getState(.a2)!.isActive, isTrue);
      expect(m1.getState(.b2)!.isActive, isTrue);
      expect(trace, [
        'exit(a1)',
        'exit(b1)',
        'exit(p)',
        'entry(p)',
        'entry(a2)',
        'entry(b2)',
      ]);
      expect(
        observer.transitions.first,
        'ParallelState(_S.outerP) -> _S.outerP::entry(fast) (external)',
      );

      // 2. H10: start() via initial Fork -> ParallelState EntryPoint enforces guards.
      var allowA = false;
      final forkStartBp = PortMachineBlueprint<_S, _E, _Ent, Never>(
        root: .composite(
          id: .root,
          initial: .fk,
          children: [
            .fork(
              id: .fk,
              transitions: [
                .to(target: .innerP, entry: .fast),
                .to(target: .b1),
              ],
            ),
            .parallel(
              id: .outerP,
              children: [
                .parallel(
                  id: .innerP,
                  entryPoints: {
                    .fast: .any([
                      .to(target: .ia2, guard: (_, _) => allowA),
                      .to(target: .ib2, guard: (_, _) => true),
                    ]),
                  },
                  children: [
                    .composite(
                      id: .ia,
                      initial: .ia1,
                      children: [
                        .composite(id: .ia1),
                        .composite(id: .ia2),
                      ],
                    ),
                    .composite(
                      id: .ib,
                      initial: .ib1,
                      children: [
                        .composite(id: .ib1),
                        .composite(id: .ib2),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: .regionB,
                  initial: .b1,
                  children: [.composite(id: .b1)],
                ),
              ],
            ),
          ],
        ),
      );
      final (m2, e2) = forkStartBp.compile();
      expect(e2, isEmpty);
      expect(m2!.start, throwsA(isA<StateError>()));
      expect(m2.getState(.ia2)!.isActive, isFalse);
      expect(m2.isRunning, isFalse);

      allowA = true;
      final (m3, _) = forkStartBp.compile();
      m3!.start();
      expect(m3.getState(.ia2)!.isActive, isTrue);
      expect(m3.getState(.ib2)!.isActive, isTrue);

      // 3. H16: Parallel EntryPoint targeting nested ParallelState substate
      //    checks untargeted nested sibling's initial Junction before exiting.
      var siblingOk = false;
      final nestedLookaheadBp = PortMachineBlueprint<_S, _E, _Ent, Never>(
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {.go: .to(target: .outerP, entry: .fast)},
            ),
            .parallel(
              id: .outerP,
              entryPoints: {
                .fast: .any([.to(target: .ia2)]),
              },
              children: [
                .parallel(
                  id: .innerP,
                  children: [
                    .composite(
                      id: .ia,
                      initial: .ia1,
                      children: [
                        .composite(id: .ia1),
                        .composite(id: .ia2),
                      ],
                    ),
                    .composite(
                      id: .ib,
                      initial: .j,
                      children: [
                        .junction(
                          id: .j,
                          transitions: [
                            .to(target: .ib1, guard: (_, _) => siblingOk),
                          ],
                        ),
                        .composite(id: .ib1),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: .regionB,
                  initial: .b1,
                  children: [.composite(id: .b1)],
                ),
              ],
            ),
          ],
        ),
      );
      final (m4, e4) = nestedLookaheadBp.compile();
      expect(e4, isEmpty);
      m4!.start();
      expect(await m4.handle(.go), isFalse);
      expect(m4.getState(.idle)!.isActive, isTrue);

      siblingOk = true;
      expect(await m4.handle(.go), isTrue);
      expect(m4.getState(.ia2)!.isActive, isTrue);
      expect(m4.getState(.ib1)!.isActive, isTrue);
      expect(m4.getState(.b1)!.isActive, isTrue);
    });
  });

  group('EntryPoint nested cycle and defaultEntry validation', () {
    test(
      'rejects nested defaultEntry in choice and J1->Entry->J2->J1 cycle',
      () {
        final bp = PortMachineBlueprint<_S, _E, _Ent, Never>(
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(id: .idle),
              .junction(
                id: .j1,
                transitions: [.to(target: .outer, entry: .warm)],
              ),
              .composite(
                id: .outer,
                entryPoints: {
                  .warm: .to(target: .j2),
                  .fast: .any([.defaultEntry()]),
                },
                children: [
                  .junction(
                    id: .j2,
                    transitions: [.to(target: .j1)],
                  ),
                  .composite(id: .leaf),
                ],
              ),
            ],
          ),
        );
        final (m, errs) = bp.compile();
        expect(m, isNull);
        expect(
          errs.whereType<BorderPointValidationError<_S>>().length,
          greaterThanOrEqualTo(2),
        );
      },
    );

    test('EntryPoint -> Junction -> owner (.local) completes composite owner '
        'locally without double-entering, and completes only the targeted region '
        'on a ParallelState (H7)', () async {
      final trace = <String>[];
      final compBp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'comp', entry: .warm)},
            ),
            .composite(
              id: 'comp',
              entry: () => trace.add('entry(comp)'),
              exit: () => trace.add('exit(comp)'),
              entryPoints: {.warm: .to(target: 'j')},
              completion: [.to(target: 'done')],
              children: [
                .junction(
                  id: 'j',
                  transitions: [.to(target: 'comp', kind: .local)],
                ),
                .composite(id: 'sub'),
              ],
            ),
            .composite(id: 'done', entry: () => trace.add('entry(done)')),
          ],
        ),
      );
      final (m, e) = compBp.compile();
      expect(e, isEmpty);
      m!.start();
      expect(await m.handle('go'), isTrue);
      expect(trace, ['entry(comp)', 'exit(comp)', 'entry(done)']);
      expect(m.getState('done')!.isActive, isTrue);

      // On a ParallelState, EntryPoint -> j inside r1 targeting p (.local)
      // completes only r1 while r2 stays active until r2 also completes.
      final parBp = PortMachineBlueprint<String, String, _Ent, Never>(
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
              entryPoints: {.warm: .to(target: 'j1')},
              completion: [.to(target: 'done')],
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .junction(
                      id: 'j1',
                      transitions: [.to(target: 'p', kind: .local)],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'finishR2': .to(target: 'r2Fin')},
                    ),
                    .finish(id: 'r2Fin'),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (pm, pe) = parBp.compile();
      expect(pe, isEmpty);
      pm!.start();
      expect(await pm.handle('go'), isTrue);
      expect(pm.getState('p')!.isActive, isTrue);
      expect(pm.getState('b1')!.isActive, isTrue);
      expect(pm.getState('done')!.isActive, isFalse);

      expect(await pm.handle('finishR2'), isTrue);
      expect(pm.getState('done')!.isActive, isTrue);
    });

    test('Choice -> EntryPoint fallback cleans up pending resolution maps when '
        'interrupted by stop() (M3)', () async {
      late Machine<String, String> machine;
      var enterCount = 0;
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'ch')},
            ),
            .choice(
              id: 'ch',
              defaultTransition: .to(target: 'comp', entry: .warm),
            ),
            .composite(
              id: 'comp',
              entry: () {
                enterCount++;
                if (enterCount == 1) machine.stop();
              },
              entryPoints: {.warm: .to(target: 'j')},
              children: [
                .junction(
                  id: 'j',
                  transitions: [.to(target: 'sub')],
                ),
                .composite(id: 'sub'),
              ],
            ),
          ],
        ),
      );
      final (m, e) = bp.compile();
      expect(e, isEmpty);
      machine = m!;
      machine.start();
      await machine.handle('go');
      expect(machine.isRunning, isFalse);
    });

    test('EntryPoint -> Junction -> owner (.local, history) restores history '
        'without exiting or re-entering owner (M3)', () async {
      final trace = <String>[];
      final observer = _TransitionRecorder<String, String>();
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'enterNormal': .to(target: 'comp'),
                'enterWarm': .to(target: 'comp', entry: .warm),
              },
            ),
            .composite(
              id: 'comp',
              initial: 's1',
              entry: () => trace.add('entry(comp)'),
              exit: () => trace.add('exit(comp)'),
              entryPoints: {
                .warm: .to(
                  target: 'j',
                  action: (_, _) => trace.add('act(warm->j)'),
                ),
              },
              on: {'leave': .to(target: 'idle')},
              children: [
                .junction(
                  id: 'j',
                  transitions: [
                    .to(
                      target: 'comp',
                      kind: .local,
                      history: .shallow,
                      action: (_, _) => trace.add('act(j->comp)'),
                    ),
                  ],
                ),
                .composite(
                  id: 's1',
                  on: {'toS2': .to(target: 's2')},
                ),
                .composite(id: 's2', entry: () => trace.add('entry(s2)')),
              ],
            ),
          ],
        ),
      );

      final (m, e) = bp.compile(observer: observer);
      expect(e, isEmpty);
      m!.start();
      await m.handle('enterNormal');
      await m.handle('toS2');
      await m.handle('leave');

      trace.clear();
      observer.transitions.clear();
      expect(await m.handle('enterWarm'), isTrue);
      expect(m.getState('s2')!.isActive, isTrue);
      expect(trace, [
        'entry(comp)',
        'act(warm->j)',
        'act(j->comp)',
        'entry(s2)',
      ]);
      expect(
        observer.transitions,
        containsAllInOrder([
          'State(idle) -> comp::entry(warm) (external)',
          'comp::entry(warm) -> State(comp) (local)',
        ]),
      );
    });

    test(
      'ParallelState EntryPoint -> internal Junction -> region/parallel '
      '(.local, history) restores history without double-entering (M3)',
      () async {
        final trace = <String>[];
        final bp = PortMachineBlueprint<String, String, _Ent, Never>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {
                  'normal': .to(target: 'p'),
                  'warm': .to(target: 'p', entry: .warm),
                },
              ),
              .parallel(
                id: 'p',
                entry: () => trace.add('entry(p)'),
                exit: () => trace.add('exit(p)'),
                entryPoints: {
                  .warm: .any([.to(target: 'j1')]),
                },
                on: {'leave': .to(target: 'idle')},
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    entry: () => trace.add('entry(r1)'),
                    children: [
                      .junction(
                        id: 'j1',
                        transitions: [
                          .to(target: 'r1', kind: .local, history: .shallow),
                        ],
                      ),
                      .composite(
                        id: 'a1',
                        on: {'toA2': .to(target: 'a2')},
                      ),
                      .composite(id: 'a2', entry: () => trace.add('entry(a2)')),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    entry: () => trace.add('entry(r2)'),
                    children: [
                      .composite(id: 'b1', entry: () => trace.add('entry(b1)')),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();
        await m.handle('normal');
        await m.handle('toA2');
        await m.handle('leave');

        trace.clear();
        expect(await m.handle('warm'), isTrue);
        expect(m.getState('a2')!.isActive, isTrue);
        expect(m.getState('b1')!.isActive, isTrue);
        expect(trace, [
          'entry(p)',
          'entry(r1)',
          'entry(a2)',
          'entry(r2)',
          'entry(b1)',
        ]);
      },
    );

    test(
      'uninitialized initial Junction -> parent (.local, history) terminates '
      'cycle detection cleanly without stack overflow (M3)',
      () async {
        final bp = PortMachineBlueprint<String, String, _Ent, Never>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'comp')},
              ),
              .composite(
                id: 'comp',
                initial: 'j',
                children: [
                  .junction(
                    id: 'j',
                    transitions: [
                      .to(target: 'comp', kind: .local, history: .shallow),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (m, e) = bp.compile();
        expect(e, isEmpty);
        m!.start();
        expect(await m.handle('go'), isFalse);
        expect(m.getState('idle')!.isActive, isTrue);
      },
    );

    test('EntryPoint -> Junction collapses static junction hop in observer '
        'notifications and exposes HsmState.port (M4, M7)', () async {
      final observer = _TransitionRecorder<String, String>();
      final seenPorts = <Enum?>[];
      final portObserver = _PortCaptureObserver<String, String>(
        observer,
        seenPorts,
      );
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'comp', entry: .warm)},
            ),
            .composite(
              id: 'comp',
              entryPoints: {.warm: .to(target: 'j1')},
              children: [
                .junction(
                  id: 'j1',
                  transitions: [.to(target: 'j2')],
                ),
                .junction(
                  id: 'j2',
                  transitions: [.to(target: 'sub')],
                ),
                .composite(id: 'sub'),
              ],
            ),
          ],
        ),
      );

      final (m, e) = bp.compile(observer: portObserver);
      expect(e, isEmpty);
      m!.start();
      observer.transitions.clear();
      seenPorts.clear();

      expect(await m.handle('go'), isTrue);
      expect(m.getState('sub')!.isActive, isTrue);
      expect(observer.transitions, [
        'State(idle) -> comp::entry(warm) (external)',
        'comp::entry(warm) -> State(sub) (local)',
      ]);
      expect(seenPorts, [null, _Ent.warm, _Ent.warm, null]);
    });

    test('outer Join -> outer::entry re-enters outer cleanly via external LCA '
        '(M5)', () async {
      final trace = <String>[];
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'outer',
          children: [
            .composite(
              id: 'outer',
              initial: 'p',
              entry: () => trace.add('entry(outer)'),
              exit: () => trace.add('exit(outer)'),
              entryPoints: {.warm: .to(target: 'p', entry: .fast)},
              children: [
                .parallel(
                  id: 'p',
                  entry: () => trace.add('entry(p)'),
                  exit: () => trace.add('exit(p)'),
                  entryPoints: {
                    .fast: .any([.to(target: 'a2'), .to(target: 'b2')]),
                  },
                  children: [
                    .composite(
                      id: 'r1',
                      initial: 'a1',
                      children: [
                        .composite(
                          id: 'a1',
                          completion: [.to(target: 'joinOut')],
                        ),
                        .composite(
                          id: 'a2',
                          entry: () => trace.add('entry(a2)'),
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
                        .composite(
                          id: 'b2',
                          entry: () => trace.add('entry(b2)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'joinOut',
              defaultTransition: .to(
                target: 'outer',
                entry: .warm,
                action: () => trace.add('act(joinOut)'),
              ),
            ),
          ],
        ),
      );

      final (m, e) = bp.compile();
      expect(e, isEmpty);
      m!.start();
      expect(m.getState('a2')!.isActive, isTrue);
      expect(m.getState('b2')!.isActive, isTrue);
      expect(trace, [
        'entry(outer)',
        'entry(p)',
        'exit(p)',
        'exit(outer)',
        'act(joinOut)',
        'entry(outer)',
        'entry(p)',
        'entry(a2)',
        'entry(b2)',
      ]);
    });

    test('Machine.start() resolves static initial pseudostates upfront and '
        'throws StateError on dead-end without entering root (H6)', () {
      var rootEntered = false;
      var guardChecks = 0;
      final deadBp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'jDead',
          entry: () => rootEntered = true,
          children: [
            .junction(
              id: 'jDead',
              transitions: [
                .to(
                  target: 's1',
                  guard: (_, _) {
                    guardChecks++;
                    return false;
                  },
                ),
              ],
            ),
            .composite(id: 's1'),
          ],
        ),
      );
      final (mDead, eDead) = deadBp.compile();
      expect(eDead, isEmpty);
      expect(mDead!.start, throwsA(isA<StateError>()));
      expect(rootEntered, isFalse);
      expect(guardChecks, 1);
      expect(mDead.isRunning, isFalse);

      var okGuards = 0;
      final okBp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'jOk',
          children: [
            .junction(
              id: 'jOk',
              transitions: [
                .to(
                  target: 's1',
                  guard: (_, _) {
                    okGuards++;
                    return true;
                  },
                ),
              ],
            ),
            .composite(id: 's1'),
          ],
        ),
      );
      final (mOk, eOk) = okBp.compile();
      expect(eOk, isEmpty);
      expect(mOk!.start(), isTrue);
      expect(mOk.getState('s1')!.isActive, isTrue);
      expect(okGuards, 1);
    });

    test(
      'nested initial Junction -> enclosing ancestor (.local) completes or '
      'restores history without looping or clobbering sibling regions (H2)',
      () async {
        // 1. Direct initial Junction nested inside sub1 targeting comp (.local).
        final trace1 = <String>[];
        final directBp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'comp')},
              ),
              .composite(
                id: 'comp',
                initial: 'jInner',
                entry: () => trace1.add('entry(comp)'),
                exit: () => trace1.add('exit(comp)'),
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'sub1',
                    entry: () => trace1.add('entry(sub1)'),
                    children: [
                      .junction(
                        id: 'jInner',
                        transitions: [
                          .to(
                            target: 'comp',
                            kind: .local,
                            action: (_, _) => trace1.add('act(jInner)'),
                          ),
                        ],
                      ),
                      .composite(id: 'leaf'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => trace1.add('entry(done)')),
            ],
          ),
        );
        final obs1 = _TransitionRecorder<String, String>();
        final (m1, e1) = directBp.compile(observer: obs1);
        expect(e1, isEmpty);
        m1!.start();
        obs1.transitions.clear();
        expect(await m1.handle('go'), isTrue);
        expect(m1.getState('done')!.isActive, isTrue);
        expect(trace1, [
          'entry(comp)',
          'act(jInner)',
          'exit(comp)',
          'entry(done)',
        ]);
        expect(obs1.transitions, [
          'State(idle) -> State(comp) (external)',
          'JunctionState(jInner) -> State(comp) (local)',
          'State(comp) -> State(done) (external)',
        ]);

        // 2. Multi-level comp (initial: sub1) -> sub1 (initial: jInner) -> comp (.local).
        final trace2 = <String>[];
        final multiBp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'go': .to(target: 'comp')},
              ),
              .composite(
                id: 'comp',
                initial: 'sub1',
                entry: () => trace2.add('entry(comp)'),
                exit: () => trace2.add('exit(comp)'),
                completion: [.to(target: 'done')],
                children: [
                  .composite(
                    id: 'sub1',
                    initial: 'jInner',
                    entry: () => trace2.add('entry(sub1)'),
                    exit: () => trace2.add('exit(sub1)'),
                    children: [
                      .junction(
                        id: 'jInner',
                        transitions: [.to(target: 'comp', kind: .local)],
                      ),
                      .composite(id: 'leaf'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => trace2.add('entry(done)')),
            ],
          ),
        );
        final (m2, e2) = multiBp.compile();
        expect(e2, isEmpty);
        m2!.start();
        expect(await m2.handle('go'), isTrue);
        expect(m2.getState('done')!.isActive, isTrue);
        expect(trace2, [
          'entry(comp)',
          'entry(sub1)',
          'exit(sub1)',
          'exit(comp)',
          'entry(done)',
        ]);

        // 3. ParallelState: p::entry -> sub1 (initial: jInner) -> p (.local)
        //    exits sub1 and completes only r1 without clobbering sibling r2.
        final trace3 = <String>[];
        final parBp = PortMachineBlueprint<String, String, _Ent, Never>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'warm': .to(target: 'p', entry: .warm)},
              ),
              .parallel(
                id: 'p',
                entry: () => trace3.add('entry(p)'),
                exit: () => trace3.add('exit(p)'),
                completion: [.to(target: 'done')],
                entryPoints: {
                  .warm: .any([.to(target: 'sub1'), .to(target: 'b2')]),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    entry: () => trace3.add('entry(r1)'),
                    children: [
                      .composite(id: 'a1'),
                      .composite(
                        id: 'sub1',
                        initial: 'jInner',
                        entry: () => trace3.add('entry(sub1)'),
                        exit: () => trace3.add('exit(sub1)'),
                        children: [
                          .junction(
                            id: 'jInner',
                            transitions: [.to(target: 'p', kind: .local)],
                          ),
                          .composite(id: 'leaf'),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'r2',
                    initial: 'b1',
                    entry: () => trace3.add('entry(r2)'),
                    children: [
                      .composite(id: 'b1'),
                      .composite(
                        id: 'b2',
                        entry: () => trace3.add('entry(b2)'),
                        on: {'finishR2': .to(target: 'r2Fin')},
                      ),
                      .finish(id: 'r2Fin'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => trace3.add('entry(done)')),
            ],
          ),
        );
        final (m3, e3) = parBp.compile();
        expect(e3, isEmpty);
        m3!.start();
        trace3.clear();
        expect(await m3.handle('warm'), isTrue);
        expect(m3.getState('p')!.isActive, isTrue);
        expect(m3.getState('b2')!.isActive, isTrue);
        expect(m3.getState('sub1')!.isActive, isFalse);
        expect(m3.getState('done')!.isActive, isFalse);
        expect(trace3, [
          'entry(p)',
          'entry(r1)',
          'entry(sub1)',
          'exit(sub1)',
          'entry(r2)',
          'entry(b2)',
        ]);
        expect(await m3.handle('finishR2'), isTrue);
        expect(m3.getState('done')!.isActive, isTrue);
      },
    );

    test('ParallelState EntryPoint -> nested Junction collapses junction hop '
        'without entering intermediate composite and preserves sibling regions '
        '(H3)', () async {
      final trace = <String>[];
      final observer = _TransitionRecorder<String, String>();
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'normal': .to(target: 'p'),
                'fast': .to(target: 'p', entry: .fast),
                'warm': .to(target: 'p', entry: .warm),
              },
            ),
            .parallel(
              id: 'p',
              entry: () => trace.add('entry(p)'),
              on: {'leave': .to(target: 'idle')},
              entryPoints: {
                .fast: .any([
                  .to(
                    target: 'jSub',
                    action: (_, _) => trace.add('act(fast->jSub)'),
                  ),
                  .to(
                    target: 'b2',
                    action: (_, _) => trace.add('act(fast->b2)'),
                  ),
                ]),
                .warm: .any([.to(target: 'jHist'), .to(target: 'b2')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  entry: () => trace.add('entry(r1)'),
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'toA2': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2', entry: () => trace.add('entry(a2)')),
                    .composite(
                      id: 'sub1',
                      entry: () => trace.add('entry(sub1)'),
                      exit: () => trace.add('exit(sub1)'),
                      children: [
                        .junction(
                          id: 'jSub',
                          transitions: [
                            .to(
                              target: 'a2',
                              action: (_, _) => trace.add('act(jSub->a2)'),
                            ),
                          ],
                        ),
                        .junction(
                          id: 'jHist',
                          transitions: [
                            .to(target: 'p', kind: .local, history: .deep),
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
                  children: [
                    .composite(id: 'b1'),
                    .composite(id: 'b2', entry: () => trace.add('entry(b2)')),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (m, e) = bp.compile(observer: observer);
      expect(e, isEmpty);
      m!.start();
      trace.clear();
      observer.transitions.clear();

      expect(await m.handle('fast'), isTrue);
      expect(m.getState('a2')!.isActive, isTrue);
      expect(m.getState('b2')!.isActive, isTrue);
      expect(trace, [
        'entry(p)',
        'act(fast->jSub)',
        'act(jSub->a2)',
        'act(fast->b2)',
        'entry(r1)',
        'entry(a2)',
        'entry(r2)',
        'entry(b2)',
      ]);
      expect(observer.transitions, [
        'State(idle) -> p::entry(fast) (external)',
        'p::entry(fast) -> State(a2) (local)',
        'p::entry(fast) -> State(b2) (local)',
      ]);

      await m.handle('leave');
      trace.clear();
      expect(await m.handle('warm'), isTrue);
      expect(m.getState('a2')!.isActive, isTrue);
      expect(m.getState('b2')!.isActive, isTrue);
      expect(trace, [
        'entry(p)',
        'entry(r1)',
        'entry(a2)',
        'entry(r2)',
        'entry(b2)',
      ]);
    });

    test('ParallelState EntryPoint -> Junction targeting own region (.external) '
        'or sibling via outer junction keeps active tree valid for Serializer '
        '(C1)', () async {
      // 1. j1 -> r1 (.external) must not double-activate sibling r2.
      final extRegionBp = PortMachineBlueprint<String, String, _Ent, Never>(
        name: 'C1ExtRegion',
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
                .warm: .any([.to(target: 'j1'), .to(target: 'b2')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .junction(
                      id: 'j1',
                      transitions: [.to(target: 'r1', kind: .external)],
                    ),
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
      final (m1, e1) = extRegionBp.compile();
      expect(e1, isEmpty);
      m1!.start();
      expect(await m1.handle('go'), isTrue);
      expect(m1.getState('a1')!.isActive, isTrue);
      expect(m1.getState('b2')!.isActive, isTrue);
      expect(m1.getState('b1')!.isActive, isFalse);
      await _assertSerializerRoundTrip(extRegionBp, m1, ['a1', 'b2']);

      // 2. j1 -> jOuter -> b2 exits p cleanly instead of double-activating r2.
      final crossBp = PortMachineBlueprint<String, String, _Ent, Never>(
        name: 'C1CrossRegion',
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'p', entry: .warm)},
            ),
            .junction(
              id: 'jOuter',
              transitions: [.to(target: 'b2')],
            ),
            .parallel(
              id: 'p',
              entryPoints: {
                .warm: .any([.to(target: 'j1'), .to(target: 'b1')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(id: 'a1'),
                    .junction(
                      id: 'j1',
                      transitions: [.to(target: 'jOuter')],
                    ),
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
      final (m2, e2) = crossBp.compile();
      expect(e2, isEmpty);
      m2!.start();
      expect(await m2.handle('go'), isTrue);
      expect(m2.getState('a1')!.isActive, isTrue);
      expect(m2.getState('b2')!.isActive, isTrue);
      expect(m2.getState('b1')!.isActive, isFalse);
      await _assertSerializerRoundTrip(crossBp, m2, ['a1', 'b2']);
    });

    test(
      'direct nested ParallelState regions handle upward-local deep history '
      'and completion cleanly across EntryPoint and initial junctions (C2, C3)',
      () async {
        // 1. C2 deep history + completion on outerP -> innerP -> ia/ib.
        final c2DeepBp = PortMachineBlueprint<String, String, _Ent, Never>(
          name: 'C2NestedDeep',
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {
                  'normal': .to(target: 'outerP'),
                  'warmDeep': .to(target: 'outerP', entry: .warm),
                  'fastComp': .to(target: 'outerP', entry: .fast),
                },
              ),
              .parallel(
                id: 'outerP',
                on: {'leave': .to(target: 'idle')},
                entryPoints: {
                  .warm: .any([.to(target: 'jDeep'), .to(target: 'o2b')]),
                  .fast: .any([.to(target: 'jComp'), .to(target: 'o2b')]),
                },
                children: [
                  .parallel(
                    id: 'innerP',
                    completion: [.to(target: 'done')],
                    children: [
                      .composite(
                        id: 'ia',
                        initial: 'ia1',
                        children: [
                          .composite(
                            id: 'ia1',
                            on: {'toIa2': .to(target: 'ia2')},
                          ),
                          .composite(id: 'ia2'),
                          .junction(
                            id: 'jDeep',
                            transitions: [
                              .to(
                                target: 'innerP',
                                kind: .local,
                                history: .deep,
                              ),
                            ],
                          ),
                          .junction(
                            id: 'jComp',
                            transitions: [.to(target: 'innerP', kind: .local)],
                          ),
                        ],
                      ),
                      .composite(
                        id: 'ib',
                        initial: 'ib1',
                        children: [
                          .composite(
                            id: 'ib1',
                            on: {'finIb': .to(target: 'ibFin')},
                          ),
                          .finish(id: 'ibFin'),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'o2a',
                    children: [
                      .composite(id: 'o2a'),
                      .composite(id: 'o2b'),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );
        final (m1, e1) = c2DeepBp.compile();
        expect(e1, isEmpty);
        m1!.start();
        await m1.handle('normal');
        await m1.handle('toIa2');
        await m1.handle('leave');

        expect(await m1.handle('warmDeep'), isTrue);
        expect(m1.getState('ia2')!.isActive, isTrue);
        expect(m1.getState('ib1')!.isActive, isTrue);
        expect(m1.getState('o2b')!.isActive, isTrue);
        await _assertSerializerRoundTrip(c2DeepBp, m1, ['ia2', 'ib1', 'o2b']);

        await m1.handle('leave');
        expect(await m1.handle('fastComp'), isTrue);
        expect(m1.getState('innerP')!.isActive, isTrue);
        expect(m1.getState('ib1')!.isActive, isTrue);
        expect(m1.getState('o2b')!.isActive, isTrue);
        expect(m1.getState('done')!.isActive, isFalse);
        await _assertSerializerRoundTrip(c2DeepBp, m1, ['ib1', 'o2b']);
        expect(await m1.handle('finIb'), isTrue);
        expect(m1.getState('done')!.isActive, isTrue);

        // 2. C3: nested ParallelState initial Junction -> outerP (.local, .deep).
        var useDeep = false;
        final c3Bp = MachineBlueprint<String, String>(
          name: 'C3NestedInitDeep',
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {'enter': .to(target: 'outerP')},
              ),
              .parallel(
                id: 'outerP',
                on: {'leave': .to(target: 'idle')},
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
                              .to(
                                target: 'outerP',
                                kind: .local,
                                history: .deep,
                                guard: (_, _) => useDeep,
                              ),
                              .to(target: 'ia1'),
                            ],
                          ),
                          .composite(
                            id: 'ia1',
                            on: {'toIa2': .to(target: 'ia2')},
                          ),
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
                  .composite(
                    id: 'outerR2',
                    initial: 'o2a',
                    children: [.composite(id: 'o2a')],
                  ),
                ],
              ),
            ],
          ),
        );
        final (m3, e3) = c3Bp.compile();
        expect(e3, isEmpty);
        m3!.start();
        await m3.handle('enter');
        await m3.handle('toIa2');
        await m3.handle('leave');

        useDeep = true;
        expect(await m3.handle('enter'), isTrue);
        expect(m3.getState('ia2')!.isActive, isTrue);
        expect(m3.getState('ib1')!.isActive, isTrue);
        expect(m3.getState('o2a')!.isActive, isTrue);
        await _assertSerializerRoundTrip(c3Bp, m3, ['ia2', 'ib1', 'o2a']);
      },
    );

    test('static lookahead validates unentered intermediate composite initial '
        'transitions and scopes entered ParallelState deep history to one region '
        '(H1, H2)', () async {
      // 1. H1 composite initial -> nested jInSub -> sub (.local) validates sub.initial.
      final h1CompBp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'comp')},
            ),
            .composite(
              id: 'comp',
              initial: 'jInSub',
              children: [
                .composite(
                  id: 'sub',
                  initial: 'jDead',
                  children: [
                    .junction(
                      id: 'jDead',
                      transitions: [
                        .to(target: 'leaf', guard: (_, _) => false),
                      ],
                    ),
                    .composite(id: 'leaf'),
                    .junction(
                      id: 'jInSub',
                      transitions: [.to(target: 'sub', kind: .local)],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (mComp, _) = h1CompBp.compile();
      mComp!.start();
      expect(await mComp.handle('go'), isFalse);
      expect(mComp.getState('idle')!.isActive, isTrue);

      // 2. H1 parallel EntryPoint -> jInSub -> sub (.local) validates sub.initial.
      final h1ParBp = PortMachineBlueprint<String, String, _Ent, Never>(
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
                .warm: .any([.to(target: 'jInSub'), .to(target: 'b1')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'sub',
                  children: [
                    .composite(
                      id: 'sub',
                      initial: 'jDead',
                      children: [
                        .junction(
                          id: 'jDead',
                          transitions: [
                            .to(target: 'leaf', guard: (_, _) => false),
                          ],
                        ),
                        .composite(id: 'leaf'),
                        .junction(
                          id: 'jInSub',
                          transitions: [.to(target: 'sub', kind: .local)],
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
          ],
        ),
      );
      final (mPar, _) = h1ParBp.compile();
      mPar!.start();
      expect(await mPar.handle('go'), isFalse);
      expect(mPar.getState('idle')!.isActive, isTrue);

      // 3. H2: Parallel EntryPoint -> jHist -> p (.local, .deep) ignores
      //    unused r2 history and does not double-evaluate sibling guards.
      var allowB1 = true;
      var r2Guards = 0;
      final h2Bp = PortMachineBlueprint<String, String, _Ent, Never>(
        name: 'H2RegionScopedDeep',
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {
                'normal': .to(target: 'p'),
                'warm': .to(target: 'p', entry: .warm),
              },
            ),
            .parallel(
              id: 'p',
              on: {'leave': .to(target: 'idle')},
              entryPoints: {
                .warm: .any([.to(target: 'jHist'), .to(target: 'b2')]),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'toA2': .to(target: 'a2')},
                    ),
                    .composite(id: 'a2'),
                    .junction(
                      id: 'jHist',
                      transitions: [
                        .to(target: 'p', kind: .local, history: .deep),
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
                      initial: 'jB1',
                      children: [
                        .junction(
                          id: 'jB1',
                          transitions: [
                            .to(
                              target: 'b1',
                              kind: .local,
                              guard: (_, _) {
                                r2Guards++;
                                return allowB1;
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                    .composite(id: 'b2'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final (mH2, _) = h2Bp.compile();
      mH2!.start();
      await mH2.handle('normal');
      await mH2.handle('toA2');
      await mH2.handle('leave');

      allowB1 = false;
      r2Guards = 0;
      expect(await mH2.handle('warm'), isTrue);
      expect(r2Guards, 0);
      expect(mH2.getState('a2')!.isActive, isTrue);
      expect(mH2.getState('b2')!.isActive, isTrue);
      await _assertSerializerRoundTrip(h2Bp, mH2, ['a2', 'b2']);
    });

    test(
      'ParallelState EntryPoint escaping Junction exits parallel before '
      'running actions, reports .external, and skips unentered siblings (H3)',
      () async {
        // Case 1: first region escapes -> sibling b2 action & notify skipped.
        final trace1 = <String>[];
        final obs1 = _TransitionRecorder<String, String>();
        final bp1 = PortMachineBlueprint<String, String, _Ent, Never>(
          name: 'H3EscapeFirst',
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
                entry: () => trace1.add('entry(p)'),
                exit: () => trace1.add('exit(p)'),
                entryPoints: {
                  .warm: .any([
                    .to(target: 'j1', action: (_, _) => trace1.add('act(b1)')),
                    .to(target: 'b2', action: (_, _) => trace1.add('act(b2)')),
                  ]),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(id: 'a1'),
                      .junction(
                        id: 'j1',
                        transitions: [
                          .to(
                            target: 'done',
                            action: (_, _) => trace1.add('act(j1)'),
                          ),
                        ],
                      ),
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
              .composite(id: 'done', entry: () => trace1.add('entry(done)')),
            ],
          ),
        );
        final (m1, _) = bp1.compile(observer: obs1);
        m1!.start();
        trace1.clear();
        obs1.transitions.clear();
        expect(await m1.handle('go'), isTrue);
        expect(m1.getState('done')!.isActive, isTrue);
        expect(trace1, [
          'entry(p)',
          'exit(p)',
          'act(b1)',
          'act(j1)',
          'entry(done)',
        ]);
        expect(obs1.transitions, [
          'State(idle) -> p::entry(warm) (external)',
          'p::entry(warm) -> State(done) (external)',
        ]);
        await _assertSerializerRoundTrip(bp1, m1, ['done']);

        // Case 2: second region escapes -> first region enters & exits before
        // escaping actions run.
        final trace2 = <String>[];
        final bp2 = PortMachineBlueprint<String, String, _Ent, Never>(
          name: 'H3EscapeSecond',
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
                entry: () => trace2.add('entry(p)'),
                exit: () => trace2.add('exit(p)'),
                entryPoints: {
                  .warm: .any([
                    .to(
                      target: 'a2',
                      action: (_, _) => trace2.add('act(toA2)'),
                    ),
                    .to(
                      target: 'j2',
                      action: (_, _) => trace2.add('act(toJ2)'),
                    ),
                  ]),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'a1',
                    children: [
                      .composite(id: 'a1'),
                      .composite(
                        id: 'a2',
                        entry: () => trace2.add('entry(a2)'),
                        exit: () => trace2.add('exit(a2)'),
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
                        transitions: [
                          .to(
                            target: 'done',
                            action: (_, _) => trace2.add('act(j2)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .composite(id: 'done', entry: () => trace2.add('entry(done)')),
            ],
          ),
        );
        final (m2, _) = bp2.compile();
        m2!.start();
        trace2.clear();
        expect(await m2.handle('go'), isTrue);
        expect(m2.getState('done')!.isActive, isTrue);
        expect(trace2, [
          'entry(p)',
          'act(toA2)',
          'entry(a2)',
          'exit(a2)',
          'exit(p)',
          'act(toJ2)',
          'act(j2)',
          'entry(done)',
        ]);
      },
    );

    test('full-exit _exitParallelLca interrupts enclosing nested ParallelState '
        'entry on upward-local completion (C1)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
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
                .parallel(
                  id: 'innerP',
                  children: [
                    .composite(
                      id: 'ia',
                      initial: 'jIa',
                      children: [
                        .junction(
                          id: 'jIa',
                          transitions: [.to(target: 'outerP', kind: .local)],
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
                .composite(
                  id: 'outerR2',
                  initial: 'or2a',
                  children: [.composite(id: 'or2a')],
                ),
              ],
            ),
          ],
        ),
      );
      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();
      expect(await m.handle('go'), isTrue);
      expect(m.getState('outerP')!.isActive, isTrue);
      expect(m.getState('innerP')!.isActive, isTrue);
      expect(m.getState('ia')!.isActive, isFalse);
      expect(m.getState('ib')!.isActive, isFalse);
      expect(m.getState('or2a')!.isActive, isTrue);
      await _assertSerializerRoundTrip(bp, m, ['outerP', 'innerP', 'or2a']);
    });

    test(
      'direct-nested ParallelState EntryPoint junction resolves before sibling '
      'expansion for escape, completion, deep history, and normal targets (H3)',
      () async {
        // 1. jIr1 -> innerP (.local) evaluates ir2's initial guard once, not
        //    twice; jIr1 -> outside and jIr1 -> outerP (.local) succeed when
        //    ir2's initial guard is false; jIr1 -> ia2 still validates ir2.
        var ir2Allow = true;
        var ir2Calls = 0;
        var mode = 'completeInner';
        final bp = PortMachineBlueprint<String, String, _Ent, Never>(
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {
                  'enter': .to(target: 'outerP', entry: .warm),
                  'plain': .to(target: 'outerP'),
                },
              ),
              .parallel(
                id: 'outerP',
                on: {'leave': .to(target: 'idle')},
                entryPoints: {
                  .warm: .any([.to(target: 'jIr1'), .to(target: 'or2a')]),
                },
                children: [
                  .parallel(
                    id: 'innerP',
                    children: [
                      .composite(
                        id: 'ir1',
                        initial: 'ia1',
                        children: [
                          .composite(
                            id: 'ia1',
                            on: {'stepA': .to(target: 'ia2')},
                          ),
                          .composite(id: 'ia2'),
                          .junction(
                            id: 'jIr1',
                            transitions: [
                              .to(
                                target: 'innerP',
                                kind: .local,
                                guard: (_, _) => mode == 'completeInner',
                              ),
                              .to(
                                target: 'outerP',
                                kind: .local,
                                guard: (_, _) => mode == 'completeOuter',
                              ),
                              .to(
                                target: 'innerP',
                                kind: .local,
                                history: .deep,
                                guard: (_, _) => mode == 'deepHist',
                              ),
                              .to(
                                target: 'done',
                                guard: (_, _) => mode == 'escape',
                              ),
                              .to(
                                target: 'ia2',
                                guard: (_, _) => mode == 'leaf',
                              ),
                            ],
                          ),
                        ],
                      ),
                      .composite(
                        id: 'ir2',
                        initial: 'jIr2',
                        children: [
                          .junction(
                            id: 'jIr2',
                            transitions: [
                              .to(
                                target: 'ib1',
                                guard: (_, _) {
                                  ir2Calls++;
                                  return ir2Allow;
                                },
                              ),
                            ],
                          ),
                          .composite(
                            id: 'ib1',
                            on: {'stepB': .to(target: 'ib2')},
                          ),
                          .composite(id: 'ib2'),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'outerR2',
                    initial: 'or2a',
                    children: [.composite(id: 'or2a')],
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

        // Record deep history (ia2, ib2) inside innerP, then leave to idle.
        expect(await m.handle('plain'), isTrue);
        expect(await m.handle('stepA'), isTrue);
        expect(await m.handle('stepB'), isTrue);
        expect(await m.handle('leave'), isTrue);

        // (a) jIr1 -> innerP (.local, .deep) restores (ia2, ib2) without
        //     touching ir2's dead initial guard.
        ir2Allow = false;
        ir2Calls = 0;
        mode = 'deepHist';
        expect(await m.handle('enter'), isTrue);
        expect(ir2Calls, 0);
        expect(m.getState('ia2')!.isActive, isTrue);
        expect(m.getState('ib2')!.isActive, isTrue);
        await _assertSerializerRoundTrip(bp, m, ['ia2', 'ib2', 'or2a']);
        expect(await m.handle('leave'), isTrue);

        // (b) jIr1 -> innerP (.local) evaluates ir2 once.
        ir2Allow = true;
        ir2Calls = 0;
        mode = 'completeInner';
        expect(await m.handle('enter'), isTrue);
        expect(ir2Calls, 1);
        expect(m.getState('ib1')!.isActive, isTrue);
        expect(m.getState('ir1')!.isActive, isTrue);
        expect(m.getState('ia1')!.isActive, isFalse);
        await _assertSerializerRoundTrip(bp, m, ['outerP', 'innerP', 'ib1']);
        expect(await m.handle('leave'), isTrue);

        // (c) jIr1 -> outerP (.local) succeeds even when ir2 initial fails.
        ir2Allow = false;
        ir2Calls = 0;
        mode = 'completeOuter';
        expect(await m.handle('enter'), isTrue);
        expect(ir2Calls, 0);
        expect(m.getState('innerP')!.isActive, isTrue);
        expect(m.getState('ir1')!.isActive, isFalse);
        expect(m.getState('ir2')!.isActive, isFalse);
        await _assertSerializerRoundTrip(bp, m, ['outerP', 'innerP', 'or2a']);
        expect(await m.handle('leave'), isTrue);

        // (d) jIr1 -> ia2 still validates ir2's initial guard (fails when
        //     ir2Allow is false, succeeds when true).
        ir2Allow = false;
        mode = 'leaf';
        expect(await m.handle('enter'), isFalse);
        expect(m.getState('idle')!.isActive, isTrue);

        // (e) jIr1 -> done (escape) succeeds even when ir2 initial fails.
        ir2Allow = false;
        ir2Calls = 0;
        mode = 'escape';
        expect(await m.handle('enter'), isTrue);
        expect(ir2Calls, 0);
        expect(m.getState('done')!.isActive, isTrue);
        await _assertSerializerRoundTrip(bp, m, ['done']);
      },
    );

    test('entered composite initial junction targeting enclosing ParallelState '
        'with .deep history detects self-loop in Phase 1 before exiting '
        'source (H4)', () async {
      final bp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 's1',
                  children: [
                    .composite(
                      id: 's1',
                      on: {'go': .to(target: 'c1')},
                    ),
                    .composite(
                      id: 'c1',
                      initial: 'j1',
                      children: [
                        .junction(
                          id: 'j1',
                          transitions: [
                            .to(target: 'p', kind: .local, history: .deep),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'r2a',
                  children: [.composite(id: 'r2a')],
                ),
              ],
            ),
          ],
        ),
      );
      final (m, errors) = bp.compile();
      expect(errors, isEmpty);
      m!.start();
      expect(await m.handle('go'), isFalse);
      expect(m.getState('s1')!.isActive, isTrue);
      expect(m.getState('r2a')!.isActive, isTrue);
      await _assertSerializerRoundTrip(bp, m, ['p', 's1', 'r2a']);

      // 2-level composite nesting under ParallelState: r1 -> midComp -> c1.
      final nestedParBp = PortMachineBlueprint<String, String, _Ent, Never>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 's1',
                  children: [
                    .composite(
                      id: 's1',
                      on: {'go': .to(target: 'midComp')},
                    ),
                    .composite(
                      id: 'midComp',
                      initial: 'c1',
                      children: [
                        .composite(
                          id: 'c1',
                          initial: 'j1',
                          children: [
                            .junction(
                              id: 'j1',
                              transitions: [
                                .to(target: 'p', kind: .local, history: .deep),
                              ],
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
                  children: [.composite(id: 'r2a')],
                ),
              ],
            ),
          ],
        ),
      );
      final (mPar, ePar) = nestedParBp.compile();
      expect(ePar, isEmpty);
      mPar!.start();
      expect(await mPar.handle('go'), isFalse);
      expect(mPar.getState('s1')!.isActive, isTrue);

      // 2-level composite ancestor: midComp -> inner -> c1 (initial: j1 ->
      // midComp (.local, .shallow/.deep)). Shallow restores inner -> sInner
      // cleanly; deep follows inner -> c1 -> j1 and rejects in Phase 1.
      for (final hist in [HistoryType.shallow, HistoryType.deep]) {
        final compAncBp = PortMachineBlueprint<String, String, _Ent, Never>(
          root: .composite(
            id: 'root',
            initial: 'midComp',
            children: [
              .composite(
                id: 'midComp',
                initial: 's1',
                children: [
                  .composite(
                    id: 's1',
                    on: {'go': .to(target: 'c1')},
                  ),
                  .composite(
                    id: 'inner',
                    initial: 'sInner',
                    children: [
                      .composite(id: 'sInner'),
                      .composite(
                        id: 'c1',
                        initial: 'j1',
                        children: [
                          .junction(
                            id: 'j1',
                            transitions: [
                              .to(
                                target: 'midComp',
                                kind: .local,
                                history: hist,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
        final (mComp, eComp) = compAncBp.compile();
        expect(eComp, isEmpty);
        mComp!.start();
        if (hist == HistoryType.shallow) {
          expect(await mComp.handle('go'), isTrue);
          expect(mComp.getState('sInner')!.isActive, isTrue);
          await _assertSerializerRoundTrip(compAncBp, mComp, [
            'midComp',
            'inner',
            'sInner',
          ]);
        } else {
          expect(await mComp.handle('go'), isFalse);
          expect(mComp.getState('s1')!.isActive, isTrue);
        }
      }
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

final class _PortCaptureObserver<S, E> extends MachineObserver<S, E> {
  final _TransitionRecorder<S, E> recorder;
  final List<Enum?> seenPorts;

  _PortCaptureObserver(this.recorder, this.seenPorts);

  @override
  void onTransition(
    HsmState<S, E> source,
    HsmState<S, E> target,
    E? event,
    Object? data,
    TransitionKind kind,
  ) {
    recorder.onTransition(source, target, event, data, kind);
    seenPorts.add(source.port);
    seenPorts.add(target.port);
  }
}
