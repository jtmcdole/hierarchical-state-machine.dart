import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/src/machine.dart'
    show ChoiceState, EventHandler, ForkState, State;
import 'package:test/test.dart';

Matcher _isInvalidRegionError(String childId, String parallelId) =>
    isA<InvalidRegionError<String>>()
        .having((e) => e.childId, 'childId', childId)
        .having((e) => e.parallelId, 'parallelId', parallelId)
        .having(
          (e) => e.message,
          'message',
          'Direct child "$childId" of parallel state "$parallelId" '
              'must be a composite or parallel region',
        );

String _describeValidationError(ValidationError error) => switch (error) {
  DuplicateStateIdError(:final id) => 'duplicate:$id',
  MissingStateError(:final id, :final sourceId, :final context) =>
    'missing:$id:$sourceId:$context',
  ForkValidationError(:final forkId, :final details) => 'fork:$forkId:$details',
  TransitionError(:final baseId, :final targetId, :final details) =>
    'transition:$baseId->$targetId:$details',
  InvalidInitialStateError(:final initialStateId, :final parentId) =>
    'initial:$initialStateId:$parentId',
  InvalidRegionError(:final childId, :final parallelId) =>
    'invalid-region:$childId:$parallelId',
  InvalidRootError() => 'invalid-root',
  UnknownDefinitionTypeError(:final type, :final id) => 'unknown:$type:$id',
};

