part of '../machine.dart';

/// The root entry point for a state machine definition.
class MachineBlueprint<S, E> {
  /// The optional name of the state machine.
  final String? name;

  /// The root state definition of the machine.
  final BasicBlueprint<S, E> root;

  /// Creates a new [MachineBlueprint] with the specified name and root state.
  MachineBlueprint({this.name, required this.root});

  /// Compiles the blueprint into a runnable [Machine].
  ///
  /// Returns a tuple containing the compiled [Machine] (if successful) and a list
  /// of [ValidationError]s encountered during compilation.
  (Machine<S, E>?, List<ValidationError>) compile({
    void Function()? onTerminated,
    MachineObserver<S, E>? observer,
  }) {
    final errors = <ValidationError>[];
    final statesMap = <S, BaseState<S, E>>{};

    final machine = Machine<S, E>._uninitialized(
      name: name ?? '',
      onTerminated: onTerminated,
      observer: observer ?? NoOpObserver<S, E>(),
    );

    // Pass 1: Create all state objects and build the tree structure.
    final runtimeRoot = _createState(root, null, machine, statesMap, errors);

    if (runtimeRoot is! State<S, E>) {
      errors.add(InvalidRootError());
      return (null, errors);
    }

    // Pass 2: Resolve transition targets and initial states.
    _resolveHierarchy(root, machine, statesMap, errors);

    if (errors.isNotEmpty) {
      return (null, errors);
    }

    // Pass 3: Pre-calculate paths for optimization.
    for (final state in statesMap.values) {
      state.path;
    }

    machine._setRoot(runtimeRoot, statesMap);

    return (machine, errors);
  }

  BaseState<S, E> _recordState(
    BaseState<S, E> newState,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final oldState = statesMap[newState.id];
    if (oldState != null) {
      errors.add(DuplicateStateIdError(newState.id));
    } else {
      statesMap[newState.id] = newState;
    }
    return newState;
  }

  BaseState<S, E> _createState(
    BasicBlueprint<S, E> def,
    State<S, E>? parent,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final BaseState<S, E> state;

    switch (def) {
      case ParallelBlueprint<S, E>():
        final parallel = state = ParallelState<S, E>(
          def.id,
          hsm,
          parent: parent,
          onEnter: def.entry,
          onExit: def.exit,
        );
        // record state before visiting the children.
        _recordState(state, statesMap, errors);
        for (final childDef in def.children) {
          // Each direct child of a parallel state is an orthogonal region and
          // must be a composite or nested parallel state, not a pseudo-state
          // or final state.
          if (childDef is! CompositeBlueprint<S, E>) {
            errors.add(InvalidRegionError(childDef.id, def.id));
            continue;
          }
          _createState(childDef, parallel, hsm, statesMap, errors);
        }
      case CompositeBlueprint<S, E>():
        final composite = state = State<S, E>(
          def.id,
          hsm,
          parent: parent,
          onEnter: def.entry,
          onExit: def.exit,
        );
        for (final event in def.defer) {
          composite.addDeferral(event);
        }
        // record state before visiting the children.
        _recordState(state, statesMap, errors);
        for (final childDef in def.children) {
          _createState(childDef, composite, hsm, statesMap, errors);
        }
      case FinalBlueprint<S, E>():
        state = FinalState<S, E>(def.id, hsm, parent: parent);
        _recordState(state, statesMap, errors);
      case TerminateBlueprint<S, E>():
        state = TerminateState<S, E>(def.id, hsm, parent: parent);
        _recordState(state, statesMap, errors);
      case ChoiceBlueprint<S, E>():
        state = ChoiceState<S, E>(def.id, hsm, parent: parent);
        _recordState(state, statesMap, errors);
      case ForkBlueprint<S, E>():
        // children will be filled in resolve.
        state = ForkState<S, E>(def.id, hsm, parent: parent, children: []);
        _recordState(state, statesMap, errors);
      default:
        errors.add(UnknownDefinitionTypeError(def.runtimeType, def.id));
        state = State<S, E>(def.id, hsm);
        _recordState(state, statesMap, errors);
    }
    return state;
  }

  void _resolveHierarchy(
    BasicBlueprint<S, E> def,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final state = statesMap[def.id];
    if (state == null) return;

    if (def is CompositeBlueprint<S, E> && state is State<S, E>) {
      _resolveComposite(def, state, hsm, statesMap, errors);
    } else if (def is ForkBlueprint<S, E> && state is ForkState<S, E>) {
      _resolveFork(def, state, hsm, statesMap, errors);
    } else if (def is ChoiceBlueprint<S, E> && state is ChoiceState<S, E>) {
      _resolveChoice(def, state, hsm, statesMap, errors);
    }
  }

