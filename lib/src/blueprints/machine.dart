part of '../machine.dart';

/// Standard state machine blueprint accepting any [Enum] for entry and exit
/// ports.
///
/// Existing code writing `MachineBlueprint<MyState, MyEvent>(...)` continues
/// to work unchanged. To enable Dart dot-shorthand for port names (`.warm`,
/// `.abort`) and compile-time port type checking, use [PortMachineBlueprint].
typedef MachineBlueprint<S, E> = PortMachineBlueprint<S, E, Enum, Enum>;

/// The root entry point for a state machine definition with typed entry ([Ent])
/// and exit ([Ext]) port enums.
final class PortMachineBlueprint<S, E, Ent extends Enum, Ext extends Enum> {
  /// The optional name of the state machine.
  final String? name;

  /// The root state definition of the machine.
  final PortBasicBlueprint<S, E, Ent, Ext> root;

  /// Creates a new [PortMachineBlueprint] with the specified [name] and [root].
  const PortMachineBlueprint({this.name, required this.root});

  /// Compiles the blueprint into a runnable [Machine].
  ///
  /// Returns a tuple containing the compiled [Machine] (if successful) and a
  /// list of [ValidationError]s encountered during compilation.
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

    // Pass 2: Register and wire first-class EntryPoint / ExitPoint border
    // pseudostates directly on their owning states.
    final borderCompiler = _BorderPointCompiler<S, E>(
      machine: machine,
      statesMap: statesMap,
      defToState: defToState,
      errors: errors,
    );
    borderCompiler.registerDeclarations(root);
    borderCompiler.wireBorderBranches();

