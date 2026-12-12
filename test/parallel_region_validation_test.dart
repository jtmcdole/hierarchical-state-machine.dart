import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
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

void main() {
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
}
