import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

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
        expect(observer.events, contains('transition:s1->s2:local'));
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
      'local choice default transition choice -> parent does not exit parent',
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
                    defaultTransition: .to(
                      target: 'parent',
                      kind: .local,
                      action: (_, _) => log.add('action:default'),
                    ),
                    options: [
                      .to(target: 's2', guard: (_, data) => data == 'to_s2'),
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
        await machine.handle('decide', 'fallback');

        expect(machine.getState('parent')!.isActive, isTrue);
        expect(machine.getState('s1')!.isActive, isTrue);
        expect(log, ['exit:s1', 'action:default', 'enter:s1']);
      },
    );

    test(
      'local choice option transition choice -> parent does not exit parent',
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
                    options: [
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
        expect(machine.getState('s1')!.isActive, isTrue);
        expect(log, ['exit:s1', 'action:option', 'enter:s1']);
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
  });
}
