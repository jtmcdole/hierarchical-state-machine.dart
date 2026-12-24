part of '../machine.dart';

/// Base class for validation errors.
sealed class ValidationError {
  /// A human-readable message describing the error.
  final String message;

  /// Creates a new [ValidationError] with the specified message.
  ValidationError(this.message);

  @override
  String toString() => 'ValidationError: $message';
}

/// Thrown when multiple states share the same ID.
final class DuplicateStateIdError<S> extends ValidationError {
  /// The identifier that was duplicated.
  final S id;

  /// Thrown when multiple states share the same ID.
  DuplicateStateIdError(this.id) : super('Duplicate state ID found: $id');
}

/// Thrown when a transition or initial state targets a non-existent state.
final class MissingStateError<S> extends ValidationError {
  /// The identifier of the missing state.
  final S id;

  /// The identifier of the state containing the invalid target.
  final S sourceId;

  /// A string describing the context of the missing state (e.g. 'initial state').
  final String context;

  /// Thrown when a transition or initial state targets a non-existent state.
  MissingStateError(this.id, this.sourceId, this.context)
    : super('Missing state "$id" in $context of state "$sourceId"');
}

/// Thrown when a ForkState fails structural validation.
final class ForkValidationError<S> extends ValidationError {
  /// The identifier of the invalid fork state.
  final S forkId;

  /// Additional details about the validation failure.
  final String details;

  /// Thrown when a ForkState fails structural validation.
  ForkValidationError(this.forkId, this.details)
    : super('ForkState "$forkId" validation failed: $details');
}

/// Thrown when a JoinState fails structural validation.
final class JoinValidationError<S> extends ValidationError {
  /// The identifier of the invalid join state.
  final S joinId;

  /// Additional details about the validation failure.
  final String details;

  /// Thrown when a JoinState fails structural validation.
  JoinValidationError(this.joinId, this.details)
    : super('JoinState "$joinId" validation failed: $details');
}

/// Thrown when a transition configuration is invalid.
final class TransitionError<S> extends ValidationError {
  /// The identifier of the source state.
  final S baseId;

  /// The identifier of the target state, or `null` when a target was omitted.
  final S? targetId;

  /// Additional details about the validation failure.
  final String details;

  /// Thrown when a transition configuration is invalid.
  TransitionError(this.baseId, this.targetId, this.details)
    : super(
        targetId == null
            ? 'Transition from "$baseId" validation failed: $details'
            : 'Transition "$baseId -> $targetId" validation failed: $details',
      );
}

/// Thrown when an initial state is not a proper descendant of its parent state.
final class InvalidInitialStateError<S> extends ValidationError {
  /// The identifier of the invalid initial state.
  final S initialStateId;

  /// The identifier of the parent state.
  final S parentId;

  /// Thrown when an initial state is not a proper descendant of its parent state.
  InvalidInitialStateError(this.initialStateId, this.parentId)
    : super(
        'Initial state "$initialStateId" is not a proper descendant of "$parentId"',
      );
}

/// Thrown when a [ParallelBlueprint] has no regions or a direct child that is
/// not a composite or parallel region.
final class InvalidRegionError<S> extends ValidationError {
  /// The identifier of the invalid direct child, or `null` when the parallel
  /// state has no regions.
  final S? childId;

  /// The identifier of the enclosing parallel state.
  final S parallelId;

  /// Thrown when a [ParallelBlueprint] has no regions, a direct child that is
  /// not a composite or parallel region, or an invalid region configuration
  /// such as a `defer` set on a composite or parallel region container.
  InvalidRegionError(this.childId, this.parallelId, [String? message])
    : super(
        message ??
            (childId == null
                ? 'Parallel state "$parallelId" must have at least one region'
                : 'Direct child "$childId" of parallel state "$parallelId" '
                      'must be a composite or parallel region'),
      );
}

/// Thrown when the root state is not a composite or parallel state.
final class InvalidRootError extends ValidationError {
  /// Thrown when the root state is not a composite or parallel state.
  InvalidRootError() : super('Root must be a State or ParallelState');
}

/// Thrown when an `EntryPoint` or `ExitPoint` border pseudostate fails
/// static PSSM validation during compilation.
final class BorderPointValidationError<S> extends ValidationError {
  /// The identifier of the state declaring or referencing the invalid border
  /// point.
  final S ownerId;

  /// The border port identifier involved in the error, if any.
  final Enum? port;

  /// Additional details about the validation failure.
  final String details;

  /// Creates a [BorderPointValidationError] for [ownerId] and optional [port].
  BorderPointValidationError(this.ownerId, this.port, this.details)
    : super(
        port == null
            ? 'BorderPoint on "$ownerId" validation failed: $details'
            : 'BorderPoint "$ownerId::${port.name}" validation failed: $details',
      );
}