  void _resolveChoice(
    ChoiceBlueprint<S, E> def,
    ChoiceState<S, E> choice,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final defaultTransDef = def.defaultTransition;
    final defaultTarget = statesMap[defaultTransDef.target];
    if (defaultTarget == null) {
      errors.add(
        MissingStateError(defaultTransDef.target, def.id, 'default transition'),
      );
    } else {
      choice.defaultChoice = EventHandler<S, E>(
        target: defaultTarget,
        action: defaultTransDef.action,
        kind: defaultTransDef.kind,
        history: defaultTransDef.history,
      );
      _validateParallelShallow(
        choice.id,
        defaultTarget,
        defaultTransDef.history,
        'choice default transition cannot target parallel state with shallow history',
        errors,
      );

      final lca = _resolveLca(choice, defaultTarget, defaultTransDef.kind);
      choice.defaultChoice.lca = lca;
      _validateOrthogonalTransition(choice, defaultTarget, lca, errors);
    }

    // Recursively expand TransitionBlueprint.any branches in declaration order
    // so each leaf branch becomes a guarded choice option.
    for (final option in def.options) {
      for (final optionDef in option.transitions) {
        _resolveChoiceOption(optionDef, def, choice, statesMap, errors);
      }
    }
  }

  void _resolveChoiceOption(
    TransitionBlueprint<S, E> optionDef,
    ChoiceBlueprint<S, E> def,
    ChoiceState<S, E> choice,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final targetId = optionDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    // TODO: Validation requirement: all choice targets must be valid.
    final handler = EventHandler<S, E>(
      target: target,
      guard: optionDef.guard,
      action: optionDef.action,
      kind: optionDef.kind,
      history: optionDef.history,
    );
    if (target == null) {
      errors.add(
        targetId != null
            ? MissingStateError(targetId, def.id, 'choice option')
            : MissingStateError<S?>(null, def.id, 'choice option'),
      );
    } else {
      _validateParallelShallow(
        choice.id,
        target,
        optionDef.history,
        'choice optional transition cannot target parallel state with shallow history',
        errors,
      );
      final lca = _resolveLca(choice, target, optionDef.kind);
      handler.lca = lca;
      _validateOrthogonalTransition(choice, target, lca, errors);
    }
    choice.choiceOptions.add(handler);
  }

  void _resolveFork(
    ForkBlueprint<S, E> def,
    ForkState<S, E> fork,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    for (final transDef in def.transitions) {
      final targetId = transDef.target;
      final target = statesMap[targetId];
      if (target == null) {
        errors.add(MissingStateError(targetId, def.id, 'fork branch'));
        continue;
      }

      final forkTrans = ForkTransition(
        target: target,
        action: transDef.action,
        history: transDef.history,
      );

      _validateParallelShallow(
        fork.id,
        target,
        forkTrans.history,
        'fork transition cannot target parallel state with shallow history',
        errors,
      );

      fork.children.add(forkTrans);
    }

    // 1. Fork states must have more than one target states.
    if (fork.children.length < 2) {
      errors.add(
        ForkValidationError(
          fork.id,
          'A fork must have at least two target transitions.',
        ),
      );
    }

    if (fork.children.isEmpty) return;

    final targets = [for (final child in fork.children) child.target];

    // 2. The LCA of all the targets must be a parallel state.
    final lca = targets.lca();
    if (lca is! ParallelState<S, E>) {
      errors.add(
        ForkValidationError(
          fork.id,
          'The Lowest Common Ancestor of all fork targets must be a ParallelState. '
          'Found: $lca',
        ),
      );
      return;
    }

    // Compute the exit boundary between this fork and its target parallel
    // state, and reject forks that cross directly between orthogonal regions
    // of an enclosing parallel state.
    final p = fork.targetsLca = lca;
    final exitLca = lowestCommonAncestor(fork, p);
    fork.lca = exitLca;
    _validateOrthogonalTransition(fork, p, exitLca, errors);

    // 3. Number of targets <= number of orthogonal regions.
    final regions = p.regions;
    if (fork.children.length > regions.length) {
      errors.add(
        ForkValidationError(
          fork.id,
          'Number of fork targets (${fork.children.length}) exceeds the number of '
          'orthogonal regions (${regions.length}) in $p.',
        ),
      );
    }

    // 4. Each orthogonal region targeted at most once.
    final regionMap = <BaseState<S, E>, BaseState<S, E>>{};
    for (var target in targets) {
      final path = target.path;
      final pIndex = path.indexOf(p);

      if (pIndex == -1 || pIndex == path.length - 1) {
        errors.add(
          ForkValidationError(
            fork.id,
            'Target $target is not a proper descendant of $p.',
          ),
        );
        continue;
      }

      final region = path[pIndex + 1];
      final other = regionMap[region];
      if (other != null) {
        errors.add(
          ForkValidationError(
            fork.id,
            'Multiple targets detected for the same orthogonal region: $region '
            'previous target: $other, failing target: $target.',
          ),
        );
        continue;
      }

      regionMap[region] = target;
    }
  }

