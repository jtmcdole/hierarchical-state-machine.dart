part of '../machine.dart';

/// Validates and wires first-class [EntryPointState] border pseudostates
/// directly on their owning [State] / [ParallelState] instances per OMG PSSM
/// v1.0 §8.5.7.2.
final class _BorderPointCompiler<S, E> {
  final Machine<S, E> machine;
  final Map<S, BaseState<S, E>> statesMap;
  final Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState;
  final List<ValidationError> errors;

  final List<_DeclaredBorder<S, E>> _entryDecls = [];

  _BorderPointCompiler({
    required this.machine,
    required this.statesMap,
    required this.defToState,
    required this.errors,
  });

  /// Creates all declared [EntryPointState] objects on their owning [State] /
  /// [ParallelState] instances and validates ownership before transition
  /// wiring begins.
  void registerDeclarations(BasicBlueprint<S, E> root) {
    _collectDeclarations(root);
    if (_entryDecls.isNotEmpty) {
      machine._hasStaticPseudostates = true;
    }
  }

  /// Wires outgoing branches of all declared entry points and validates
  /// lineage, history, and orthogonal region cardinality.
  void wireBorderBranches() {
    for (final decl in _entryDecls) {
      _wireEntryPoint(decl);
    }
  }

  /// Checks for pure border/pseudostate cycles after all state transitions
  /// have been resolved.
  void finalize() {
    _detectBorderCycles();
  }

  void _collectDeclarations(BasicBlueprint<S, E> def) {
    switch (def) {
      case CompositeBlueprint<S, E>(:final children, :final entryPoints):
        if (defToState[def] case final State<S, E> owner) {
          _registerOwnerEntries(
            owner,
            isLeaf: children.isEmpty,
            entryPoints: entryPoints,
          );
        }
        for (final child in children) {
          _collectDeclarations(child);
        }
      case ParallelBlueprint<S, E>(:final children, :final entryPoints):
        if (defToState[def] case final State<S, E> owner) {
          _registerOwnerEntries(owner, isLeaf: false, entryPoints: entryPoints);
        }
        for (final child in children) {
          _collectDeclarations(child);
        }
      case ChoiceBlueprint<S, E>() ||
          JunctionBlueprint<S, E>() ||
          ForkBlueprint<S, E>() ||
          JoinBlueprint<S, E>() ||
          FinalBlueprint<S, E>() ||
          TerminateBlueprint<S, E>():
        break;
    }
  }

  void _registerOwnerEntries(
    State<S, E> owner, {
    required bool isLeaf,
    required Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
  }) {
    if (isLeaf && entryPoints.isNotEmpty) {
      for (final port in entryPoints.keys) {
        errors.add(
          BorderPointValidationError<S>(
            owner.id,
            port,
            'Simple leaf state "${owner.id}" cannot declare EntryPoint '
            '"${port.name}".',
          ),
        );
      }
      return;
    }
    final seenKeys = <String>{};
    for (final MapEntry(key: port, value: spec) in entryPoints.entries) {
      final key = '${port.runtimeType}.${port.name}';
      if (!seenKeys.add(key)) {
        errors.add(
          BorderPointValidationError<S>(
            owner.id,
            port,
            'Entry points on state "${owner.id}" have colliding storage keys '
            '("$key"); rename one of the port enums or values so border '
            'labels are unambiguous (UML 2.5.1 §14.2.4.8).',
          ),
        );
        continue;
      }
      final state = EntryPointState<S, E>(
        owner: owner,
        port: port,
        isDefaultEntry: spec.isDefaultEntry,
      );
      owner._entryPoints[port] = state;
      _entryDecls.add(_DeclaredBorder(owner, port, spec, entryState: state));
    }
  }

