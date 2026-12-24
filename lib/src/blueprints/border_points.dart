part of '../machine.dart';

/// Validates and wires first-class [EntryPointState] and [ExitPointState]
/// border pseudostates directly on their owning [State] / [ParallelState]
/// instances per OMG PSSM v1.0 §8.5.7.2.
final class _BorderPointCompiler<S, E> {
  final Machine<S, E> machine;
  final Map<S, BaseState<S, E>> statesMap;
  final Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState;
  final List<ValidationError> errors;

  final List<_DeclaredBorder<S, E>> _entryDecls = [];
  final List<_DeclaredBorder<S, E>> _exitDecls = [];
  final Map<ExitPointState<S, E>, List<BaseState<S, E>>> _incomingToExit = {};
  final Set<ExitPointState<S, E>> _directReachableExits = {};
  final List<(ExitPointState<S, E>, ExitPointState<S, E>)> _exitChains = [];

  _BorderPointCompiler({
    required this.machine,
    required this.statesMap,
    required this.defToState,
    required this.errors,
  });

  /// Pass 2a: Creates all declared [EntryPointState] and [ExitPointState]
  /// objects on their owning [State] / [ParallelState] instances and validates
  /// ownership before transition wiring begins.
  void registerDeclarations(BasicBlueprint<S, E> root) {
    _collectDeclarations(root);
    if (_entryDecls.isNotEmpty || _exitDecls.isNotEmpty) {
      machine._hasStaticPseudostates = true;
    }
  }

  /// Pass 2b: Wires outgoing branches of all declared border points after
  /// state creation, validates lineage / orthogonal cardinality, and prepares
  /// them for transition resolution.
  void wireBorderBranches() {
    for (final decl in _entryDecls) {
      _wireEntryPoint(decl);
    }
    for (final decl in _exitDecls) {
      _wireExitPoint(decl);
    }
  }

  /// Pass 4: Finalizes orthogonal exit-point synchronization barriers and
  /// checks for pure border/pseudostate cycles after all state transitions
  /// have been resolved.
  void finalize() {
    _finalizeExitBarriers();
    _detectBorderCycles();
    _validateJunctionExitSources();
  }