  void _resolveComposite(
    CompositeBlueprint<S, E> def,
    State<S, E> state,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (def.initial case final initialId?) {
      final initial = statesMap[initialId];
      if (initial == null) {
        errors.add(MissingStateError(initialId, def.id, 'initial state'));
      } else if (!initial.isDescendantOf(state)) {
        errors.add(InvalidInitialStateError(initialId, def.id));
      } else {
        state.initialState = initial;
        state.onInitialState = def.initialAction;
      }
    }

    // Expand TransitionBlueprint.any branches in declaration order and resolve
    // each event handler's target, LCA, and orthogonal boundary rules.
    for (final MapEntry(key: event, value: transDef)
        in (def.on ?? {}).entries) {
      for (final subDef in transDef.transitions) {
        _resolveTransitionDefinition(
          subDef,
          statesMap,
          errors,
          def,
          event,
          state,
        );
      }
    }

    // Map completion handlers
    for (final compDef in (def.completion ?? <CompletionBlueprint<S, E>>[])) {
      _resolveCompletionDefinition(compDef, statesMap, errors, def, state);
    }

    // Recurse
    for (final childDef in def.children) {
      _resolveHierarchy(childDef, hsm, statesMap, errors);
    }
  }

  void _resolveCompletionDefinition(
    CompletionBlueprint<S, E> compDef,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
    CompositeBlueprint<S, E> def,
    State<S, E> state,
  ) {
    final targetId = compDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    if (targetId != null && target == null) {
      errors.add(MissingStateError(targetId, def.id, 'completion handler'));
    }
    state.addCompletionHandler(
      target: target,
      guard: compDef.guard,
      action: compDef.action,
      kind: compDef.kind,
      history: compDef.history,
    );
    if (target != null) {
      final lca = _resolveLca(state, target, compDef.kind);
      state.completionHandlers.last.lca = lca;
      _validateParallelShallow(
        state.id,
        target,
        compDef.history,
        'completion cannot target parallel state with shallow history',
        errors,
      );
      _validateOrthogonalTransition(state, target, lca, errors);
    }
  }

  void _resolveTransitionDefinition(
    TransitionBlueprint<S, E> transDef,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
    CompositeBlueprint<S, E> def,
    E event,
    State<S, E> state,
  ) {
    final targetId = transDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    if (targetId != null && target == null) {
      errors.add(MissingStateError(targetId, def.id, 'event handler "$event"'));
    }

    final lca = target != null
        ? _resolveLca(state, target, transDef.kind)
        : null;
    final handlers = state.addHandler(
      event,
      target: target,
      guard: transDef.guard,
      action: transDef.action,
      kind: transDef.kind,
      history: transDef.history,
    );

    handlers.last.lca = lca;

    if (target != null) {
      _validateParallelShallow(
        state.id,
        target,
        transDef.history,
        'cannot target parallel state with shallow history',
        errors,
      );
      _validateOrthogonalTransition(state, target, lca, errors);
    }
  }

  void _validateParallelShallow(
    S sourceId,
    BaseState<S, E>? target,
    HistoryType history,
    String detail,
    List<ValidationError> errors,
  ) {
    if (target is ParallelState<S, E> && history == .shallow) {
      errors.add(TransitionError(sourceId, target.id, detail));
    }
  }

  BaseState<S, E>? _resolveLca(
    BaseState<S, E> source,
    BaseState<S, E> target,
    TransitionKind kind,
  ) {
    // Store either the true LCA or, for local transitions along a shared
    // lineage, the ancestor endpoint so it is neither exited nor re-entered.
    if (kind == .local && target.hasLineage(source)) {
      return source.isAncestorOf(target) ? source : target;
    }
    return lowestCommonAncestor(source, target);
  }

  void _validateOrthogonalTransition(
    BaseState<S, E> source,
    BaseState<S, E> target,
    BaseState<S, E>? lca,
    List<ValidationError> errors,
  ) {
    // When the LCA is a ParallelState and neither endpoint is an ancestor of
    // the other, source and target sit in different orthogonal regions.
    // Direct cross-region transitions would leave sibling regions inconsistent,
    // so reject them across event, choice, completion, and fork transitions.
    if (lca is ParallelState<S, E> && !source.hasLineage(target)) {
      errors.add(
        TransitionError(
          source.id,
          target.id,
          'cannot transition directly between orthogonal regions of ${lca.id}',
        ),
      );
    }
  }
}

/// Extension to provide [copyWith] for [MachineBlueprint].
extension MachineBlueprintX<S, E> on MachineBlueprint<S, E> {
  /// Creates a copy of this [MachineBlueprint] with the specified fields
  /// replaced.
  ///
  /// Nullable fields use a Record with a named `to` field to allow setting
  /// the field to `null`.
  MachineBlueprint<S, E> copyWith({
    ({String? to})? name,
    BasicBlueprint<S, E>? root,
  }) {
    return MachineBlueprint(
      name: name != null ? name.to : this.name,
      root: root ?? this.root,
    );
  }

  /// Recursively searches for a state with the given [id] in this blueprint tree.
  BasicBlueprint<S, E>? findState(S id) => root.findState(id);

  /// Recursively searches for a state with the given [id] and replaces it
  /// using the [transform] function.
  ///
  /// Returns a new [MachineBlueprint] with the updated state tree.
  MachineBlueprint<S, E> replaceState(
    S id,
    BasicBlueprint<S, E> Function(BasicBlueprint<S, E> found) transform,
  ) {
    final updatedRoot = root.replaceState(id, transform);
    if (identical(updatedRoot, root)) return this;
    return copyWith(root: updatedRoot);
  }
}
