part of '../machine.dart';

/// The root entry point for a state machine definition.
final class MachineBlueprint<S, E> {
  /// The optional name of the state machine.
  final String? name;

  /// The root state definition of the machine.
  final BasicBlueprint<S, E> root;

  /// Creates a new [MachineBlueprint] with the specified name and root state.
  const MachineBlueprint({this.name, required this.root});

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
      observer: observer,
    );

    // Pass 1: Create all state objects and build the tree structure.
    final runtimeRoot = _createState(root, null, machine, statesMap, errors);

    if (runtimeRoot is! State<S, E>) {
      errors.add(InvalidRootError());
      return (null, errors);
    }

    // Pass 2: Resolve transition targets and initial states.
    _resolveHierarchy(root, statesMap, errors);

    if (errors.isNotEmpty) {
      return (null, errors);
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
        _recordState(parallel, statesMap, errors);
        if (def.children.isEmpty) {
          errors.add(InvalidRegionError<S>(null, def.id));
        }
        for (final childDef in def.children) {
          // Each direct child of a parallel state is an orthogonal region and
          // must be a composite or nested parallel state, not a pseudo-state
          // or final state.
          if (childDef is! CompositeBlueprint<S, E> &&
              childDef is! ParallelBlueprint<S, E>) {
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
        _recordState(composite, statesMap, errors);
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
    }
    return state;
  }

  void _resolveHierarchy(
    BasicBlueprint<S, E> def,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final state = statesMap[def.id];
    switch ((def, state)) {
      case (final CompositeBlueprint<S, E> composite, final State<S, E> s):
        _resolveComposite(composite, s, statesMap, errors);
      case (
        final ParallelBlueprint<S, E> parallel,
        final ParallelState<S, E> s,
      ):
        _resolveParallel(parallel, s, statesMap, errors);
      case (final ForkBlueprint<S, E> fork, final ForkState<S, E> s):
        _resolveFork(fork, s, statesMap, errors);
      case (final ChoiceBlueprint<S, E> choice, final ChoiceState<S, E> s):
        _resolveChoice(choice, s, statesMap, errors);
      case _:
        break;
    }
  }

  void _resolveChoice(
    ChoiceBlueprint<S, E> def,
    ChoiceState<S, E> choice,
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
      _validateParallelHistory(
        choice,
        defaultTarget,
        defaultTransDef.history,
        errors,
        prefix: 'choice default transition',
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
    if (targetId == null) {
      errors.add(
        TransitionError<S>(
          choice.id,
          null,
          'choice option must specify a target state',
        ),
      );
      return;
    }

    final target = statesMap[targetId];
    if (target == null) {
      errors.add(MissingStateError<S>(targetId, def.id, 'choice option'));
      return;
    }

    final handler = EventHandler<S, E>(
      target: target,
      guard: optionDef.guard,
      action: optionDef.action,
      kind: optionDef.kind,
      history: optionDef.history,
    );
    _validateParallelHistory(
      choice,
      target,
      optionDef.history,
      errors,
      prefix: 'choice optional transition',
    );

    final lca = _resolveLca(choice, target, optionDef.kind);
    handler.lca = lca;
    _validateOrthogonalTransition(choice, target, lca, errors);
    choice.choiceOptions.add(handler);
  }

  void _resolveFork(
    ForkBlueprint<S, E> def,
    ForkState<S, E> fork,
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

      _validateParallelHistory(
        fork,
        target,
        forkTrans.history,
        errors,
        prefix: 'fork transition',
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
    // state, rejecting forks placed inside their own target parallel state or
    // crossing directly between orthogonal regions of an enclosing parallel.
    final p = fork.targetsLca = lca;
    if (fork.isDescendantOf(p)) {
      errors.add(
        ForkValidationError(
          fork.id,
          'Fork cannot be placed inside its own target parallel state ${p.id}.',
        ),
      );
      return;
    }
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
    for (final target in targets) {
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

    _resolveTransitions(def.id, state, def.on, statesMap, errors);
    _resolveCompletions(def.id, state, def.completion, statesMap, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(childDef, statesMap, errors);
    }
  }

  void _resolveParallel(
    ParallelBlueprint<S, E> def,
    ParallelState<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    _resolveTransitions(def.id, state, def.on, statesMap, errors);
    _resolveCompletions(def.id, state, def.completion, statesMap, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(childDef, statesMap, errors);
    }
  }

  void _resolveTransitions(
    S stateId,
    State<S, E> state,
    Map<E, TransitionBlueprint<S, E>>? on,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (on == null) return;
    // Expand TransitionBlueprint.any branches in declaration order and resolve
    // each event handler's target, LCA, and orthogonal boundary rules.
    for (final MapEntry(key: event, value: transDef) in on.entries) {
      for (final subDef in transDef.transitions) {
        _resolveTransitionDefinition(
          subDef,
          statesMap,
          errors,
          stateId,
          event,
          state,
        );
      }
    }
  }

  void _resolveCompletions(
    S stateId,
    State<S, E> state,
    List<CompletionBlueprint<S, E>>? completions,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (completions == null) return;
    for (final compDef in completions) {
      final targetId = compDef.target;
      final target = targetId != null ? statesMap[targetId] : null;
      if (targetId != null && target == null) {
        errors.add(MissingStateError(targetId, stateId, 'completion handler'));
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
        _validateParallelHistory(
          state,
          target,
          compDef.history,
          errors,
          prefix: 'completion',
        );
        _validateOrthogonalTransition(state, target, lca, errors);
      }
    }
  }

  void _resolveTransitionDefinition(
    TransitionBlueprint<S, E> transDef,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
    S stateId,
    E event,
    State<S, E> state,
  ) {
    final targetId = transDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    if (targetId != null && target == null) {
      errors.add(
        MissingStateError(targetId, stateId, 'event handler "$event"'),
      );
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
      _validateParallelHistory(state, target, transDef.history, errors);
      _validateOrthogonalTransition(state, target, lca, errors);
    }
  }

  void _validateParallelHistory(
    BaseState<S, E> source,
    BaseState<S, E> target,
    HistoryType history,
    List<ValidationError> errors, {
    String? prefix,
  }) {
    if (target is ParallelState<S, E> && history == .shallow) {
      final details = prefix == null
          ? 'cannot target parallel state with shallow history'
          : '$prefix cannot target parallel state with shallow history';
      errors.add(TransitionError(source.id, target.id, details));
    }
  }

  BaseState<S, E>? _resolveLca(
    BaseState<S, E> source,
    BaseState<S, E> target,
    TransitionKind kind,
  ) {
    // Store either the true LCA or, for local transitions between a proper
    // ancestor and descendant, the ancestor endpoint so it is neither exited
    // nor re-entered. Self-transitions (source == target) are always external
    // per UML 2.5.1 §14.2.3.8.1 (use target: null for internal transitions).
    if (kind == .local &&
        !identical(source, target) &&
        target.hasLineage(source)) {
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