void main() {
  group('Blueprints API Structure', () {
    test('MachineBlueprint should accept a name and root', () {
      final machine = MachineBlueprint<String, String>(
        name: 'TestMachine',
        root: .composite(id: 'root'),
      );
      expect(machine.name, equals('TestMachine'));
      expect(machine.root, isNotNull);
    });

    test('CompositeBlueprint should accept basic properties', () {
      final state = CompositeBlueprint<String, String>(
        id: 's1',
        on: {'event': .to(target: 'next')},
      );
      expect(state.id, equals('s1'));
      expect(state.on?['event']?.target, 'next');
    });

    test('ChoiceBlueprint should require defaultTransition', () {
      final defaultTrans = DefaultTransitionBlueprint<String, String>(
        target: 's2',
      );
      final choice = ChoiceBlueprint<String, String>(
        id: 'c1',
        defaultTransition: defaultTrans,
        options: [.to(target: 's3', guard: (e, d) => true)],
      );
      expect(choice.id, equals('c1'));
      expect(choice.defaultTransition, equals(defaultTrans));
      expect(choice.options.length, equals(1));
    });

    test('ForkBlueprint should require transitions', () {
      final fork = ForkBlueprint<String, String>(
        id: 'f1',
        transitions: [
          .to(target: 'r1'),
          .to(target: 'r2'),
        ],
      );
      expect(fork.id, equals('f1'));
      expect(fork.transitions.length, equals(2));
    });

    test('CompositeBlueprint should allow pseudostates as children', () {
      final state = CompositeBlueprint<String, String>(
        id: 's1',
        children: [
          .choice(
            id: 'c1',
            defaultTransition: .to(target: 's2'),
          ),
        ],
      );

      expect(state.children.first, isA<ChoiceBlueprint<String, String>>());
    });

    test('ParallelBlueprint should allow CompositeBlueprint children', () {
      final child = CompositeBlueprint<String, String>(id: 'child');
      final state = ParallelBlueprint<String, String>(
        id: 'p1',
        children: [child],
      );
      expect(state.children.first, equals(child));
    });

    test('TransitionBlueprint should have default kind and history', () {
      final transition = TransitionBlueprint<String, String>(target: 'next');
      expect(transition.kind, equals(TransitionKind.local));
      expect(transition.history, equals(HistoryType.none));
    });

    test('EventHandler.toString() uses class name without stray brace', () {
      final handler = EventHandler<String, String>();
      final description = '$handler';
      expect(description, startsWith('EventHandler('));
      expect(description, endsWith(')'));
      expect(description, isNot(contains('EventTarget')));
      expect(description, isNot(endsWith('}')));
    });
  });

  group('Compilation Logic', () {
    test('MachineBlueprint.compile() should build a valid Machine', () {
      final s1 = CompositeBlueprint<String, String>(id: 's1');
      final root = CompositeBlueprint<String, String>(
        id: 'root',
        initial: 's1',
        children: [s1],
      );
      final machineDef = MachineBlueprint<String, String>(
        name: 'TestMachine',
        root: root,
      );
      final (machine, errors) = machineDef.compile();

      expect(errors, isEmpty);
      expect(machine, isNotNull);
      expect(machine!.name, equals('TestMachine'));
      expect(machine.root.id, equals('root'));
      expect(machine.getState('s1'), isNotNull);
    });

    test(
      'MachineBlueprint.compile() should return errors for duplicate state IDs',
      () {
        final s1 = CompositeBlueprint<String, String>(id: 'dup');
        final s2 = CompositeBlueprint<String, String>(id: 'dup');
        final root = CompositeBlueprint<String, String>(
          id: 'root',
          children: [s1, s2],
        );
        final machineDef = MachineBlueprint<String, String>(root: root);
        final (machine, errors) = machineDef.compile();

        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors,
          contains(
            isA<DuplicateStateIdError<String>>().having(
              (e) => e.id,
              'id',
              'dup',
            ),
          ),
        );
      },
    );

    test(
      'MachineBlueprint.compile() should calculate paths for all states',
      () {
        final s11 = CompositeBlueprint<String, String>(id: 's11');
        final s1 = CompositeBlueprint<String, String>(
          id: 's1',
          children: [s11],
        );
        final root = CompositeBlueprint<String, String>(
          id: 'root',
          children: [s1],
        );
        final machineDef = MachineBlueprint<String, String>(root: root);
        final (machine, errors) = machineDef.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);
        final runtimeS11 = machine!.getState('s11');
        expect(runtimeS11, isNotNull);
        expect([
          ...runtimeS11!.path.map((s) => s.id),
        ], equals(['root', 's1', 's11']));
      },
    );

    test(
      'MachineBlueprint.compile() should pre-calculate LCAs for transitions',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: CompositeBlueprint<String, String>(
            id: 'root',
            children: [
              CompositeBlueprint<String, String>(
                id: 's1',
                on: {'goto_s2': .to(target: 's2')},
              ),
              CompositeBlueprint<String, String>(id: 's2'),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);

        final runtimeS1 = machine!.getState('s1') as State<String, String>;
        final handler = runtimeS1.handlers['goto_s2']!.first;
        expect(handler.lca, isNotNull);
        expect(handler.lca!.id, equals('root'));
      },
    );

    test(
      'MachineBlueprint.compile() should pre-calculate LCAs for ChoiceState transitions',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .composite(id: 's1'),
              .composite(id: 's2'),
              .choice(
                id: 'choice',
                defaultTransition: .to(target: 's1'),
                options: [.to(target: 's2', guard: (e, d) => true)],
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);

        final runtimeChoice =
            machine!.getState('choice') as ChoiceState<String, String>;
        expect(runtimeChoice.defaultChoice.lca, isNotNull);
        expect(runtimeChoice.defaultChoice.lca!.id, equals('root'));
        expect(runtimeChoice.choiceOptions[0].lca, isNotNull);
        expect(runtimeChoice.choiceOptions[0].lca!.id, equals('root'));
      },
    );

    test(
      'MachineBlueprint.compile() should pre-calculate LCAs for ForkState transitions',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: CompositeBlueprint<String, String>(
            id: 'root',
            children: [
              ParallelBlueprint<String, String>(
                id: 'p1',
                children: [
                  CompositeBlueprint<String, String>(id: 's1'),
                  CompositeBlueprint<String, String>(id: 's2'),
                ],
              ),
              ForkBlueprint<String, String>(
                id: 'fork',
                transitions: [
                  .to(target: 's1'),
                  .to(target: 's2'),
                ],
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);

        final fork = machine!.getState('fork') as ForkState<String, String>;
        expect(fork.lca?.id, equals('root'));
        expect(fork.targetsLca?.id, 'p1');
      },
    );

    test('MachineBlueprint.compile() should resolve ForkState targets', () {
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p1',
          children: [
            .parallel(
              id: 'p1',
              children: [
                .composite(id: 's1'),
                .composite(id: 's2'),
              ],
            ),
            .fork(
              id: 'fork',
              transitions: [
                .to(target: 's1'),
                .to(target: 's2'),
              ],
            ),
          ],
        ),
      );
      final (machine, errors) = machineDef.compile();

      expect(errors, isEmpty);
      expect(machine, isNotNull);

      final fork = machine!.getState('fork') as ForkState<String, String>;
      expect(fork, isNotNull);
      expect(fork.children, hasLength(2));
    });

    test('MachineBlueprint.compile() should resolve ChoiceState targets', () {
      final machineDef = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'choice',
          children: [
            .composite(id: 's1'),
            .composite(id: 's2'),
            ChoiceBlueprint<String, String>(
              id: 'choice',
              defaultTransition: .to(target: 's1'),
              options: [.to(target: 's2', guard: (e, d) => true)],
            ),
          ],
        ),
      );
      final (machine, errors) = machineDef.compile();

      expect(errors, isEmpty);
      expect(machine, isNotNull);

      final runtimeChoice =
          machine!.getState('choice') as ChoiceState<String, String>;
      expect(runtimeChoice, isNotNull);
      expect(runtimeChoice.defaultChoice.target!.id, equals('s1'));
      expect(runtimeChoice.choiceOptions.length, equals(1));
      expect(runtimeChoice.choiceOptions[0].target!.id, equals('s2'));
    });

    test(
      'MachineBlueprint.compile() should return errors for missing fork target',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              ForkBlueprint<String, String>(
                id: 'fork',
                transitions: [.to(target: 'missing')],
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();

        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors,
          contains(
            isA<MissingStateError<String>>()
                .having((e) => e.id, 'id', 'missing')
                .having((e) => e.context, 'context', contains('fork branch')),
          ),
        );
      },
    );

    test(
      'MachineBlueprint.compile() should return errors for missing event handler target',
      () {
        final root = CompositeBlueprint<String, String>(
          id: 'root',
          on: {'event': .to(target: 'missing')},
        );
        final machineDef = MachineBlueprint<String, String>(root: root);
        final (machine, errors) = machineDef.compile();

        expect(machine, isNull);
        expect(errors, isNotEmpty);
        expect(
          errors,
          contains(
            isA<MissingStateError<String>>()
                .having((e) => e.id, 'id', 'missing')
                .having(
                  (e) => e.context,
                  'context',
                  contains('event handler "event"'),
                ),
          ),
        );
      },
    );

    test(
      'MachineBlueprint.compile() should return errors for missing choice targets',
      () {
        final machineDef = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            children: [
              .choice(
                id: 'choice',
                defaultTransition: .to(target: 'missing_default'),
                options: [.to(target: 'missing_option')],
              ),
            ],
          ),
        );
        final (machine, errors) = machineDef.compile();

        expect(machine, isNull);
        expect(errors.length, equals(2));
        expect(
          errors,
          contains(
            isA<MissingStateError<String>>()
                .having((e) => e.id, 'id', 'missing_default')
                .having(
                  (e) => e.message,
                  'message',
                  contains('missing_default'),
                ),
          ),
        );
        expect(
          errors,
          contains(
            isA<MissingStateError<String>>()
                .having((e) => e.id, 'id', 'missing_option')
                .having(
                  (e) => e.message,
                  'message',
                  contains('missing_option'),
                ),
          ),
        );
      },
    );
  });

  group('Initial State Validation', () {
    test('reports error when initial state is not found', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'InvalidMachine',
        root: .composite(
          id: 'root',
          initial: 'missing',
          children: [.composite(id: 'a')],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, hasLength(1));
      expect(errors.first, isA<MissingStateError<String>>());
      expect(
        errors.first.message,
        contains('Missing state "missing" in initial state of state "root"'),
      );
    });

    test('reports error when initial state is not a descendant', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'InvalidMachine',
        root: .composite(
          id: 'root',
          initial: 'sibling',
          children: [
            .composite(
              id: 'parent',
              initial: 'sibling', // Sibling is NOT a descendant of parent
              children: [.composite(id: 'child')],
            ),
            .composite(id: 'sibling'),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, hasLength(1));
      expect(errors.first, isA<InvalidInitialStateError<String>>());
      expect(
        errors.first.message,
        contains(
          'Initial state "sibling" is not a proper descendant of "parent"',
        ),
      );
    });

    test('reports error when initial state is itself', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'InvalidMachine',
        root: .composite(
          id: 'root',
          initial: 'root', // A state cannot be its own initial state
          children: [.composite(id: 'a')],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, hasLength(1));
      expect(errors.first, isA<InvalidInitialStateError<String>>());
      expect(
        errors.first.message,
        contains('Initial state "root" is not a proper descendant of "root"'),
      );
    });

    test('successfully compiles when initial state is a proper descendant', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'ValidMachine',
        root: .composite(
          id: 'root',
          initial: 'child',
          children: [
            .composite(
              id: 'parent',
              children: [.composite(id: 'child')],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(errors, isEmpty);
      expect(machine, isNotNull);
      expect(machine!.root.id, equals('root'));
    });
  });

  group('Orthogonal Region Transition Validation', () {
    test('rejects direct event transition between orthogonal regions', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1a',
                  children: [
                    .composite(
                      id: 'r1a',
                      on: {'go': .to(target: 'r2a')},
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

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(
        errors,
        contains(
          isA<TransitionError<String>>()
              .having((e) => e.baseId, 'baseId', 'r1a')
              .having((e) => e.targetId, 'targetId', 'r2a')
              .having(
                (e) => e.details,
                'details',
                'cannot transition directly between orthogonal regions of p',
              ),
        ),
      );
      expect(errors, hasLength(1));
    });

    test('rejects choice default transition targeting another region', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1a',
                  children: [
                    .composite(
                      id: 'r1a',
                      on: {'go': .to(target: 'c1')},
                    ),
                    .composite(id: 'r1b'),
                    .choice(
                      id: 'c1',
                      defaultTransition: .to(target: 'r2a'),
                      options: [.to(target: 'r1b', guard: (e, d) => false)],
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

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(
        errors,
        contains(
          isA<TransitionError<String>>()
              .having((e) => e.baseId, 'baseId', 'c1')
              .having((e) => e.targetId, 'targetId', 'r2a')
              .having(
                (e) => e.details,
                'details',
                'cannot transition directly between orthogonal regions of p',
              ),
        ),
      );
      expect(errors, hasLength(1));
    });

    test('rejects choice option transition targeting another region', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1a',
                  children: [
                    .composite(
                      id: 'r1a',
                      on: {'go': .to(target: 'c1')},
                    ),
                    .composite(id: 'r1b'),
                    .choice(
                      id: 'c1',
                      defaultTransition: .to(target: 'r1b'),
                      options: [.to(target: 'r2a', guard: (e, d) => true)],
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

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(
        errors,
        contains(
          isA<TransitionError<String>>()
              .having((e) => e.baseId, 'baseId', 'c1')
              .having((e) => e.targetId, 'targetId', 'r2a')
              .having(
                (e) => e.details,
                'details',
                'cannot transition directly between orthogonal regions of p',
              ),
        ),
      );
      expect(errors, hasLength(1));
    });

    test('rejects completion transition targeting another region', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'r1',
                  initial: 'r1sub',
                  children: [
                    .composite(
                      id: 'r1sub',
                      initial: 'r1sub_done',
                      completion: [.to(target: 'r2a')],
                      children: [.finish(id: 'r1sub_done')],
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

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(
        errors,
        contains(
          isA<TransitionError<String>>()
              .having((e) => e.baseId, 'baseId', 'r1sub')
              .having((e) => e.targetId, 'targetId', 'r2a')
              .having(
                (e) => e.details,
                'details',
                'cannot transition directly between orthogonal regions of p',
              ),
        ),
      );
      expect(errors, hasLength(1));
    });

    test(
      'allows intra-region, explicit exit/entry, and parent-child transitions',
      () {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'outside',
            children: [
              .composite(
                id: 'outside',
                on: {'enter_r1a': .to(target: 'r1a')},
              ),
              .parallel(
                id: 'p',
                on: {
                  'to_r1a_local': .to(target: 'r1a', kind: .local),
                  'to_r1a_ext': .to(target: 'r1a', kind: .external),
                  'self_p': .to(target: 'p', kind: .external),
                },
                children: [
                  .composite(
                    id: 'r1',
                    initial: 'r1a',
                    on: {
                      'self_r1': .to(target: 'r1', kind: .external),
                      'down_r1': .to(target: 'r1a', kind: .external),
                    },
                    children: [
                      .composite(
                        id: 'r1a',
                        on: {
                          'intra': .to(target: 'r1b'),
                          'exit': .to(target: 'outside'),
                          'to_p_local': .to(target: 'p', kind: .local),
                          'to_p_ext': .to(target: 'p', kind: .external),
                          'up_r1': .to(target: 'r1', kind: .external),
                        },
                      ),
                      .composite(id: 'r1b'),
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

        final (machine, errors) = blueprint.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);
      },
    );
  });

  group('ParallelBlueprint direct child validation', () {
    test('rejects direct ChoiceBlueprint under ParallelBlueprint', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .composite(id: 'outside'),
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1'),
                .choice(
                  id: 'c',
                  defaultTransition: .to(target: 'outside'),
                ),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, [_isInvalidRegionError('c', 'p')]);
    });

    test('rejects direct ForkBlueprint under ParallelBlueprint', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1'),
                .composite(id: 'r2'),
                .fork(
                  id: 'f',
                  transitions: [
                    .to(target: 'r1'),
                    .to(target: 'r2'),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, [_isInvalidRegionError('f', 'p')]);
    });

    test('rejects direct TerminateBlueprint under ParallelBlueprint', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1'),
                .terminate(id: 't'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, [_isInvalidRegionError('t', 'p')]);
    });

    test('rejects direct FinalBlueprint under ParallelBlueprint', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1'),
                .finish(id: 'done'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, [_isInvalidRegionError('done', 'p')]);
    });

    test('reports all invalid direct children including nested parallel', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .parallel(
          id: 'p',
          children: [
            .terminate(id: 't'),
            .parallel(
              id: 'p_inner',
              children: [
                .composite(id: 'r1'),
                .finish(id: 'end'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();

      expect(machine, isNull);
      expect(errors, [
        _isInvalidRegionError('t', 'p'),
        _isInvalidRegionError('end', 'p_inner'),
      ]);
    });

    test(
      'allows CompositeBlueprint and nested ParallelBlueprint direct children',
      () {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [
              .parallel(
                id: 'p',
                children: [
                  .composite(id: 'r1'),
                  .parallel(
                    id: 'p_nested',
                    children: [
                      .composite(id: 'r2'),
                      .composite(id: 'r3'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);
      },
    );

    test(
      'allows Choice, Fork, Terminate, and Final inside CompositeBlueprint regions',
      () {
        final blueprint = MachineBlueprint<String, String>(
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
                        on: {
                          'choose': .to(target: 'c1'),
                          'fork': .to(target: 'f1'),
                          'stop': .to(target: 't1'),
                          'done': .to(target: 'end1'),
                        },
                      ),
                      .choice(
                        id: 'c1',
                        defaultTransition: .to(target: 's1'),
                      ),
                      .fork(
                        id: 'f1',
                        transitions: [
                          .to(target: 'nr1'),
                          .to(target: 'nr2'),
                        ],
                      ),
                      .parallel(
                        id: 'nested_p',
                        children: [
                          .composite(id: 'nr1'),
                          .composite(id: 'nr2'),
                        ],
                      ),
                      .terminate(id: 't1'),
                      .finish(id: 'end1'),
                    ],
                  ),
                  .composite(id: 'r2'),
                ],
              ),
            ],
          ),
        );

        final (machine, errors) = blueprint.compile();

        expect(errors, isEmpty);
        expect(machine, isNotNull);
      },
    );

    test(
      'rejects empty ParallelBlueprint with InvalidRegionError and null childId',
      () {
        final blueprint = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'p',
            children: [.parallel(id: 'p', children: [])],
          ),
        );

        final (machine, errors) = blueprint.compile();

        expect(machine, isNull);
        expect(errors, hasLength(1));
        expect(
          errors,
          contains(
            isA<InvalidRegionError<String>>()
                .having((e) => e.childId, 'childId', isNull)
                .having((e) => e.parallelId, 'parallelId', 'p')
                .having(
                  (e) => e.message,
                  'message',
                  'Parallel state "p" must have at least one region',
                ),
          ),
        );
      },
    );
  });

  group('Public barrel ValidationError exhaustiveness', () {
    test('matches all sealed ValidationError subclasses exhaustively', () {
      final errors = <ValidationError>[
        DuplicateStateIdError('a'),
        MissingStateError('missing', 'root', 'transition target'),
        ForkValidationError('fork', 'invalid target'),
        TransitionError('root', 'p', 'cannot target parallel state'),
        InvalidInitialStateError('a', 'root'),
        InvalidRegionError('c', 'p'),
        InvalidRootError(),
        UnknownDefinitionTypeError(String, 'x'),
      ];

      expect(
        [for (final error in errors) _describeValidationError(error)],
        [
          'duplicate:a',
          'missing:missing:root:transition target',
          'fork:fork:invalid target',
          'transition:root->p:cannot target parallel state',
          'initial:a:root',
          'invalid-region:c:p',
          'invalid-root',
          'unknown:String:x',
        ],
      );
    });

    test('compile emits TransitionError matched via public barrel', () {
      final blueprint = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          on: {'go': .to(target: 'p', history: .shallow)},
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(id: 'r1'),
                .composite(id: 'r2'),
              ],
            ),
          ],
        ),
      );

      final (machine, errors) = blueprint.compile();
      expect(machine, isNull);
      expect(errors, hasLength(1));
      expect(
        _describeValidationError(errors.single),
        'transition:root->p:cannot target parallel state with shallow history',
      );
      expect(
        '${errors.single}',
        'ValidationError: Transition "root -> p" validation failed: '
            'cannot target parallel state with shallow history',
      );
    });
  });
}