  void _collectDeclarations(BasicBlueprint<S, E> def) {
    switch (def) {
      case CompositeBlueprint<S, E>(
        :final children,
        :final entryPoints,
        :final exitPoints,
      ):
        if (defToState[def] case final State<S, E> owner) {
          _registerOwnerBorders(
            owner,
            isLeaf: children.isEmpty,
            entryPoints: entryPoints,
            exitPoints: exitPoints,
          );
        }
        for (final child in children) {
          _collectDeclarations(child);
        }
      case ParallelBlueprint<S, E>(
        :final children,
        :final entryPoints,
        :final exitPoints,
      ):
        if (defToState[def] case final State<S, E> owner) {
          _registerOwnerBorders(
            owner,
            isLeaf: false,
            entryPoints: entryPoints,
            exitPoints: exitPoints,
          );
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

  void _registerOwnerBorders(
    State<S, E> owner, {
    required bool isLeaf,
    required Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    required Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
  }) {
    if (isLeaf && (entryPoints.isNotEmpty || exitPoints.isNotEmpty)) {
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
      for (final port in exitPoints.keys) {
        errors.add(
          BorderPointValidationError<S>(
            owner.id,
            port,
            'Simple leaf state "${owner.id}" cannot declare ExitPoint '
            '"${port.name}".',
          ),
        );
      }
      return;
    }
    final seenEntryKeys = <String>{};
    for (final MapEntry(key: port, value: spec) in entryPoints.entries) {
      if (!_recordUniqueBorderKey(owner, port, seenEntryKeys, 'Entry')) {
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
    final seenExitKeys = <String>{};
    for (final MapEntry(key: port, value: spec) in exitPoints.entries) {
      if (!_recordUniqueBorderKey(owner, port, seenExitKeys, 'Exit')) {
        continue;
      }
      final state = ExitPointState<S, E>(owner: owner, port: port);
      owner._exitPoints[port] = state;
      _exitDecls.add(_DeclaredBorder(owner, port, spec, exitState: state));
    }
  }

  bool _recordUniqueBorderKey(
    State<S, E> owner,
    Enum port,
    Set<String> seenKeys,
    String kindLabel,
  ) {
    final key = '${port.runtimeType}.${port.name}';
    if (seenKeys.add(key)) return true;
    errors.add(
      BorderPointValidationError<S>(
        owner.id,
        port,
        '$kindLabel points on state "${owner.id}" have colliding storage keys '
        '("$key"); rename one of the port enums or values so persisted '
        'barrier keys and debug labels are unambiguous (UML 2.5.1 §14.2.4.8).',
      ),
    );
    return false;
  }

  void _wireEntryPoint(_DeclaredBorder<S, E> decl) {
    final entryState = decl.entryState!;
    if (decl.spec.isDefaultEntry) return;

    final branches = _extractBranches(decl, isEntry: true);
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

  void _wireExitPoint(_DeclaredBorder<S, E> decl) {
    final exitState = decl.exitState!;
    if (decl.spec.isDefaultEntry) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'BorderTransitionBlueprint.defaultEntry() is only valid on '
          'EntryPoint declarations, not ExitPoint.',
        ),
      );
      return;
    }

    final branches = _extractBranches(decl, isEntry: false);
    if (branches == null) return;

    for (final branch in branches) {
      final resolved = _resolveExitOutgoingBranch(decl, branch);
      if (resolved == null) continue;
      if (resolved.target case final ExitPointState<S, E> outerExit) {
        _exitChains.add((exitState, outerExit));
      }
      exitState.branches.add(resolved);
    }
  }

  List<BorderTransitionBlueprint<S, E>>? _extractBranches(
    _DeclaredBorder<S, E> decl, {
    required bool isEntry,
  }) {
    final kindLabel = isEntry ? 'EntryPoint' : 'ExitPoint';
    final branches = [...decl.spec.branches];
    if (branches.isEmpty) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel must declare at least one outgoing transition branch.',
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
      return null;
    }
    if (!_validateBorderBranchArgs(decl, branch, isEntry: true)) return null;

    final BaseState<S, E>? target;
    if (branch.entry != null || branch.exit != null) {
      target = _resolveOutgoingBorderRef(
        decl.owner,
        branch,
        isEntryOwner: true,
      );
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

  EventHandler<S, E>? _resolveExitOutgoingBranch(
    _DeclaredBorder<S, E> decl,
    BorderTransitionBlueprint<S, E> branch,
  ) {
    if (!_validateBorderBranchArgs(decl, branch, isEntry: false)) return null;

    final BaseState<S, E>? target;
    if (branch.entry != null || branch.exit != null) {
      target = _resolveOutgoingBorderRef(
        decl.owner,
        branch,
        isEntryOwner: false,
      );
    } else {
      target = _resolvePlainTarget(
        decl.owner,
        branch.target as S,
        'exit point',
      );
    }
    if (target == null) return null;

    if (!_validateExitTargetLineage(decl, target, branch.kind)) return null;
    if (!_rejectUserJoinTarget(decl, target)) return null;

    var requestedKind = branch.kind ?? .external;
    // MD-01: Exiting a direct region of a ParallelState via its ExitPoint
    // targeting the enclosing ParallelState must always exit the region
    // (and ParallelState), never skip region.onExit via upward-local.
    if (requestedKind == .local &&
        decl.owner.parent is ParallelState<S, E> &&
        identical(target, decl.owner.parent)) {
      requestedKind = .external;
    }

    if (target is EntryPointState<S, E>) {
      validateEntryTransitionKind(decl.owner, target, requestedKind);
    }
    final geometryTarget = target is EntryPointState<S, E>
        ? target.owner
        : target;
    final effectiveKind = target is ExitPointState<S, E>
        ? TransitionKind.external
        : _effectiveKind(decl.owner, geometryTarget, requestedKind);
    final lca = target is ExitPointState<S, E>
        ? target.owner
        : _resolveLca(decl.owner, geometryTarget, effectiveKind);

    _validateParallelHistory(
      decl.owner,
      target,
      branch.history,
      errors,
      prefix: 'exit point transition',
    );
    if (target is! ExitPointState<S, E>) {
      _validateOrthogonalTransition(decl.owner, geometryTarget, lca, errors);
    }

    return EventHandler<S, E>(
        target: target,
        guard: branch.guard,
        action: branch.action,
        kind: effectiveKind,
        history: branch.history,
      )
      ..lca = lca
      .._isUpwardLocal =
          target is State<S, E> &&
          effectiveKind == .local &&
          branch.history == .none &&
          target.isAncestorOf(decl.owner);
  }

  bool _validateBorderBranchArgs(
    _DeclaredBorder<S, E> decl,
    BorderTransitionBlueprint<S, E> branch, {
    required bool isEntry,
  }) {
    final kindLabel = isEntry ? 'EntryPoint' : 'ExitPoint';
    if (branch.entry != null && branch.exit != null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch cannot specify both entry and exit ports.',
        ),
      );
      return false;
    }
    if (branch.entry != null && branch.target == null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch specifying entry must also specify target.',
        ),
      );
      return false;
    }
    if (branch.exit != null && branch.target != null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch specifying exit cannot also specify target.',
        ),
      );
      return false;
    }
    if (branch.owner != null && branch.exit == null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch cannot specify owner without exit.',
        ),
      );
      return false;
    }
    if (branch.target == null && branch.exit == null) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch must specify a target state or border port.',
        ),
      );
      return false;
    }
    if ((branch.entry != null || branch.exit != null) &&
        branch.history != .none) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          '$kindLabel branch targeting another border port cannot specify '
          'history; place history on the final outgoing border branch instead.',
        ),
      );
      return false;
    }
    return true;
  }

  BaseState<S, E>? _resolveOutgoingBorderRef(
    State<S, E> owner,
    BorderTransitionBlueprint<S, E> branch, {
    required bool isEntryOwner,
  }) {
    if (branch.entry case final entryPort?) {
      return _lookupEntryPoint(owner, branch.target as S, entryPort);
    }
    final exitPort = branch.exit!;
    // An EntryPoint may pass straight through to an ExitPoint on the same
    // owning state; an ExitPoint must chain strictly outward to an ancestor.
    if (owner._exitPoints[exitPort] case final localExit?
        when isEntryOwner && branch.owner == null) {
      _directReachableExits.add(localExit);
      return localExit;
    }
    return _lookupExitPoint(owner, exitPort, branch.owner);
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
      ExitPointState<S, E>(:final owner) => identical(owner, decl.owner),
      _ => target.isDescendantOf(decl.owner),
    };
    if (!valid) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'EntryPoint outgoing branch must target a vertex inside '
          '"${decl.owner.id}" or an ExitPoint on "${decl.owner.id}", found '
          '"${target.debugLabel ?? target.id}".',
        ),
      );
    }
    return valid;
  }

  bool _validateExitTargetLineage(
    _DeclaredBorder<S, E> decl,
    BaseState<S, E> target,
    TransitionKind? requestedKind,
  ) {
    if (target is ExitPointState<S, E> && requestedKind == .local) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'ExitPoint branch targeting enclosing ExitPoint '
          '"${target.debugLabel}" cannot specify TransitionKind.local '
          '(UML 2.5.1 §14.2.4.9: outgoing transitions from an exit point are '
          'external relative to "${decl.owner.id}").',
        ),
      );
      return false;
    }
    final valid = switch (target) {
      EntryPointState<S, E>(:final owner) => !owner.isDescendantOf(decl.owner),
      ExitPointState<S, E>(:final owner) => owner.isAncestorOf(decl.owner),
      _ => !target.isDescendantOf(decl.owner),
    };
    if (!valid) {
      errors.add(
        BorderPointValidationError<S>(
          decl.owner.id,
          decl.port,
          'ExitPoint outgoing branch must target a vertex outside (or on the '
          'boundary of) "${decl.owner.id}", found "${target.id}".',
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

  /// Resolves an incoming transition from [source] referencing an [entry] or
  /// [exit] border point (and validates Q3 incoming history prohibition,
  /// argument consistency, port existence, and inward/outward lineage).
  BaseState<S, E>? resolveIncomingTarget(
    BaseState<S, E> source, {
    required S? targetId,
    required Enum? entry,
    required Enum? exit,
    required S? explicitOwner,
    required HistoryType history,
  }) {
    if (!_validateIncomingArgs(
      source,
      targetId: targetId,
      entry: entry,
      exit: exit,
      explicitOwner: explicitOwner,
      history: history,
    )) {
      return null;
    }

    if (entry != null) {
      return _resolveIncomingEntry(source, targetId as S, entry);
    }
    return _resolveIncomingExit(source, exit!, explicitOwner);
  }

  bool _validateIncomingArgs(
    BaseState<S, E> source, {
    required S? targetId,
    required Enum? entry,
    required Enum? exit,
    required S? explicitOwner,
    required HistoryType history,
  }) {
    if (entry != null && exit != null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Transition cannot specify both entry and exit ports.',
        ),
      );
      return false;
    }
    if (entry != null && targetId == null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Transition targeting entry point "${entry.name}" must specify target.',
        ),
      );
      return false;
    }
    if (entry != null && explicitOwner != null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry,
          'Transition targeting entry point "${entry.name}" cannot specify '
          'owner.',
        ),
      );
      return false;
    }
    if (exit != null && targetId != null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          exit,
          'Transition targeting exit point "${exit.name}" cannot also specify '
          'target; use owner to disambiguate an outer ancestor.',
        ),
      );
      return false;
    }
    if (explicitOwner != null && exit == null) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          null,
          'Transition cannot specify owner without exit.',
        ),
      );
      return false;
    }
    if (history != .none) {
      errors.add(
        BorderPointValidationError<S>(
          source.id,
          entry ?? exit,
          'Incoming transition targeting a border point cannot specify '
          'history ($history); place history on the outgoing border branch '
          'instead.',
        ),
      );
      return false;
    }
    return true;
  }

  EntryPointState<S, E>? _resolveIncomingEntry(
    BaseState<S, E> source,
    S targetId,
    Enum port,
  ) {
    final entryState = _lookupEntryPoint(source, targetId, port);
    if (entryState == null) return null;
    if (source.isDescendantOf(entryState.owner)) {
      errors.add(
        BorderPointValidationError<S>(
          entryState.owner.id,
          port,
          'Incoming transition to EntryPoint "${entryState.owner.id}::'
          '${port.name}" must originate outside "${entryState.owner.id}", '
          'found source "${source.id}".',
        ),
      );
      return null;
    }
    return entryState;
  }

  ExitPointState<S, E>? _resolveIncomingExit(
    BaseState<S, E> source,
    Enum port,
    S? explicitOwner,
  ) {
    final exitState = _lookupExitPoint(source, port, explicitOwner);
    if (exitState == null) return null;
    (_incomingToExit[exitState] ??= []).add(source);
    _directReachableExits.add(exitState);
    return exitState;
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

  ExitPointState<S, E>? _lookupExitPoint(
    BaseState<S, E> source,
    Enum port,
    S? explicitOwner,
  ) {
    if (explicitOwner != null) {
      final ownerState = statesMap[explicitOwner];
      if (ownerState == null) {
        errors.add(
          MissingStateError<S>(explicitOwner, source.id, 'exit point owner'),
        );
        return null;
      }
      if (ownerState is! State<S, E> || !ownerState.isAncestorOf(source)) {
        errors.add(
          BorderPointValidationError<S>(
            explicitOwner,
            port,
            'Explicit exit point owner "$explicitOwner" must be a strict '
            'ancestor of source "${source.id}".',
          ),
        );
        return null;
      }
      final exitState = ownerState._exitPoints[port];
      if (exitState == null) {
        errors.add(
          BorderPointValidationError<S>(
            explicitOwner,
            port,
            'State "$explicitOwner" does not declare ExitPoint "${port.name}".',
          ),
        );
        return null;
      }
      return exitState;
    }

    for (var anc = source.parent; anc != null; anc = anc.parent) {
      if (anc._exitPoints[port] case final found?) {
        return found;
      }
    }
    errors.add(
      BorderPointValidationError<S>(
        source.id,
        port,
        'Unresolved exitPoint "${port.name}": no enclosing composite or '
        'parallel state of "${source.id}" declares it.',
      ),
    );
    return null;
  }

  void _finalizeExitBarriers() {
    // Propagate reachability through chained ExitPoint -> ExitPoint edges so
    // an unused 0-incoming Inner.exit cannot wedge an enclosing ParallelState
    // ExitPoint barrier (C-05).
    final reachableExits = Set<ExitPointState<S, E>>.of(_directReachableExits);
    var changed = true;
    while (changed) {
      changed = false;
      for (final (innerExit, outerExit) in _exitChains) {
        if (reachableExits.contains(innerExit) &&
            reachableExits.add(outerExit)) {
          changed = true;
        }
      }
    }

    for (final (innerExit, outerExit) in _exitChains) {
      if (reachableExits.contains(innerExit)) {
        (_incomingToExit[outerExit] ??= []).add(innerExit.owner);
      }
    }

    for (final decl in _exitDecls) {
      final exitState = decl.exitState!;
      final incoming = _incomingToExit[exitState] ?? const [];
      if (exitState.owner case final ParallelState<S, E> parallel) {
        _finalizeParallelExitBarrier(exitState, parallel, incoming);
      } else if (incoming.length > 1) {
        errors.add(
          BorderPointValidationError<S>(
            exitState.owner.id,
            exitState.port,
            'ExitPoint on non-orthogonal composite state '
            '"${exitState.owner.id}" cannot have more than 1 incoming '
            'transition (found ${incoming.length}).',
          ),
        );
      }
    }
  }

  void _finalizeParallelExitBarrier(
    ExitPointState<S, E> exitState,
    ParallelState<S, E> parallel,
    List<BaseState<S, E>> incoming,
  ) {
    final seenRegions = <State<S, E>>{};
    for (final source in incoming) {
      final region = exitState._regionOf(source);
      if (!seenRegions.add(region)) {
        errors.add(
          BorderPointValidationError<S>(
            parallel.id,
            exitState.port,
            'ParallelState ExitPoint "${parallel.id}::${exitState.port.name}" '
            'cannot have multiple incoming transitions from the same orthogonal '
            'region "${region.id}".',
          ),
        );
        continue;
      }
      exitState.requiredRegions.add(region);
    }
    if (exitState.isSynchronizing) {
      machine._hasSynchronizingExitPoints = true;
    }
  }

  void _detectBorderCycles() {
    if (_entryDecls.isEmpty && _exitDecls.isEmpty) return;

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
      final node = decl.entryState!;
      graph[node] = [for (final b in node.branches) ?b.target];
    }
    for (final decl in _exitDecls) {
      final node = decl.exitState!;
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
    BaseState<S, E>? borderNode;
    for (final node in slice) {
      if (node is EntryPointState<S, E> || node is ExitPointState<S, E>) {
        borderNode = node;
        break;
      }
    }
    if (borderNode == null || !reported.add(borderNode)) return;

    final port = switch (borderNode) {
      EntryPointState<S, E>(:final port) => port,
      ExitPointState<S, E>(:final port) => port,
      _ => null,
    };
    errors.add(
      BorderPointValidationError<S>(
        borderNode.id,
        port,
        'Border point cycle detected involving "$borderNode" without passing '
        'through an active state.',
      ),
    );
  }

  void _validateJunctionExitSources() {
    final reachableExits = _computeJunctionReachableExits();
    if (reachableExits.isEmpty) return;

    for (final state in statesMap.values) {
      _validateIncomingEdgesToExitJunctions(state, reachableExits);
    }
    for (final decl in _entryDecls) {
      final entry = decl.entryState!;
      for (final branch in entry.branches) {
        _checkJunctionExitEdge(
          entry,
          branch.target,
          branch.kind,
          reachableExits,
        );
      }
    }
    for (final decl in _exitDecls) {
      final exit = decl.exitState!;
      for (final branch in exit.branches) {
        _checkJunctionExitEdge(
          exit,
          branch.target,
          branch.kind,
          reachableExits,
        );
      }
    }
  }

  Map<JunctionState<S, E>, Set<ExitPointState<S, E>>>
  _computeJunctionReachableExits() {
    final result =
        Map<JunctionState<S, E>, Set<ExitPointState<S, E>>>.identity();
    for (final state in statesMap.values) {
      if (state is! JunctionState<S, E>) continue;
      final exits = Set<ExitPointState<S, E>>.identity();
      _collectExitsFromJunction(
        state,
        Set<JunctionState<S, E>>.identity(),
        exits,
      );
      if (exits.isNotEmpty) {
        result[state] = exits;
      }
    }
    return result;
  }

  void _collectExitsFromJunction(
    JunctionState<S, E> junction,
    Set<JunctionState<S, E>> visited,
    Set<ExitPointState<S, E>> exits,
  ) {
    if (!visited.add(junction)) return;
    for (final branch in junction.branches) {
      _collectExitsFromTarget(branch.target, visited, exits);
    }
    _collectExitsFromTarget(junction.defaultBranch?.target, visited, exits);
  }

  void _collectExitsFromTarget(
    BaseState<S, E>? target,
    Set<JunctionState<S, E>> visited,
    Set<ExitPointState<S, E>> exits,
  ) {
    if (target is ExitPointState<S, E>) {
      exits.add(target);
    } else if (target is JunctionState<S, E>) {
      _collectExitsFromJunction(target, visited, exits);
    }
  }

  void _validateIncomingEdgesToExitJunctions(
    BaseState<S, E> state,
    Map<JunctionState<S, E>, Set<ExitPointState<S, E>>> reachableExits,
  ) {
    switch (state) {
      case State<S, E>():
        _validateStateExitJunctionEdges(state, reachableExits);
      case ChoiceState<S, E>():
        for (final opt in state.choiceOptions) {
          _checkJunctionExitEdge(state, opt.target, opt.kind, reachableExits);
        }
        _checkJunctionExitEdge(
          state,
          state.defaultChoice?.target,
          state.defaultChoice?.kind ?? .local,
          reachableExits,
        );
      case JoinState<S, E>():
        if (state.incomingSources.isEmpty) break;
        final joinSource = state.sourceParallel;
        for (final out in state.outgoing) {
          _checkJunctionExitEdge(
            joinSource,
            out.target,
            out.kind,
            reachableExits,
          );
        }
        _checkJunctionExitEdge(
          joinSource,
          state.defaultOutgoing?.target,
          state.defaultOutgoing?.kind ?? .external,
          reachableExits,
        );
      case ForkState<S, E>():
        for (final branch in state.children) {
          _checkJunctionExitEdge(
            branch.target,
            branch.target,
            .local,
            reachableExits,
          );
        }
      case JunctionState<S, E>() ||
          EntryPointState<S, E>() ||
          ExitPointState<S, E>() ||
          TerminateState<S, E>():
        break;
    }
  }

  void _validateStateExitJunctionEdges(
    State<S, E> state,
    Map<JunctionState<S, E>, Set<ExitPointState<S, E>>> reachableExits,
  ) {
    for (final list in state.handlers.values) {
      for (final h in list) {
        _checkJunctionExitEdge(state, h.target, h.kind, reachableExits);
      }
    }
    for (final h in state.completionHandlers) {
      _checkJunctionExitEdge(state, h.target, h.kind, reachableExits);
    }
    for (final list in state.afterHandlers.values) {
      for (final h in list) {
        _checkJunctionExitEdge(state, h.target, h.kind, reachableExits);
      }
    }
    _checkJunctionExitEdge(state, state.initialState, .local, reachableExits);
    _checkJunctionExitEdge(
      state,
      state.shallowHistoryDefault?.$1,
      .local,
      reachableExits,
    );
    _checkJunctionExitEdge(
      state,
      state.deepHistoryDefault?.$1,
      .local,
      reachableExits,
    );
  }

  void _checkJunctionExitEdge(
    BaseState<S, E> source,
    BaseState<S, E>? target,
    TransitionKind kind,
    Map<JunctionState<S, E>, Set<ExitPointState<S, E>>> reachableExits,
  ) {
    if (target is! JunctionState<S, E>) return;
    final exits = reachableExits[target];
    if (exits == null) return;
    for (final exit in exits) {
      _validateJunctionExitSource(source, target, kind, exit);
    }
  }

  void _validateJunctionExitSource(
    BaseState<S, E> source,
    JunctionState<S, E> junction,
    TransitionKind kind,
    ExitPointState<S, E> exit,
  ) {
    final owner = exit.owner;
    if (source is EntryPointState<S, E>) {
      if (identical(source.owner, owner) ||
          source.owner.isDescendantOf(owner)) {
        return;
      }
    } else if (source is ExitPointState<S, E>) {
      if (source.owner.isDescendantOf(owner)) return;
    } else if (source.isDescendantOf(owner)) {
      return;
    } else if (identical(source, owner)) {
      if (kind == .local) return;
      errors.add(
        BorderPointValidationError<S>(
          owner.id,
          exit.port,
          'External transition from "${source.id}" to interior Junction '
          '"${junction.id}" cannot reach ExitPoint "${exit.debugLabel}"; use '
          'TransitionKind.local so "${owner.id}" remains active while '
          'routing to its exit point (UML 2.5.1 §14.2.4.9 / PSSM Transition '
          '011-D).',
        ),
      );
      return;
    }
    errors.add(
      BorderPointValidationError<S>(
        owner.id,
        exit.port,
        'Transition from "${source.debugLabel ?? source.id}" outside '
        '"${owner.id}" cannot target interior Junction "${junction.id}" '
        'reaching ExitPoint "${exit.debugLabel}" (UML 2.5.1 §14.2.3.4.6 / '
        'PSSM §8.5.7.2: an exit point can only be reached from inside an '
        'active owning state).',
      ),
    );
  }
}

final class _DeclaredBorder<S, E> {
  final State<S, E> owner;
  final Enum port;
  final BorderTransitionBlueprint<S, E> spec;
  final EntryPointState<S, E>? entryState;
  final ExitPointState<S, E>? exitState;

  const _DeclaredBorder(
    this.owner,
    this.port,
    this.spec, {
    this.entryState,
    this.exitState,
  });
}
