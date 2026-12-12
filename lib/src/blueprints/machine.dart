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
    final defToState = Map<BasicBlueprint<S, E>, BaseState<S, E>>.identity();

    final machine = Machine<S, E>._uninitialized(
      name: name ?? '',
      onTerminated: onTerminated,
      observer: observer,
    );

    // Pass 1: Create all state objects and build the tree structure.
    final runtimeRoot = _createState(
      root,
      null,
      machine,
      statesMap,
      defToState,
      errors,
    );

    if (runtimeRoot is! State<S, E>) {
      errors.add(InvalidRootError());
      return (null, errors);
    }

    // Pass 2: Resolve transition targets, initial states, joins, and cycles.
    final resolvedStates = Set<BaseState<S, E>>.identity();
    final incomingByJoin = <JoinState<S, E>, List<State<S, E>>>{};
    _resolveHierarchy(
      root,
      statesMap,
      defToState,
      resolvedStates,
      incomingByJoin,
      errors,
    );
    _finalizeJoins(defToState, statesMap, incomingByJoin, errors);
    _detectPseudostateCycles(defToState, errors);

    if (errors.isNotEmpty) {
      return (null, errors);
    }

    machine._setRoot(runtimeRoot, statesMap);

    return (machine, errors);
  }

  BaseState<S, E> _recordState(
    BasicBlueprint<S, E> def,
    BaseState<S, E> newState,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    List<ValidationError> errors,
  ) {
    final oldState = statesMap[newState.id];
    if (oldState != null) {
      errors.add(DuplicateStateIdError(newState.id));
    } else {
      statesMap[newState.id] = newState;
      defToState[def] = newState;
    }
    return newState;
  }

  BaseState<S, E> _createState(
    BasicBlueprint<S, E> def,
    State<S, E>? parent,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    List<ValidationError> errors,
  ) {
    switch (def) {
      case ParallelBlueprint<S, E>():
        return _createParallelState(
          def,
          parent,
          hsm,
          statesMap,
          defToState,
          errors,
        );
      case CompositeBlueprint<S, E>():
        return _createCompositeState(
          def,
          parent,
          hsm,
          statesMap,
          defToState,
          errors,
        );
      case FinalBlueprint<S, E>():
        return _recordState(
          def,
          FinalState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
      case TerminateBlueprint<S, E>():
        return _recordState(
          def,
          TerminateState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
      case ChoiceBlueprint<S, E>():
        return _recordState(
          def,
          ChoiceState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
      case JunctionBlueprint<S, E>():
        return _recordState(
          def,
          JunctionState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
      case ForkBlueprint<S, E>():
        // children will be filled in resolve.
        return _recordState(
          def,
          ForkState<S, E>(def.id, hsm, parent: parent, children: []),
          statesMap,
          defToState,
          errors,
        );
      case JoinBlueprint<S, E>():
        return _recordState(
          def,
          JoinState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
    }
  }

  ParallelState<S, E> _createParallelState(
    ParallelBlueprint<S, E> def,
    State<S, E>? parent,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    List<ValidationError> errors,
  ) {
    final parallel = ParallelState<S, E>(
      def.id,
      hsm,
      parent: parent,
      onEnter: def.entry,
      onActivity: def.doActivity,
      onExit: def.exit,
    );
    for (final event in def.defer) {
      parallel.addDeferral(event);
    }
    // record state before visiting the children.
    _recordState(def, parallel, statesMap, defToState, errors);
    if (def.children.isEmpty) {
      errors.add(InvalidRegionError<S>(null, def.id));
    }
    for (final childDef in def.children) {
      // Each direct child of a parallel state is an orthogonal region and must
      // be a composite or nested parallel state, not a pseudo-state or final.
      if (childDef is! CompositeBlueprint<S, E> &&
          childDef is! ParallelBlueprint<S, E>) {
        errors.add(InvalidRegionError(childDef.id, def.id));
        continue;
      }
      _createState(childDef, parallel, hsm, statesMap, defToState, errors);
    }
    return parallel;
  }

  State<S, E> _createCompositeState(
    CompositeBlueprint<S, E> def,
    State<S, E>? parent,
    Machine<S, E> hsm,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    List<ValidationError> errors,
  ) {
    final composite = State<S, E>(
      def.id,
      hsm,
      parent: parent,
      onEnter: def.entry,
      onActivity: def.doActivity,
      onExit: def.exit,
      isSimple: def.children.isEmpty,
    );
    for (final event in def.defer) {
      composite.addDeferral(event);
    }
    // record state before visiting the children.
    _recordState(def, composite, statesMap, defToState, errors);
    for (final childDef in def.children) {
      _createState(childDef, composite, hsm, statesMap, defToState, errors);
    }
    return composite;
  }

  void _resolveHierarchy(
    BasicBlueprint<S, E> def,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    Set<BaseState<S, E>> resolvedStates,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    final state = defToState[def];
    if (state == null || !resolvedStates.add(state)) return;
    switch ((def, state)) {
      case (final CompositeBlueprint<S, E> composite, final State<S, E> s):
        _resolveComposite(
          composite,
          s,
          statesMap,
          defToState,
          resolvedStates,
          incomingByJoin,
          errors,
        );
      case (
        final ParallelBlueprint<S, E> parallel,
        final ParallelState<S, E> s,
      ):
        _resolveParallel(
          parallel,
          s,
          statesMap,
          defToState,
          resolvedStates,
          incomingByJoin,
          errors,
        );
      case (final ForkBlueprint<S, E> fork, final ForkState<S, E> s):
        _resolveFork(fork, s, statesMap, errors);
      case (final ChoiceBlueprint<S, E> choice, final ChoiceState<S, E> s):
        _resolveChoice(choice, s, statesMap, errors);
      case (
        final JunctionBlueprint<S, E> junction,
        final JunctionState<S, E> s,
      ):
        _resolveJunction(junction, s, statesMap, errors);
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
      _rejectNonCompletionJoinTarget(
        defaultTarget,
        def.id,
        'choice default',
        errors,
      );
      final effectiveKind = _effectiveKind(
        choice,
        defaultTarget,
        defaultTransDef.kind,
      );
      choice.defaultChoice = EventHandler<S, E>(
        target: defaultTarget,
        action: defaultTransDef.action,
        kind: effectiveKind,
        history: defaultTransDef.history,
      );
      _validateParallelHistory(
        choice,
        defaultTarget,
        defaultTransDef.history,
        errors,
        prefix: 'choice default transition',
      );

      final lca = _resolveLca(choice, defaultTarget, effectiveKind);
      choice.defaultChoice.lca = lca;
      _validateOrthogonalTransition(choice, defaultTarget, lca, errors);
    }

    // Recursively expand TransitionBlueprint.any branches in declaration order
    // so each leaf branch becomes a guarded choice transition.
    for (final trans in def.transitions) {
      for (final branch in trans.transitions) {
        _resolveChoiceOption(branch, def, choice, statesMap, errors);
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
    _rejectNonCompletionJoinTarget(target, def.id, 'choice option', errors);

    final effectiveKind = _effectiveKind(choice, target, optionDef.kind);
    final handler = EventHandler<S, E>(
      target: target,
      guard: optionDef.guard,
      action: optionDef.action,
      kind: effectiveKind,
      history: optionDef.history,
    );
    _validateParallelHistory(
      choice,
      target,
      optionDef.history,
      errors,
      prefix: 'choice optional transition',
    );

    final lca = _resolveLca(choice, target, effectiveKind);
    handler.lca = lca;
    _validateOrthogonalTransition(choice, target, lca, errors);
    choice.choiceOptions.add(handler);
  }

  void _resolveJunction(
    JunctionBlueprint<S, E> def,
    JunctionState<S, E> junction,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final flatBranches = [
      for (final trans in def.transitions) ...trans.transitions,
    ];
    if (flatBranches.isEmpty && def.defaultTransition == null) {
      errors.add(
        TransitionError<S>(
          junction.id,
          null,
          'junction must define at least one outgoing transition or '
          'defaultTransition',
        ),
      );
      return;
    }

    for (final branchDef in flatBranches) {
      _resolveJunctionBranch(branchDef, def, junction, statesMap, errors);
    }

    if (def.defaultTransition case final defaultDef?) {
      _resolveJunctionDefault(defaultDef, def, junction, statesMap, errors);
    }
  }

  void _resolveJunctionBranch(
    TransitionBlueprint<S, E> branchDef,
    JunctionBlueprint<S, E> def,
    JunctionState<S, E> junction,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final targetId = branchDef.target;
    if (targetId == null) {
      errors.add(
        TransitionError<S>(
          junction.id,
          null,
          'junction transition must specify a target state',
        ),
      );
      return;
    }

    final target = statesMap[targetId];
    if (target == null) {
      errors.add(MissingStateError<S>(targetId, def.id, 'junction transition'));
      return;
    }
    _rejectNonCompletionJoinTarget(target, def.id, 'junction', errors);

    final effectiveKind = _effectiveKind(junction, target, branchDef.kind);
    final handler = EventHandler<S, E>(
      target: target,
      guard: branchDef.guard,
      action: branchDef.action,
      kind: effectiveKind,
      history: branchDef.history,
    );
    _validateParallelHistory(
      junction,
      target,
      branchDef.history,
      errors,
      prefix: 'junction transition',
    );
    final lca = _resolveLca(junction, target, effectiveKind);
    handler.lca = lca;
    _validateOrthogonalTransition(junction, target, lca, errors);
    junction.branches.add(handler);
  }

  void _resolveJunctionDefault(
    DefaultTransitionBlueprint<S, E> defaultDef,
    JunctionBlueprint<S, E> def,
    JunctionState<S, E> junction,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    final target = statesMap[defaultDef.target];
    if (target == null) {
      errors.add(
        MissingStateError(
          defaultDef.target,
          def.id,
          'junction default transition',
        ),
      );
      return;
    }
    _rejectNonCompletionJoinTarget(target, def.id, 'junction default', errors);
    final effectiveKind = _effectiveKind(junction, target, defaultDef.kind);
    final handler = EventHandler<S, E>(
      target: target,
      action: defaultDef.action,
      kind: effectiveKind,
      history: defaultDef.history,
    );
    _validateParallelHistory(
      junction,
      target,
      defaultDef.history,
      errors,
      prefix: 'junction default transition',
    );
    final lca = _resolveLca(junction, target, effectiveKind);
    handler.lca = lca;
    _validateOrthogonalTransition(junction, target, lca, errors);
    junction.defaultBranch = handler;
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
      _rejectNonCompletionJoinTarget(target, def.id, 'fork', errors);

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
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    Set<BaseState<S, E>> resolvedStates,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    if (def.initial case final initialId?) {
      final initial = statesMap[initialId];
      if (initial == null) {
        errors.add(MissingStateError(initialId, def.id, 'initial state'));
      } else if (!initial.isDescendantOf(state)) {
        errors.add(InvalidInitialStateError(initialId, def.id));
      } else {
        _rejectNonCompletionJoinTarget(initial, def.id, 'initial', errors);
        state.initialState = initial;
        state.onInitialState = def.initialAction;
      }
    }

    state.shallowHistoryDefault = _resolveHistoryDefault(
      def.shallowHistoryDefault,
      def.id,
      state,
      'shallow history default',
      statesMap,
      errors,
    );
    state.deepHistoryDefault = _resolveHistoryDefault(
      def.deepHistoryDefault,
      def.id,
      state,
      'deep history default',
      statesMap,
      errors,
    );

    _resolveTransitions(def.id, state, def.on, statesMap, errors);
    _resolveCompletions(
      def.id,
      state,
      def.completion,
      statesMap,
      incomingByJoin,
      errors,
    );
    _resolveAfter(def.id, state, def.after, statesMap, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(
        childDef,
        statesMap,
        defToState,
        resolvedStates,
        incomingByJoin,
        errors,
      );
    }
  }

  (BaseState<S, E>, StateFunction?)? _resolveHistoryDefault(
    HistoryDefaultBlueprint<S, E>? defaultDef,
    S stateId,
    State<S, E> state,
    String context,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (defaultDef == null) return null;
    final target = statesMap[defaultDef.target];
    if (target == null) {
      errors.add(MissingStateError(defaultDef.target, stateId, context));
      return null;
    }
    if (!target.isDescendantOf(state)) {
      errors.add(InvalidInitialStateError(defaultDef.target, stateId));
      return null;
    }
    _rejectNonCompletionJoinTarget(target, stateId, context, errors);
    return (target, defaultDef.action);
  }

  void _resolveParallel(
    ParallelBlueprint<S, E> def,
    ParallelState<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    Set<BaseState<S, E>> resolvedStates,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    _resolveTransitions(def.id, state, def.on, statesMap, errors);
    _resolveCompletions(
      def.id,
      state,
      def.completion,
      statesMap,
      incomingByJoin,
      errors,
    );
    _resolveAfter(def.id, state, def.after, statesMap, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(
        childDef,
        statesMap,
        defToState,
        resolvedStates,
        incomingByJoin,
        errors,
      );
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
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    if (completions == null) return;
    for (final compDef in completions) {
      _resolveCompletionDefinition(
        compDef,
        stateId,
        state,
        statesMap,
        incomingByJoin,
        errors,
      );
    }
  }

  void _resolveCompletionDefinition(
    CompletionBlueprint<S, E> compDef,
    S stateId,
    State<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    final targetId = compDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    if (targetId != null && target == null) {
      errors.add(MissingStateError(targetId, stateId, 'completion handler'));
    }
    final effectiveKind = target != null
        ? _effectiveKind(state, target, compDef.kind)
        : compDef.kind;
    state.addCompletionHandler(
      target: target,
      guard: compDef.guard,
      action: compDef.action,
      kind: effectiveKind,
      history: compDef.history,
    );
    if (target == null) return;

    if (target is JoinState<S, E>) {
      if (compDef.guard != null) {
        errors.add(
          JoinValidationError(
            target.id,
            'Incoming completion transition from "$stateId" cannot have a guard.',
          ),
        );
      }
      (incomingByJoin[target] ??= []).add(state);
      return;
    }

    final lca = _resolveLca(state, target, effectiveKind);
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

  void _resolveAfter(
    S stateId,
    State<S, E> state,
    List<AfterBlueprint<S, E>>? after,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (after == null) return;
    for (final afterDef in after) {
      _resolveAfterDefinition(afterDef, stateId, state, statesMap, errors);
    }
  }

  void _resolveAfterDefinition(
    AfterBlueprint<S, E> afterDef,
    S stateId,
    State<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (afterDef.duration < Duration.zero) {
      errors.add(
        TransitionError(
          stateId,
          afterDef.target,
          'after transition duration must be non-negative: ${afterDef.duration}',
        ),
      );
    }
    final targetId = afterDef.target;
    final target = targetId != null ? statesMap[targetId] : null;
    if (targetId != null && target == null) {
      errors.add(MissingStateError(targetId, stateId, 'after handler'));
    }
    final effectiveKind = target != null
        ? _effectiveKind(state, target, afterDef.kind)
        : afterDef.kind;
    final handler = state.addAfterHandler(
      duration: afterDef.duration,
      target: target,
      guard: afterDef.guard,
      action: afterDef.action,
      kind: effectiveKind,
      history: afterDef.history,
    );
    if (target != null) {
      _rejectNonCompletionJoinTarget(target, stateId, 'after', errors);
      final lca = _resolveLca(state, target, effectiveKind);
      handler.lca = lca;
      _validateParallelHistory(
        state,
        target,
        afterDef.history,
        errors,
        prefix: 'after',
      );
      _validateOrthogonalTransition(state, target, lca, errors);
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

    final effectiveKind = target != null
        ? _effectiveKind(state, target, transDef.kind)
        : transDef.kind;
    final lca = target != null
        ? _resolveLca(state, target, effectiveKind)
        : null;
    final handlers = state.addHandler(
      event,
      target: target,
      guard: transDef.guard,
      action: transDef.action,
      kind: effectiveKind,
      history: transDef.history,
    );

    handlers.last.lca = lca;

    if (target != null) {
      _rejectNonCompletionJoinTarget(target, stateId, 'event "$event"', errors);
      _validateParallelHistory(state, target, transDef.history, errors);
      _validateOrthogonalTransition(state, target, lca, errors);
    }
  }

  void _rejectNonCompletionJoinTarget(
    BaseState<S, E> target,
    S sourceId,
    String edgeKind,
    List<ValidationError> errors,
  ) {
    if (target is! JoinState<S, E>) return;
    errors.add(
      JoinValidationError(
        target.id,
        'Incoming $edgeKind transition from "$sourceId" cannot target a '
        'JoinState; joins only accept unguarded completion transitions.',
      ),
    );
  }

  void _finalizeJoins(
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    Map<S, BaseState<S, E>> statesMap,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    List<ValidationError> errors,
  ) {
    for (final MapEntry(key: def, value: state) in defToState.entries) {
      if (def is JoinBlueprint<S, E> && state is JoinState<S, E>) {
        final incoming = incomingByJoin[state] ?? <State<S, E>>[];
        final sourceParallel = _validateJoinIncoming(state, incoming, errors);
        _resolveJoinOutgoing(def, state, sourceParallel, statesMap, errors);
      }
    }
  }

  ParallelState<S, E>? _validateJoinIncoming(
    JoinState<S, E> join,
    List<State<S, E>> incoming,
    List<ValidationError> errors,
  ) {
    if (incoming.length < 2) {
      errors.add(
        JoinValidationError(
          join.id,
          'A join must have at least two incoming completion transitions.',
        ),
      );
    }
    if (incoming.isEmpty) return null;

    final lca = incoming.lca();
    if (lca is! ParallelState<S, E>) {
      errors.add(
        JoinValidationError(
          join.id,
          'The Lowest Common Ancestor of all join incoming sources must be a '
          'ParallelState. Found: $lca',
        ),
      );
      return null;
    }

    if (join.isDescendantOf(lca) || identical(join, lca)) {
      errors.add(
        JoinValidationError(
          join.id,
          'Join cannot be placed inside its own source parallel state ${lca.id}.',
        ),
      );
      return null;
    }

    _validateJoinRegions(join, lca, incoming, errors);
    join.sourceParallel = lca;
    join.incomingSources.addAll(incoming);
    lca._joins.add(join);
    return lca;
  }

  void _validateJoinRegions(
    JoinState<S, E> join,
    ParallelState<S, E> sourceParallel,
    List<State<S, E>> incoming,
    List<ValidationError> errors,
  ) {
    final regionMap = <BaseState<S, E>, BaseState<S, E>>{};
    for (final source in incoming) {
      final path = source.path;
      final pIndex = path.indexOf(sourceParallel);
      if (pIndex == -1 || pIndex == path.length - 1) {
        errors.add(
          JoinValidationError(
            join.id,
            'Incoming source $source is not a proper descendant of '
            '$sourceParallel.',
          ),
        );
        continue;
      }

      final region = path[pIndex + 1];
      final other = regionMap[region];
      if (other != null) {
        errors.add(
          JoinValidationError(
            join.id,
            'Multiple incoming transitions detected for the same orthogonal '
            'region: $region previous source: $other, failing source: $source.',
          ),
        );
        continue;
      }
      regionMap[region] = source;
    }
  }

  void _resolveJoinOutgoing(
    JoinBlueprint<S, E> def,
    JoinState<S, E> join,
    ParallelState<S, E>? sourceParallel,
    Map<S, BaseState<S, E>> statesMap,
    List<ValidationError> errors,
  ) {
    if (def.transitions.isEmpty && def.defaultTransition == null) {
      errors.add(
        JoinValidationError(
          join.id,
          'A join must define at least one outgoing transition or '
          'defaultTransition.',
        ),
      );
      return;
    }

    for (final outDef in def.transitions) {
      final handler = _resolveJoinOutgoingBranch(
        targetId: outDef.target,
        guard: outDef.guard,
        action: outDef.action,
        kind: outDef.kind,
        history: outDef.history,
        joinId: def.id,
        join: join,
        sourceParallel: sourceParallel,
        statesMap: statesMap,
        errors: errors,
        context: 'join outgoing transition',
      );
      if (handler != null) join.outgoing.add(handler);
    }

    if (def.defaultTransition case final defaultDef?) {
      join.defaultOutgoing = _resolveJoinOutgoingBranch(
        targetId: defaultDef.target,
        guard: null,
        action: defaultDef.action,
        kind: defaultDef.kind,
        history: defaultDef.history,
        joinId: def.id,
        join: join,
        sourceParallel: sourceParallel,
        statesMap: statesMap,
        errors: errors,
        context: 'join default transition',
      );
    }
  }

  CompletionHandler<S, E>? _resolveJoinOutgoingBranch({
    required S? targetId,
    required bool Function()? guard,
    required void Function()? action,
    required TransitionKind kind,
    required HistoryType history,
    required S joinId,
    required JoinState<S, E> join,
    required ParallelState<S, E>? sourceParallel,
    required Map<S, BaseState<S, E>> statesMap,
    required List<ValidationError> errors,
    required String context,
  }) {
    if (targetId == null) {
      errors.add(
        JoinValidationError(
          joinId,
          'Join outgoing transition must specify a target state.',
        ),
      );
      return null;
    }

    final target = statesMap[targetId];
    if (target == null) {
      errors.add(MissingStateError(targetId, joinId, context));
      return null;
    }
    _rejectNonCompletionJoinTarget(target, joinId, context, errors);

    // Leaving a join always exits sourceParallel, so downward targets inside
    // sourceParallel must be external (while upward targets remain local).
    final effectiveKind = switch (sourceParallel) {
      null => kind,
      final p when p.isAncestorOf(target) => TransitionKind.external,
      final p => _effectiveKind(p, target, kind),
    };
    final handler = CompletionHandler<S, E>(
      target: target,
      guard: guard,
      action: action,
      kind: effectiveKind,
      history: history,
    );
    _validateParallelHistory(join, target, history, errors, prefix: context);
    if (sourceParallel != null) {
      final lca = _resolveLca(sourceParallel, target, effectiveKind);
      handler.lca = lca;
      _validateOrthogonalTransition(sourceParallel, target, lca, errors);
    }
    return handler;
  }

  void _detectPseudostateCycles(
    Map<BasicBlueprint<S, E>, BaseState<S, E>> defToState,
    List<ValidationError> errors,
  ) {
    final pseudostates = <S, BasicBlueprint<S, E>>{
      for (final def in defToState.keys)
        if (def is ChoiceBlueprint<S, E> ||
            def is JunctionBlueprint<S, E> ||
            def is ForkBlueprint<S, E> ||
            def is JoinBlueprint<S, E>)
          def.id: def,
    };
    final visiting = <S>{};
    final visited = <S>{};
    for (final id in pseudostates.keys) {
      if (!visited.contains(id)) {
        _visitPseudostate(id, pseudostates, visiting, visited, errors);
      }
    }
  }

  void _visitPseudostate(
    S id,
    Map<S, BasicBlueprint<S, E>> pseudostates,
    Set<S> visiting,
    Set<S> visited,
    List<ValidationError> errors,
  ) {
    visiting.add(id);
    final def = pseudostates[id]!;
    for (final targetId in _pseudostateTargets(def)) {
      if (!pseudostates.containsKey(targetId)) continue;
      if (visiting.contains(targetId)) {
        _addPseudostateCycleError(def, targetId, errors);
      } else if (!visited.contains(targetId)) {
        _visitPseudostate(targetId, pseudostates, visiting, visited, errors);
      }
    }
    visiting.remove(id);
    visited.add(id);
  }

  Set<S> _pseudostateTargets(BasicBlueprint<S, E> def) => switch (def) {
    ChoiceBlueprint<S, E>() => {
      def.defaultTransition.target,
      for (final trans in def.transitions)
        for (final branch in trans.transitions) ?branch.target,
    },
    JunctionBlueprint<S, E>() => {
      ?def.defaultTransition?.target,
      for (final trans in def.transitions)
        for (final branch in trans.transitions) ?branch.target,
    },
    ForkBlueprint<S, E>() => {
      for (final trans in def.transitions) trans.target,
    },
    JoinBlueprint<S, E>() => {
      ?def.defaultTransition?.target,
      for (final trans in def.transitions) ?trans.target,
    },
    CompositeBlueprint<S, E>() ||
    ParallelBlueprint<S, E>() ||
    FinalBlueprint<S, E>() ||
    TerminateBlueprint<S, E>() => const {},
  };

  void _addPseudostateCycleError(
    BasicBlueprint<S, E> def,
    S targetId,
    List<ValidationError> errors,
  ) {
    switch (def) {
      case ChoiceBlueprint<S, E>() || JunctionBlueprint<S, E>():
        errors.add(
          TransitionError(
            def.id,
            targetId,
            'pseudostate cycle detected involving "${def.id}" and "$targetId"',
          ),
        );
      case ForkBlueprint<S, E>():
        errors.add(
          ForkValidationError(
            def.id,
            'Fork cycle detected involving "${def.id}" and "$targetId".',
          ),
        );
      case JoinBlueprint<S, E>():
        errors.add(
          JoinValidationError(
            def.id,
            'Join cycle detected involving "${def.id}" and "$targetId".',
          ),
        );
      case CompositeBlueprint<S, E>() ||
          ParallelBlueprint<S, E>() ||
          FinalBlueprint<S, E>() ||
          TerminateBlueprint<S, E>():
        break;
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

  // Normalize non-lineage and self transitions to TransitionKind.external per
  // UML 2.5.1 §14.2.3.8.1 (local semantics apply only between a proper
  // ancestor and descendant).
  TransitionKind _effectiveKind(
    BaseState<S, E> source,
    BaseState<S, E> target,
    TransitionKind kind,
  ) {
    if (kind == .local &&
        !identical(source, target) &&
        target.hasLineage(source)) {
      return .local;
    }
    return .external;
  }

  BaseState<S, E>? _resolveLca(
    BaseState<S, E> source,
    BaseState<S, E> target,
    TransitionKind effectiveKind,
  ) {
    if (effectiveKind == .local) {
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
