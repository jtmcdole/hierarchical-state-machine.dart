part of '../machine.dart';

/// A pseudo-state that represents a decision point in the state machine.
///
/// Choice handlers provide developers with a many-to-many transition mechanism,
/// enabling evaluative branching logic based on guards.
///
/// When entered, the ChoiceState evaluates its completion handlers in order,
/// taking the first whose guard evaluates to true. If none match, it takes the
/// default completion handler.
///
/// Choice states cannot have event handlers or children.
///
/// > [!IMPORTANT] Choice states may be the target of completions and thus carry
/// > no event or data.
final class ChoiceState<S, E> extends BaseState<S, E> {
  /// The transition to take if none of the [choiceOptions] guards evaluate to true.
  EventHandler<S, E>? defaultChoice;

  /// List of choice handlers that have guards.
  ///
  /// Choice Pseudo-States do not have "triggers", hence the simple list.
  final List<EventHandler<S, E>> choiceOptions = [];

  /// Choice states are transient and never "active" in a resting sense.
  @override
  bool get isActive => false;

  /// Creates a new [ChoiceState] with the specified configuration.
  ChoiceState(super.id, super.hsm, {super.parent});

  @override
  void _enter(
    List<BaseState<S, E>> path,
    int index, {
    EventData<E>? eventData,
    // ignore: unused_element_parameter
    HistoryType history = .none,
  }) {
    // Evaluate guarded choice transitions in declaration order; fall back to
    // defaultChoice if no guard passes.
    BaseState<S, E>? deadEndTarget;
    for (final handler in choiceOptions) {
      final guardPassed =
          handler.guard?.call(eventData?.event, eventData?.data) ?? true;
      // Stop immediately if a guard called stop() so later guards and
      // defaultChoice do not run.
      if (!hsm.isRunning) return;
      if (!guardPassed) continue;

      final target = handler.target!;
      final resolution = _resolveStaticTransition(
        this,
        target,
        handler.kind,
        handler.history,
        eventData,
        startIndex: handler.lca?.path.length ?? 0,
      );
      if (!hsm.isRunning) return;
      if (resolution == null) {
        deadEndTarget ??= target;
        continue;
      }

      hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
      _executeResolvedTransition(
        target,
        resolution,
        eventData: eventData,
        action: handler.action,
        kind: handler.kind,
        history: handler.history,
        lca: handler.lca,
      );
      return;
    }

    if (deadEndTarget != null) {
      throw StateError(
        'ChoiceState($id) matched a guarded transition to $deadEndTarget, '
        'but a downstream JunctionBlueprint or border point had no passing '
        'guard or defaultTransition after the source state already exited. Add '
        'a defaultTransition to the downstream junction, or use a '
        'JunctionBlueprint instead of ChoiceBlueprint for static lookahead.',
      );
    }

    final fallback = defaultChoice!;
    final defaultTarget = fallback.target!;
    final resolution = _resolveStaticTransition(
      this,
      defaultTarget,
      fallback.kind,
      fallback.history,
      eventData,
      startIndex: fallback.lca?.path.length ?? 0,
    );
    if (!hsm.isRunning) return;
    if (resolution == null) {
      throw StateError(
        'ChoiceState($id) defaultTransition to $defaultTarget could not reach a '
        'valid state because a downstream JunctionBlueprint or border point '
        'had no passing guard or defaultTransition after the source state '
        'already exited. Add a defaultTransition to the downstream junction, '
        'or use a JunctionBlueprint instead of ChoiceBlueprint for static '
        'lookahead.',
      );
    }

    hsm._notifyInternalTransition(this, eventData?.event, eventData?.data);
    _executeResolvedTransition(
      defaultTarget,
      resolution,
      eventData: eventData,
      action: fallback.action,
      kind: fallback.kind,
      history: fallback.history,
      lca: fallback.lca,
    );
  }
}