  void _wireEntryPoint(_DeclaredBorder<S, E> decl) {
    final entryState = decl.entryState;
    if (decl.spec.isDefaultEntry) return;

    final branches = _extractBranches(decl);
    if (branches == null) return;

    final seenRegions = <State<S, E>>{};
    for (final branch in branches) {
      final resolved = _resolveEntryOutgoingBranch(decl, branch);
      if (resolved == null) continue;
      if (decl.owner case final ParallelState<S, E> parallel) {
        if (!_trackParallelEntryRegion(decl, parallel, resolved, seenRegions)) {
          continue;
        }
      }
      entryState.branches.add(resolved);
    }
  }

  List<BorderTransitionBlueprint<S, E>>? _extractBranches(
    _DeclaredBorder<S, E> decl,
  ) {
    final branches = [...decl.spec.branches];
    if (branches.isEmpty) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint must declare at least one outgoing transition branch.',
        ),
      );
      return null;
    }
    for (final branch in branches) {
      if (branch.isDefaultEntry) {
        errors.add(
          BorderPointValidationError<S>(
            decl.owner.id,
            decl.port,
            'BorderTransitionBlueprint.defaultEntry() cannot be nested inside '
            '.any([...]).',
          ),
        );
        return null;
      }
    }
    return branches;
  }

  EventHandler<S, E>? _resolveEntryOutgoingBranch(
    _DeclaredBorder<S, E> decl,
    BorderTransitionBlueprint<S, E> branch,
  ) {
    if (!_validateBorderBranchArgs(decl, branch)) return null;

    final BaseState<S, E>? target;
    if (branch.entry case final entryPort?) {
      target = _lookupEntryPoint(decl.owner, branch.target as S, entryPort);
    } else {
      target = _resolvePlainTarget(
        decl.owner,
        branch.target as S,
        'entry point',
      );
    }
    if (target == null) return null;

    if (!_validateEntryTargetLineage(decl, target)) return null;
    if (!_rejectUserJoinTarget(decl, target)) return null;

    final requestedKind = branch.kind ?? .local;
    final effectiveKind = _effectiveKind(decl.owner, target, requestedKind);
    final lca = _resolveLca(decl.owner, target, effectiveKind);
    _validateParallelHistory(
      decl.owner,
      target,
      branch.history,
      errors,
      prefix: 'entry point transition',
    );
    _validateOrthogonalTransition(decl.owner, target, lca, errors);

    return EventHandler<S, E>(
      target: target,
      guard: branch.guard,
      action: branch.action,
      kind: effectiveKind,
      history: branch.history,
    )..lca = lca;
  }

  bool _validateBorderBranchArgs(
    _DeclaredBorder<S, E> decl,
    BorderTransitionBlueprint<S, E> branch,
  ) {
    if (branch.kind == .external) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint outgoing branch cannot specify TransitionKind.external '
          '(UML 2.5.1 §14.2.4.9: outgoing transitions from an entry point '
          'penetrate locally into the owning state).',
        ),
      );
      return false;
    }
    if (branch.entry != null && branch.target == null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint branch specifying entry must also specify target.',
        ),
      );
      return false;
    }
    if (branch.target == null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint branch must specify a target state or entry port.',
        ),
      );
      return false;
    }
    if (branch.entry != null && branch.history != .none) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint branch targeting another border port cannot specify '
          'history; place history on the final outgoing border branch instead.',
        ),
      );
      return false;
    }
    return true;
  }

  BaseState<S, E>? _resolvePlainTarget(
    State<S, E> owner,
    S targetId,
    String context,
  ) {
    final target = statesMap[targetId];
    if (target == null) {
      errors.add(MissingStateError<S>(targetId, owner.id, context));
    }
    return target;
  }

  bool _validateEntryTargetLineage(
    _DeclaredBorder<S, E> decl,
    BaseState<S, E> target,
  ) {
    final valid = switch (target) {
      EntryPointState<S, E>(:final owner) => owner.isDescendantOf(decl.owner),
      _ => target.isDescendantOf(decl.owner),
    };
    if (!valid) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint outgoing branch must target a vertex inside '
          '"${decl.owner.id}", found "${target.id}".',
        ),
      );
    }
    return valid;
  }

  bool _rejectUserJoinTarget(
    _DeclaredBorder<S, E> decl,
    BaseState<S, E> target,
  ) {
    if (target is! JoinState<S, E>) return true;
    errors.add(
      JoinValidationError<S>(
        target.id,
        'Border point "${decl.owner.id}::${decl.port.name}" cannot target '
        'JoinState "${target.id}"; joins only accept unguarded completion '
        'transitions.',
      ),
    );
    return false;
  }

  bool _trackParallelEntryRegion(
    _DeclaredBorder<S, E> decl,
    ParallelState<S, E> parallel,
    EventHandler<S, E> resolved,
    Set<State<S, E>> seenRegions,
  ) {
    final target = resolved.target!;
    final region = target.path.length > parallel.path.length
        ? target.path[parallel.path.length]
        : null;
    if (region is! State<S, E>) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'ParallelState EntryPoint branch must target a vertex inside an '
          'orthogonal region of "${parallel.id}".',
        ),
      );
      return false;
    }
    if (!seenRegions.add(region)) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'ParallelState EntryPoint cannot target the same orthogonal region '
          '"${region.id}" more than once.',
        ),
      );
      return false;
    }
    return true;
  }

  /// Rejects `TransitionKind.local` when [source] targets an [EntryPointState]
  /// on itself or an enclosing ancestor (UML 2.5.1 §14.2.4.9).
  void validateEntryTransitionKind(
    BaseState<S, E> source,
    EntryPointState<S, E> target,
    TransitionKind kind,
  ) {
    if (kind != .local) return;
    if (!identical(source, target.owner) &&
        !target.owner.isAncestorOf(source)) {
      return;
    }
    errors.add(
      BorderPointValidationError<S>(
        target.owner.id,
        target.port,
        'Transition from "${source.id}" to EntryPoint "${target.debugLabel}" '
        'cannot use TransitionKind.local (UML 2.5.1 §14.2.4.9: local '
        'transitions cannot terminate on an entry point); specify '
        'TransitionKind.external instead.',
      ),
    );
  }

  /// Resolves an incoming transition from [source] referencing an [entry] port.
  EntryPointState<S, E>? resolveIncomingTarget(
    BaseState<S, E> source, {
    required S? targetId,
    required Enum? entry,
    Enum? exit,
    required S? explicitOwner,
    required HistoryType history,
  }) {
    if (entry == null) return null;
    if (targetId == null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Transition targeting entry point "${entry.name}" must specify target.',
        ),
      );
      return null;
    }
    if (explicitOwner != null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Transition targeting entry point "${entry.name}" cannot specify '
          'owner.',
        ),
      );
      return null;
    }
    if (history != .none) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Incoming transition targeting a border point cannot specify '
          'history ($history); place history on the outgoing border branch '
          'instead.',
        ),
      );
      return null;
    }

    final entryState = _lookupEntryPoint(source, targetId, entry);
    if (entryState == null) return null;
    if (source.isDescendantOf(entryState.owner)) {
      errors.add(
        BorderPointValidationError<S>(
          entryState.owner.id,
          entry,
          'Incoming transition to EntryPoint "${entryState.owner.id}::'
          '${entry.name}" must originate outside "${entryState.owner.id}", '
          'found source "${source.id}".',
        ),
      );
      return null;
    }
    return entryState;
  }

  EntryPointState<S, E>? _lookupEntryPoint(
    BaseState<S, E> source,
    S ownerId,
    Enum port,
  ) {
    final targetState = statesMap[ownerId];
    if (targetState == null) {
      errors.add(MissingStateError<S>(ownerId, source.id, 'entry point owner'));
      return null;
    }
    if (targetState is! State<S, E>) {
      errors.add(
        BorderPointValidationError<S>(
          ownerId,
          port,
          'State "$ownerId" is not a composite or parallel state and cannot '
          'declare EntryPoint "${port.name}".',
        ),
      );
      return null;
    }
    final entryState = targetState._entryPoints[port];
    if (entryState == null) {
      errors.add(
        BorderPointValidationError<S>(
          ownerId,
          port,
          'EntryPoint "${port.name}" is not declared on state "$ownerId".',
        ),
      );
      return null;
    }
    return entryState;
  }

  void _detectBorderCycles() {
    if (_entryDecls.isEmpty) return;

    final graph = _buildBorderCycleGraph();
    final visited = Set<BaseState<S, E>>.identity();
    final inStack = Set<BaseState<S, E>>.identity();
    final stack = <BaseState<S, E>>[];
    final reported = Set<BaseState<S, E>>.identity();

    for (final node in graph.keys) {
      if (!visited.contains(node)) {
        _dfsBorderCycles(node, graph, visited, inStack, stack, reported);
      }
    }
  }

  Map<BaseState<S, E>, List<BaseState<S, E>>> _buildBorderCycleGraph() {
    final graph = Map<BaseState<S, E>, List<BaseState<S, E>>>.identity();
    for (final decl in _entryDecls) {
      final node = decl.entryState;
      graph[node] = [for (final b in node.branches) ?b.target];
    }
    for (final state in statesMap.values) {
      final targets = _pseudostateRuntimeTargets(state);
      if (targets != null) {
        graph[state] = targets;
      }
    }
    return graph;
  }

  List<BaseState<S, E>>? _pseudostateRuntimeTargets(BaseState<S, E> state) =>
      switch (state) {
        JunctionState<S, E>() => [
          for (final b in state.branches) ?b.target,
          ?state.defaultBranch?.target,
        ],
        ChoiceState<S, E>() => [
          for (final b in state.choiceOptions) ?b.target,
          ?state.defaultChoice?.target,
        ],
        ForkState<S, E>() => [for (final b in state.children) b.target],
        JoinState<S, E>() => [
          for (final b in state.outgoing) ?b.target,
          ?state.defaultOutgoing?.target,
        ],
        _ => null,
      };

  void _dfsBorderCycles(
    BaseState<S, E> current,
    Map<BaseState<S, E>, List<BaseState<S, E>>> graph,
    Set<BaseState<S, E>> visited,
    Set<BaseState<S, E>> inStack,
    List<BaseState<S, E>> stack,
    Set<BaseState<S, E>> reported,
  ) {
    visited.add(current);
    inStack.add(current);
    stack.add(current);

    if (graph[current] case final neighbors?) {
      for (final next in neighbors) {
        if (!graph.containsKey(next)) continue;
        if (inStack.contains(next)) {
          _reportCycleIfContainsBorder(stack, next, reported);
        } else if (!visited.contains(next)) {
          _dfsBorderCycles(next, graph, visited, inStack, stack, reported);
        }
      }
    }

    stack.removeLast();
    inStack.remove(current);
  }

  void _reportCycleIfContainsBorder(
    List<BaseState<S, E>> stack,
    BaseState<S, E> cycleStart,
    Set<BaseState<S, E>> reported,
  ) {
    final slice = stack.sublist(stack.indexOf(cycleStart));
    EntryPointState<S, E>? borderNode;
    for (final node in slice) {
      if (node is EntryPointState<S, E>) {
        borderNode = node;
        break;
      }
    }
    if (borderNode == null || !reported.add(borderNode)) return;
    errors.add(
      BorderPointValidationError<S>(
        borderNode.id,
        borderNode.port,
        'Border point cycle detected involving "$borderNode" without passing '
        'through an active state.',
      ),
    );
  }
}

final class _DeclaredBorder<S, E> {
  final State<S, E> owner;
  final Enum port;
  final BorderTransitionBlueprint<S, E> spec;
  final EntryPointState<S, E> entryState;

  const _DeclaredBorder(
    this.owner,
    this.port,
    this.spec, {
    required this.entryState,
  });
}