    // Pass 3: Resolve transition targets, initial states, joins, and cycles.
    final resolvedStates = Set<BaseState<S, E>>.identity();
    final incomingByJoin = <JoinState<S, E>, List<State<S, E>>>{};
    _resolveHierarchy(
      root,
      statesMap,
      defToState,
      resolvedStates,
      incomingByJoin,
      borderCompiler,
      errors,
    );
    _finalizeJoins(
      defToState,
      statesMap,
      incomingByJoin,
      borderCompiler,
      errors,
    );
    _detectPseudostateCycles(defToState, errors);
    // Pass 4: Finalize orthogonal exit-point barriers and border-point cycles.
    borderCompiler.finalize();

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
        hsm._hasStaticPseudostates = true;
        return _recordState(
          def,
          JunctionState<S, E>(def.id, hsm, parent: parent),
          statesMap,
          defToState,
          errors,
        );
      case ForkBlueprint<S, E>():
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
    _recordState(def, parallel, statesMap, defToState, errors);
    if (def.children.isEmpty) {
      errors.add(InvalidRegionError<S>(null, def.id));
    }
    for (final childDef in def.children) {
      if (childDef is! CompositeBlueprint<S, E> &&
          childDef is! ParallelBlueprint<S, E>) {
        errors.add(InvalidRegionError(childDef.id, def.id));
        continue;
      }
      final hasRegionDefer = switch (childDef) {
        CompositeBlueprint<S, E>(:final children, :final defer) =>
          children.isNotEmpty && defer.isNotEmpty,
        ParallelBlueprint<S, E>(:final defer) => defer.isNotEmpty,
        _ => false,
      };
      if (hasRegionDefer) {
        errors.add(
          InvalidRegionError(
            childDef.id,
            def.id,
            'Composite or parallel direct children of a ParallelState '
            '("${childDef.id}" in "${def.id}") are considered "regions" and '
            'cannot have deferrals (UML 2.5.1 §14.2.2 / PSSM §8.5.5: '
            'deferrableTrigger belongs to State, not Region). Move defer to '
            'substates inside "${childDef.id}" or onto "${def.id}" instead.',
          ),
        );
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
    _BorderPointCompiler<S, E> borderCompiler,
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
          borderCompiler,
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
          borderCompiler,
          errors,
        );
      case (final ForkBlueprint<S, E> fork, final ForkState<S, E> s):
        _resolveFork(fork, s, statesMap, borderCompiler, errors);
      case (final ChoiceBlueprint<S, E> choice, final ChoiceState<S, E> s):
        _resolveChoice(choice, s, statesMap, borderCompiler, errors);
      case (
        final JunctionBlueprint<S, E> junction,
        final JunctionState<S, E> s,
      ):
        _resolveJunction(junction, s, statesMap, borderCompiler, errors);
      case _:
        break;
    }
  }

  void _resolveChoice(
    ChoiceBlueprint<S, E> def,
    ChoiceState<S, E> choice,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    final defaultDef = def.defaultTransition;
    final defaultHandler = _resolveBranch(
      choice,
      targetId: defaultDef.target,
      entry: defaultDef.entry,
      exit: defaultDef.exit,
      owner: defaultDef.owner,
      guard: null,
      action: defaultDef.action,
      kind: defaultDef.kind,
      history: defaultDef.history,
      statesMap: statesMap,
      borderCompiler: borderCompiler,
      errors: errors,
      missingContext: 'default transition',
      joinContext: 'choice default',
      historyPrefix: 'choice default transition',
    );
    if (defaultHandler != null) {
      choice.defaultChoice = defaultHandler;
    }

    for (final trans in def.transitions) {
      for (final branch in trans.transitions) {
        final handler = _resolveBranch(
          choice,
          targetId: branch.target,
          entry: branch.entry,
          exit: branch.exit,
          owner: branch.owner,
          guard: branch.guard,
          action: branch.action,
          kind: branch.kind,
          history: branch.history,
          statesMap: statesMap,
          borderCompiler: borderCompiler,
          errors: errors,
          missingContext: 'choice option',
          joinContext: 'choice option',
          historyPrefix: 'choice optional transition',
        );
        if (handler != null) {
          choice.choiceOptions.add(handler);
        }
      }
    }
  }

  void _resolveJunction(
    JunctionBlueprint<S, E> def,
    JunctionState<S, E> junction,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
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
      final handler = _resolveBranch(
        junction,
        targetId: branchDef.target,
        entry: branchDef.entry,
        exit: branchDef.exit,
        owner: branchDef.owner,
        guard: branchDef.guard,
        action: branchDef.action,
        kind: branchDef.kind,
        history: branchDef.history,
        statesMap: statesMap,
        borderCompiler: borderCompiler,
        errors: errors,
        missingContext: 'junction transition',
        joinContext: 'junction',
        historyPrefix: 'junction transition',
      );
      if (handler != null) {
        junction.branches.add(handler);
      }
    }

    if (def.defaultTransition case final defaultDef?) {
      junction.defaultBranch = _resolveBranch(
        junction,
        targetId: defaultDef.target,
        entry: defaultDef.entry,
        exit: defaultDef.exit,
        owner: defaultDef.owner,
        guard: null,
        action: defaultDef.action,
        kind: defaultDef.kind,
        history: defaultDef.history,
        statesMap: statesMap,
        borderCompiler: borderCompiler,
        errors: errors,
        missingContext: 'junction default transition',
        joinContext: 'junction default',
        historyPrefix: 'junction default transition',
      );
    }
  }

  EventHandler<S, E>? _resolveBranch(
    BaseState<S, E> source, {
    required S? targetId,
    Enum? entry,
    Enum? exit,
    S? owner,
    required GuardFunction<E?, Object?>? guard,
    required ActionFunction<E?, Object?>? action,
    required TransitionKind kind,
    required HistoryType history,
    required Map<S, BaseState<S, E>> statesMap,
    required _BorderPointCompiler<S, E> borderCompiler,
    required List<ValidationError> errors,
    required String missingContext,
    required String joinContext,
    required String historyPrefix,
  }) {
    if (entry != null || exit != null || owner != null) {
      final target = borderCompiler.resolveIncomingTarget(
        source,
        targetId: targetId,
        entry: entry,
        exit: exit,
        explicitOwner: owner,
        history: history,
      );
      if (target == null) return null;
      return _buildBorderEventHandler(
        source,
        target,
        borderCompiler: borderCompiler,
        guard: guard,
        action: action,
        kind: kind,
        errors: errors,
      );
    }

    if (targetId == null) {
      errors.add(
        TransitionError<S>(
          source.id,
          null,
          '$missingContext must specify a target state',
        ),
      );
      return null;
    }

    final target = statesMap[targetId];
    if (target == null) {
      errors.add(MissingStateError<S>(targetId, source.id, missingContext));
      return null;
    }
    _rejectNonCompletionJoinTarget(target, source.id, joinContext, errors);

    final effectiveKind = _effectiveKind(source, target, kind);
    final handler = EventHandler<S, E>(
      target: target,
      guard: guard,
      action: action,
      kind: effectiveKind,
      history: history,
    );
    _validateParallelHistory(
      source,
      target,
      history,
      errors,
      prefix: historyPrefix,
    );
    final lca = _resolveLca(source, target, effectiveKind);
    handler.lca = lca;
    _validateOrthogonalTransition(source, target, lca, errors);
    return handler;
  }

  EventHandler<S, E> _buildBorderEventHandler(
    BaseState<S, E> source,
    BaseState<S, E> target, {
    required _BorderPointCompiler<S, E> borderCompiler,
    required GuardFunction<E?, Object?>? guard,
    required ActionFunction<E?, Object?>? action,
    required TransitionKind kind,
    required List<ValidationError> errors,
  }) {
    final (effectiveKind, lca) = _borderEdgeGeometry(
      source,
      target,
      kind,
      borderCompiler,
      errors,
    );
    return EventHandler<S, E>(
      target: target,
      guard: guard,
      action: action,
      kind: effectiveKind,
    )..lca = lca;
  }

  void _resolveFork(
    ForkBlueprint<S, E> def,
    ForkState<S, E> fork,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    _populateForkBranches(def, fork, statesMap, borderCompiler, errors);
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
    final lca = targets.lca();
    if (lca is! ParallelState<S, E>) {
      errors.add(
        ForkValidationError(
          fork.id,
          'The Lowest Common Ancestor of all fork targets must be a '
          'ParallelState. Found: $lca',
        ),
      );
      return;
    }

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

    if (fork.children.length > p.regions.length) {
      errors.add(
        ForkValidationError(
          fork.id,
          'Number of fork targets (${fork.children.length}) exceeds the number '
          'of orthogonal regions (${p.regions.length}) in $p.',
        ),
      );
    }
    _validateForkRegions(fork, p, targets, errors);
  }

  void _populateForkBranches(
    ForkBlueprint<S, E> def,
    ForkState<S, E> fork,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    for (final transDef in def.transitions) {
      final target = _resolveForkBranchTarget(
        def,
        fork,
        transDef,
        statesMap,
        borderCompiler,
        errors,
      );
      if (target == null) continue;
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
  }

  BaseState<S, E>? _resolveForkBranchTarget(
    ForkBlueprint<S, E> def,
    ForkState<S, E> fork,
    ForkTransitionBlueprint<S, E> transDef,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (transDef.entry != null) {
      return borderCompiler.resolveIncomingTarget(
        fork,
        targetId: transDef.target,
        entry: transDef.entry,
        exit: null,
        explicitOwner: null,
        history: transDef.history,
      );
    }
    final target = statesMap[transDef.target];
    if (target == null) {
      errors.add(MissingStateError(transDef.target, def.id, 'fork branch'));
      return null;
    }
    _rejectNonCompletionJoinTarget(target, def.id, 'fork', errors);
    return target;
  }

  void _validateForkRegions(
    ForkState<S, E> fork,
    ParallelState<S, E> p,
    List<BaseState<S, E>> targets,
    List<ValidationError> errors,
  ) {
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
      if (region is! State<S, E>) {
        errors.add(
          ForkValidationError(
            fork.id,
            'Target $target does not belong to an orthogonal region of $p.',
          ),
        );
        continue;
      }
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
    _BorderPointCompiler<S, E> borderCompiler,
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
    } else if (def.initialAction != null) {
      errors.add(
        TransitionError<S>(
          def.id,
          null,
          'initialAction cannot be set without an initial state',
        ),
      );
    }

    state.shallowHistoryDefault = _resolveHistoryDefault(
      def.shallowHistoryDefault,
      def.id,
      state,
      'shallow history default',
      statesMap,
      borderCompiler,
      errors,
    );
    state.deepHistoryDefault = _resolveHistoryDefault(
      def.deepHistoryDefault,
      def.id,
      state,
      'deep history default',
      statesMap,
      borderCompiler,
      errors,
    );

    _resolveTransitions(
      def.id,
      state,
      def.on,
      statesMap,
      borderCompiler,
      errors,
    );
    _resolveCompletions(
      def.id,
      state,
      def.completion,
      statesMap,
      incomingByJoin,
      borderCompiler,
      errors,
    );
    _resolveAfter(def.id, state, def.after, statesMap, borderCompiler, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(
        childDef,
        statesMap,
        defToState,
        resolvedStates,
        incomingByJoin,
        borderCompiler,
        errors,
      );
    }
  }

  (BaseState<S, E>, StateFunction?)? _resolveHistoryDefault(
    HistoryDefaultBlueprint<S>? defaultDef,
    S stateId,
    State<S, E> state,
    String context,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (defaultDef == null) return null;
    if (defaultDef.entry != null) {
      final ownerState = statesMap[defaultDef.target];
      if (ownerState != null && !ownerState.isDescendantOf(state)) {
        errors.add(InvalidInitialStateError(defaultDef.target, stateId));
        return null;
      }
      final target = borderCompiler.resolveIncomingTarget(
        state,
        targetId: defaultDef.target,
        entry: defaultDef.entry,
        exit: null,
        explicitOwner: null,
        history: .none,
      );
      if (target == null) return null;
      return (target, defaultDef.action);
    }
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
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    _resolveTransitions(
      def.id,
      state,
      def.on,
      statesMap,
      borderCompiler,
      errors,
    );
    _resolveCompletions(
      def.id,
      state,
      def.completion,
      statesMap,
      incomingByJoin,
      borderCompiler,
      errors,
    );
    _resolveAfter(def.id, state, def.after, statesMap, borderCompiler, errors);

    for (final childDef in def.children) {
      _resolveHierarchy(
        childDef,
        statesMap,
        defToState,
        resolvedStates,
        incomingByJoin,
        borderCompiler,
        errors,
      );
    }
  }

  void _resolveTransitions(
    S stateId,
    State<S, E> state,
    Map<E, TransitionBlueprint<S, E>>? on,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (on == null) return;
    for (final MapEntry(key: event, value: transDef) in on.entries) {
      for (final subDef in transDef.transitions) {
        _resolveTransitionDefinition(
          subDef,
          statesMap,
          borderCompiler,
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
    List<CompletionBlueprint<S>>? completions,
    Map<S, BaseState<S, E>> statesMap,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    _BorderPointCompiler<S, E> borderCompiler,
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
        borderCompiler,
        errors,
      );
    }
  }

  void _resolveCompletionDefinition(
    CompletionBlueprint<S> compDef,
    S stateId,
    State<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    Map<JoinState<S, E>, List<State<S, E>>> incomingByJoin,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (compDef.entry != null ||
        compDef.exit != null ||
        compDef.owner != null) {
      _resolveBorderCompletion(compDef, state, borderCompiler, errors);
      return;
    }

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

  void _resolveBorderCompletion(
    CompletionBlueprint<S> compDef,
    State<S, E> state,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    final target = borderCompiler.resolveIncomingTarget(
      state,
      targetId: compDef.target,
      entry: compDef.entry,
      exit: compDef.exit,
      explicitOwner: compDef.owner,
      history: compDef.history,
    );
    if (target == null) return;
    final (effectiveKind, lca) = _borderEdgeGeometry(
      state,
      target,
      compDef.kind,
      borderCompiler,
      errors,
    );
    state.addCompletionHandler(
      target: target,
      guard: compDef.guard,
      action: compDef.action,
      kind: effectiveKind,
    );
    state.completionHandlers.last.lca = lca;
  }

  (TransitionKind, BaseState<S, E>?) _borderEdgeGeometry(
    BaseState<S, E> source,
    BaseState<S, E> target,
    TransitionKind requestedKind,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (target is ExitPointState<S, E>) {
      return (.local, target.owner);
    }
    if (target is EntryPointState<S, E>) {
      borderCompiler.validateEntryTransitionKind(source, target, requestedKind);
    }
    final geometryTarget = target is EntryPointState<S, E>
        ? target.owner
        : target;
    final effectiveKind = _effectiveKind(source, geometryTarget, requestedKind);
    final lca = _resolveLca(source, geometryTarget, effectiveKind);
    if (target is EntryPointState<S, E>) {
      _validateOrthogonalTransition(source, target.owner, lca, errors);
    }
    return (effectiveKind, lca);
  }

  void _resolveAfter(
    S stateId,
    State<S, E> state,
    List<AfterBlueprint<S>>? after,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (after == null) return;
    for (final afterDef in after) {
      _resolveAfterDefinition(
        afterDef,
        stateId,
        state,
        statesMap,
        borderCompiler,
        errors,
      );
    }
  }

  void _resolveAfterDefinition(
    AfterBlueprint<S> afterDef,
    S stateId,
    State<S, E> state,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    if (afterDef.duration < Duration.zero) {
      errors.add(
        TransitionError(
          stateId,
          afterDef.target,
          'after transition duration must be non-negative: '
          '${afterDef.duration}',
        ),
      );
    }
    if (afterDef.entry != null ||
        afterDef.exit != null ||
        afterDef.owner != null) {
      _resolveBorderAfter(afterDef, state, borderCompiler, errors);
      return;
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
    if (target == null) return;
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

  void _resolveBorderAfter(
    AfterBlueprint<S> afterDef,
    State<S, E> state,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    final target = borderCompiler.resolveIncomingTarget(
      state,
      targetId: afterDef.target,
      entry: afterDef.entry,
      exit: afterDef.exit,
      explicitOwner: afterDef.owner,
      history: afterDef.history,
    );
    if (target == null) return;
    final (effectiveKind, lca) = _borderEdgeGeometry(
      state,
      target,
      afterDef.kind,
      borderCompiler,
      errors,
    );
    final handler = state.addAfterHandler(
      duration: afterDef.duration,
      target: target,
      guard: afterDef.guard,
      action: afterDef.action,
      kind: effectiveKind,
    );
    handler.lca = lca;
  }

  void _resolveTransitionDefinition(
    TransitionBlueprint<S, E> transDef,
    Map<S, BaseState<S, E>> statesMap,
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
    S stateId,
    E event,
    State<S, E> state,
  ) {
    if (transDef.entry != null ||
        transDef.exit != null ||
        transDef.owner != null) {
      final target = borderCompiler.resolveIncomingTarget(
        state,
        targetId: transDef.target,
        entry: transDef.entry,
        exit: transDef.exit,
        explicitOwner: transDef.owner,
        history: transDef.history,
      );
      if (target == null) return;
      final built = _buildBorderEventHandler(
        state,
        target,
        borderCompiler: borderCompiler,
        guard: transDef.guard,
        action: transDef.action,
        kind: transDef.kind,
        errors: errors,
      );
      (state.handlers[event] ??= []).add(built);
      return;
    }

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

    handlers.last
      ..lca = lca
      .._isUpwardLocal =
          target is State<S, E> &&
          effectiveKind == .local &&
          transDef.history == .none &&
          target.isAncestorOf(state);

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
    _BorderPointCompiler<S, E> borderCompiler,
    List<ValidationError> errors,
  ) {
    for (final MapEntry(key: def, value: state) in defToState.entries) {
      if (def is JoinBlueprint<S, E> && state is JoinState<S, E>) {
        final incoming = incomingByJoin[state] ?? <State<S, E>>[];
        final sourceParallel = _validateJoinIncoming(state, incoming, errors);
        _resolveJoinOutgoing(
          def,
          state,
          sourceParallel,
          statesMap,
          borderCompiler,
          errors,
        );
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
    _BorderPointCompiler<S, E> borderCompiler,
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
        entry: outDef.entry,
        exit: outDef.exit,
        owner: outDef.owner,
        guard: outDef.guard,
        action: outDef.action,
        kind: outDef.kind,
        history: outDef.history,
        joinId: def.id,
        join: join,
        sourceParallel: sourceParallel,
        statesMap: statesMap,
        borderCompiler: borderCompiler,
        errors: errors,
        context: 'join outgoing transition',
      );
      if (handler != null) join.outgoing.add(handler);
    }

    if (def.defaultTransition case final defaultDef?) {
      join.defaultOutgoing = _resolveJoinOutgoingBranch(
        targetId: defaultDef.target,
        entry: defaultDef.entry,
        exit: defaultDef.exit,
        owner: defaultDef.owner,
        guard: null,
        action: defaultDef.action,
        kind: defaultDef.kind,
        history: defaultDef.history,
        joinId: def.id,
        join: join,
        sourceParallel: sourceParallel,
        statesMap: statesMap,
        borderCompiler: borderCompiler,
        errors: errors,
        context: 'join default transition',
      );
    }
  }

  CompletionHandler<S, E>? _resolveJoinOutgoingBranch({
    required S? targetId,
    Enum? entry,
    Enum? exit,
    S? owner,
    required bool Function()? guard,
    required void Function()? action,
    required TransitionKind kind,
    required HistoryType history,
    required S joinId,
    required JoinState<S, E> join,
    required ParallelState<S, E>? sourceParallel,
    required Map<S, BaseState<S, E>> statesMap,
    required _BorderPointCompiler<S, E> borderCompiler,
    required List<ValidationError> errors,
    required String context,
  }) {
    if (entry != null || exit != null || owner != null) {
      final target = borderCompiler.resolveIncomingTarget(
        entry != null ? join : (sourceParallel ?? join),
        targetId: targetId,
        entry: entry,
        exit: exit,
        explicitOwner: owner,
        history: history,
      );
      if (target == null) return null;
      return _buildJoinBorderHandler(
        target,
        sourceParallel: sourceParallel,
        guard: guard,
        action: action,
        kind: kind,
        errors: errors,
      );
    }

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

  CompletionHandler<S, E> _buildJoinBorderHandler(
    BaseState<S, E> target, {
    required ParallelState<S, E>? sourceParallel,
    required bool Function()? guard,
    required void Function()? action,
    required TransitionKind kind,
    required List<ValidationError> errors,
  }) {
    if (target is ExitPointState<S, E>) {
      return CompletionHandler<S, E>(
        target: target,
        guard: guard,
        action: action,
        kind: .local,
      )..lca = target.owner;
    }
    final geometryTarget = target is EntryPointState<S, E>
        ? target.owner
        : target;
    final effectiveKind = switch (sourceParallel) {
      null => kind,
      final p
          when identical(p, geometryTarget) ||
              p.isAncestorOf(geometryTarget) ||
              (target is EntryPointState<S, E> &&
                  geometryTarget.isAncestorOf(p)) =>
        TransitionKind.external,
      final p => _effectiveKind(p, geometryTarget, kind),
    };
    final handler = CompletionHandler<S, E>(
      target: target,
      guard: guard,
      action: action,
      kind: effectiveKind,
    );
    if (sourceParallel != null) {
      final lca = _resolveLca(sourceParallel, geometryTarget, effectiveKind);
      handler.lca = lca;
      if (target is EntryPointState<S, E>) {
        _validateOrthogonalTransition(
          sourceParallel,
          target.owner,
          lca,
          errors,
        );
      }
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
      ?def.defaultTransition.target,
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
}

void _validateParallelHistory<S, E>(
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
TransitionKind _effectiveKind<S, E>(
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

BaseState<S, E>? _resolveLca<S, E>(
  BaseState<S, E> source,
  BaseState<S, E> target,
  TransitionKind effectiveKind,
) {
  if (effectiveKind == .local) {
    return source.isAncestorOf(target) ? source : target;
  }
  return lowestCommonAncestor(source, target);
}

void _validateOrthogonalTransition<S, E>(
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

/// Extension to provide [copyWith] and tree helpers for [PortMachineBlueprint].
extension MachineBlueprintX<S, E, Ent extends Enum, Ext extends Enum>
    on PortMachineBlueprint<S, E, Ent, Ext> {
  /// Creates a copy of this [PortMachineBlueprint] with the specified fields
  /// replaced.
  PortMachineBlueprint<S, E, Ent, Ext> copyWith({
    ({String? to})? name,
    PortBasicBlueprint<S, E, Ent, Ext>? root,
  }) {
    return PortMachineBlueprint<S, E, Ent, Ext>(
      name: name != null ? name.to : this.name,
      root: root ?? this.root,
    );
  }

  /// Recursively searches for a state with the given [id] in this blueprint
  /// tree.
  PortBasicBlueprint<S, E, Ent, Ext>? findState(S id) => root.findState(id);

  /// Recursively searches for a state with the given [id] and replaces it
  /// using the [transform] function.
  PortMachineBlueprint<S, E, Ent, Ext> replaceState(
    S id,
    PortBasicBlueprint<S, E, Ent, Ext> Function(
      PortBasicBlueprint<S, E, Ent, Ext> found,
    )
    transform,
  ) {
    final updatedRoot = root.replaceState(id, transform);
    if (identical(updatedRoot, root)) return this;
    return copyWith(root: updatedRoot);
  }
}
