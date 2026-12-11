import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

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
