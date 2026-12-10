import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

void main() {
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
}
