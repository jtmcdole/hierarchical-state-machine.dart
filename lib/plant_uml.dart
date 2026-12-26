import 'hierarchical_state_machine.dart';

/// Supported separators for parallel regions in PlantUML.
enum ParallelSeparator {
  /// Horizontal separator (`--`).
  horizontal('--'),

  /// Vertical separator (`||`).
  vertical('||');

  /// The PlantUML string representation of the separator.
  final String value;

  const ParallelSeparator(this.value);
}

/// An encoder that converts a [MachineBlueprint] into a PlantUML string.
final class PlantUmlEncoder<S, E> {
  /// Options for configuring the layout direction (e.g., 'left to right').
  final String? direction;

  /// Custom PlantUML skin parameters to include in the output.
  final List<String> skinparams;

  /// The separator to use for parallel regions.
  final ParallelSeparator parallelSeparator;

  /// Creates a new [PlantUmlEncoder] with the specified options.
  const PlantUmlEncoder({
    this.direction,
    this.skinparams = const [],
    this.parallelSeparator = .horizontal,
  });

  /// Encodes the given [blueprint] into a PlantUML string.
  String encode(MachineBlueprint<S, E> blueprint) {
    // Pass 1: Identify every ParallelBlueprint whose concurrent region
    // separators (`--` / `||`) must be omitted because PlantUML rejects edges
    // crossing `--`/`||` region boundaries (and cross-region pseudostates).
    final aliases = _StateAliases<S>(blueprint.root);
    final joinAncestors = _collectJoinAncestors(blueprint.root);
    final crossBoundaryParallels = _collectCrossBoundaryParallels(
      blueprint.root,
      joinAncestors,
    );

    final buffer = StringBuffer();
    buffer.writeln('@startuml');

    if (blueprint.name != null) {
      buffer.writeln('title ${blueprint.name}');
    }

    if (direction != null) {
      buffer.writeln('$direction direction');
    }

    for (final param in skinparams) {
      buffer.writeln('skinparam $param');
    }

    // Pass 2: Recursively emit state declarations, nested regions, internal
    // state details, and initial pointers (after child blocks).
    _encodeState(
      blueprint.root,
      buffer,
      0,
      aliases,
      crossBoundaryParallels: crossBoundaryParallels,
    );

    // Pass 3: Recursively emit all external transition arrows after every
    // state block has been declared.
    _encodeTransitions(
      blueprint.root,
      buffer,
      aliases,
      const [],
      joinAncestors,
    );

    buffer.writeln('@enduml');
    return '$buffer';
  }

  Map<S, List<BasicBlueprint<S, E>>> _collectJoinAncestors(
    BasicBlueprint<S, E> root,
  ) {
    final joinIds = <S>{};
    final incomingPaths = <S, List<List<BasicBlueprint<S, E>>>>{};
    _scanJoinSources(root, const [], joinIds, incomingPaths);

    final result = <S, List<BasicBlueprint<S, E>>>{};
    for (final joinId in joinIds) {
      final paths = incomingPaths[joinId];
      if (paths == null || paths.isEmpty) continue;
      final prefixLen = _commonPrefixLength(paths);
      if (prefixLen > 0 &&
          paths.first[prefixLen - 1] is ParallelBlueprint<S, E>) {
        result[joinId] = paths.first.sublist(0, prefixLen - 1);
      }
    }
    return result;
  }

  void _scanJoinSources(
    BasicBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
    Set<S> joinIds,
    Map<S, List<List<BasicBlueprint<S, E>>>> incomingPaths,
  ) {
    if (node is JoinBlueprint<S, E>) {
      joinIds.add(node.id);
      return;
    }
    final (completions, children) = switch (node) {
      CompositeBlueprint<S, E>(:final completion, :final children) ||
      ParallelBlueprint<S, E>(
        :final completion,
        :final children,
      ) => (completion, children),
      _ => (null, null),
    };
    if (completions != null) {
      final path = [...ancestors, node];
      for (final comp in completions) {
        if (comp.entry == null && comp.exit == null && comp.target != null) {
          (incomingPaths[comp.target as S] ??= []).add(path);
        }
      }
    }
    if (children == null) return;
    final childAncestors = [...ancestors, node];
    for (final child in children) {
      _scanJoinSources(child, childAncestors, joinIds, incomingPaths);
    }
  }

  int _commonPrefixLength(List<List<BasicBlueprint<S, E>>> paths) {
    var length = paths.first.length;
    for (var p = 1; p < paths.length; p++) {
      final other = paths[p];
      var i = 0;
      while (i < length &&
          i < other.length &&
          identical(paths.first[i], other[i])) {
        i++;
      }
      length = i;
    }
    return length;
  }

  String _formatStateId(S id, _StateAliases<S> aliases) => aliases.aliasFor(id);

  String _stateHeader(S id, _StateAliases<S> aliases) => aliases.headerFor(id);

  Set<S> _collectCrossBoundaryParallels(
    BasicBlueprint<S, E> root,
    Map<S, List<BasicBlueprint<S, E>>> joinAncestors,
  ) {
    final pathsById = <S, List<BasicBlueprint<S, E>>>{};
    final crossBoundary = <S>{};
    _indexBlueprintPaths(root, const [], pathsById, crossBoundary);
    _scanCrossBoundaryEdges(
      root,
      const [],
      pathsById,
      joinAncestors,
      crossBoundary,
    );
    return crossBoundary;
  }

  bool _indexBlueprintPaths(
    BasicBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
    Map<S, List<BasicBlueprint<S, E>>> pathsById,
    Set<S> crossBoundary, {
    bool insideParallel = false,
  }) {
    final path = [...ancestors, node];
    pathsById.putIfAbsent(node.id, () => path);
    switch (node) {
      case ForkBlueprint<S, E>() || JoinBlueprint<S, E>():
        return true;
      case ParallelBlueprint<S, E>(
        :final children,
        :final entryPoints,
        :final exitPoints,
      ):
        var hasCross = entryPoints.isNotEmpty || exitPoints.isNotEmpty;
        for (final child in children) {
          if (_indexBlueprintPaths(
            child,
            path,
            pathsById,
            crossBoundary,
            insideParallel: true,
          )) {
            hasCross = true;
          }
        }
        if (hasCross) crossBoundary.add(node.id);
        return hasCross;
      case CompositeBlueprint<S, E>(
        :final children,
        :final entryPoints,
        :final exitPoints,
      ):
        var hasCross =
            insideParallel && (entryPoints.isNotEmpty || exitPoints.isNotEmpty);
        for (final child in children) {
          if (_indexBlueprintPaths(
            child,
            path,
            pathsById,
            crossBoundary,
            insideParallel: insideParallel,
          )) {
            hasCross = true;
          }
        }
        return hasCross;
      case ChoiceBlueprint<S, E>() ||
          JunctionBlueprint<S, E>() ||
          FinalBlueprint<S, E>() ||
          TerminateBlueprint<S, E>():
        return false;
    }
  }

  void _scanCrossBoundaryEdges(
    BasicBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
    Map<S, List<BasicBlueprint<S, E>>> pathsById,
    Map<S, List<BasicBlueprint<S, E>>> joinAncestors,
    Set<S> crossBoundary,
  ) {
    final srcPath = pathsById[node.id];
    if (srcPath != null) {
      for (final targetId in _outgoingTargetIds(
        node,
        ancestors,
        joinAncestors,
      )) {
        final tgtPath = pathsById[targetId];
        if (tgtPath != null) {
          _markExitedParallels(srcPath, tgtPath, crossBoundary);
          _markExitedParallels(tgtPath, srcPath, crossBoundary);
        }
      }
    }
    final children = switch (node) {
      CompositeBlueprint<S, E>(:final children) ||
      ParallelBlueprint<S, E>(:final children) => children,
      _ => null,
    };
    if (children == null) return;
    final childAncestors = [...ancestors, node];
    for (final child in children) {
      _scanCrossBoundaryEdges(
        child,
        childAncestors,
        pathsById,
        joinAncestors,
        crossBoundary,
      );
    }
  }

  void _markExitedParallels(
    List<BasicBlueprint<S, E>> insidePath,
    List<BasicBlueprint<S, E>> otherPath,
    Set<S> crossBoundary,
  ) {
    for (var i = 0; i < insidePath.length - 1; i++) {
      final node = insidePath[i];
      if (node is! ParallelBlueprint<S, E>) continue;
      final staysInRegion =
          otherPath.length > i + 1 &&
          identical(otherPath[i + 1], insidePath[i + 1]);
      if (!staysInRegion) {
        crossBoundary.add(node.id);
      }
    }
  }

  Iterable<S> _outgoingTargetIds(
    BasicBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
    Map<S, List<BasicBlueprint<S, E>>> joinAncestors,
  ) => switch (node) {
    CompositeBlueprint<S, E>() => _stateTargetIds(
      node,
      ancestors,
      on: node.on,
      completion: node.completion,
      after: node.after,
      entryPoints: node.entryPoints,
      exitPoints: node.exitPoints,
      extraTargets: [
        ?node.initial,
        ?node.shallowHistoryDefault?.target,
        ?node.deepHistoryDefault?.target,
      ],
    ),
    ParallelBlueprint<S, E>() => _stateTargetIds(
      node,
      ancestors,
      on: node.on,
      completion: node.completion,
      after: node.after,
      entryPoints: node.entryPoints,
      exitPoints: node.exitPoints,
    ),
    ChoiceBlueprint<S, E>() => [
      ?_resolveEdgeTargetId(
        ancestors,
        target: node.defaultTransition.target,
        exit: node.defaultTransition.exit,
        owner: node.defaultTransition.owner,
      ),
      for (final trans in node.transitions)
        for (final b in trans.transitions)
          ?_resolveEdgeTargetId(
            ancestors,
            target: b.target,
            exit: b.exit,
            owner: b.owner,
          ),
    ],
    JunctionBlueprint<S, E>() => [
      if (node.defaultTransition case final def?)
        ?_resolveEdgeTargetId(
          ancestors,
          target: def.target,
          exit: def.exit,
          owner: def.owner,
        ),
      for (final trans in node.transitions)
        for (final b in trans.transitions)
          ?_resolveEdgeTargetId(
            ancestors,
            target: b.target,
            exit: b.exit,
            owner: b.owner,
          ),
    ],
    ForkBlueprint<S, E>() => [for (final t in node.transitions) t.target],
    JoinBlueprint<S, E>() => _joinTargetIds(
      node,
      joinAncestors[node.id] ?? ancestors,
    ),
    FinalBlueprint<S, E>() || TerminateBlueprint<S, E>() => const [],
  };

  List<S> _joinTargetIds(
    JoinBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
  ) => [
    if (node.defaultTransition case final def?)
      ?_resolveEdgeTargetId(
        ancestors,
        target: def.target,
        exit: def.exit,
        owner: def.owner,
      ),
    for (final t in node.transitions)
      ?_resolveEdgeTargetId(
        ancestors,
        target: t.target,
        exit: t.exit,
        owner: t.owner,
      ),
  ];

  List<S> _stateTargetIds(
    BasicBlueprint<S, E> ownerDef,
    List<BasicBlueprint<S, E>> ancestors, {
    required Map<E, TransitionBlueprint<S, E>>? on,
    required List<CompletionBlueprint<S>>? completion,
    required List<AfterBlueprint<S>>? after,
    required Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    required Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
    List<S> extraTargets = const [],
  }) => [
    ...extraTargets,
    if (on != null)
      for (final trans in on.values)
        for (final b in trans.transitions)
          ?_resolveEdgeTargetId(
            ancestors,
            target: b.target,
            exit: b.exit,
            owner: b.owner,
          ),
    if (completion != null)
      for (final c in completion)
        ?_resolveEdgeTargetId(
          ancestors,
          target: c.target,
          exit: c.exit,
          owner: c.owner,
        ),
    if (after != null)
      for (final a in after)
        ?_resolveEdgeTargetId(
          ancestors,
          target: a.target,
          exit: a.exit,
          owner: a.owner,
        ),
    ..._borderTargetIds(ownerDef, ancestors, entryPoints, exitPoints),
  ];

  List<S> _borderTargetIds(
    BasicBlueprint<S, E> ownerDef,
    List<BasicBlueprint<S, E>> ancestors,
    Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
  ) => [
    for (final trans in entryPoints.values)
      for (final b in trans.branches)
        ?_resolveEdgeTargetId(
          b.owner == null && ownerDef is CompositeBlueprint<S, E>
              ? [ownerDef]
              : const [],
          target: b.target,
          exit: b.exit,
          owner: b.owner,
        ),
    for (final trans in exitPoints.values)
      for (final b in trans.branches)
        ?_resolveEdgeTargetId(
          ancestors,
          target: b.target,
          exit: b.exit,
          owner: b.owner,
        ),
  ];

  S? _resolveEdgeTargetId(
    List<BasicBlueprint<S, E>> ancestors, {
    S? target,
    Enum? exit,
    S? owner,
  }) => exit != null ? _resolveExitOwner(ancestors, exit, owner) : target;

  void _encodeState(
    BasicBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    _StateAliases<S> aliases, {
    required Set<S> crossBoundaryParallels,
  }) {
    final spaces = '  ' * indent;

    switch (definition) {
      case ChoiceBlueprint<S, E>():
        buffer.writeln(
          '${spaces}state ${_stateHeader(definition.id, aliases)} <<choice>>',
        );
      case JunctionBlueprint<S, E>():
        buffer.writeln(
          '${spaces}state ${_stateHeader(definition.id, aliases)} <<junction>>',
        );
      case ForkBlueprint<S, E>():
        buffer.writeln(
          '${spaces}state ${_stateHeader(definition.id, aliases)} <<fork>>',
        );
      case JoinBlueprint<S, E>():
        buffer.writeln(
          '${spaces}state ${_stateHeader(definition.id, aliases)} <<join>>',
        );
      case FinalBlueprint<S, E>() || TerminateBlueprint<S, E>():
        buffer.writeln(
          '${spaces}state ${_stateHeader(definition.id, aliases)} <<end>>',
        );
      case ParallelBlueprint<S, E>():
        _encodeParallelState(
          definition,
          buffer,
          indent,
          spaces,
          aliases,
          crossBoundaryParallels: crossBoundaryParallels,
        );
      case CompositeBlueprint<S, E>():
        _encodeCompositeState(
          definition,
          buffer,
          indent,
          spaces,
          aliases,
          crossBoundaryParallels: crossBoundaryParallels,
        );
    }
  }

  void _encodeParallelState(
    ParallelBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces,
    _StateAliases<S> aliases, {
    required Set<S> crossBoundaryParallels,
  }) {
    final suppressSeparator = crossBoundaryParallels.contains(definition.id);
    buffer.writeln('${spaces}state ${_stateHeader(definition.id, aliases)} {');
    _encodeStateDetails(
      id: definition.id,
      entry: definition.entry,
      doActivity: definition.doActivity,
      exit: definition.exit,
      on: definition.on,
      completion: definition.completion,
      after: definition.after,
      defer: definition.defer,
      buffer: buffer,
      indent: indent + 1,
      aliases: aliases,
    );
    for (var i = 0; i < definition.children.length; i++) {
      // Omit region separators when an edge crosses this parallel state's
      // region boundaries so PlantUML renders without syntax errors.
      if (i > 0 && !suppressSeparator) {
        buffer.writeln('$spaces  ${parallelSeparator.value}');
      }
      _encodeState(
        definition.children[i],
        buffer,
        indent + 1,
        aliases,
        crossBoundaryParallels: crossBoundaryParallels,
      );
    }
    _encodeBorderPointDeclarations(
      definition.id,
      definition.entryPoints,
      definition.exitPoints,
      buffer,
      spaces,
      aliases,
    );
    buffer.writeln('$spaces}');
  }

  void _encodeCompositeState(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces,
    _StateAliases<S> aliases, {
    required Set<S> crossBoundaryParallels,
  }) {
    buffer.writeln('${spaces}state ${_stateHeader(definition.id, aliases)} {');
    _encodeStateDetails(
      id: definition.id,
      entry: definition.entry,
      doActivity: definition.doActivity,
      exit: definition.exit,
      on: definition.on,
      completion: definition.completion,
      after: definition.after,
      defer: definition.defer,
      buffer: buffer,
      indent: indent + 1,
      aliases: aliases,
    );
    for (final child in definition.children) {
      _encodeState(
        child,
        buffer,
        indent + 1,
        aliases,
        crossBoundaryParallels: crossBoundaryParallels,
      );
    }
    _encodeBorderPointDeclarations(
      definition.id,
      definition.entryPoints,
      definition.exitPoints,
      buffer,
      spaces,
      aliases,
    );
    if (definition.initial case final initialId?) {
      buffer.write('$spaces  [*] --> ${_formatStateId(initialId, aliases)}');
      if (definition.initialAction != null) {
        buffer.write(' : / Action()');
      }
      buffer.writeln();
    }
    _encodeHistoryDefault(
      '[H]',
      definition.shallowHistoryDefault,
      buffer,
      spaces,
      aliases,
    );
    _encodeHistoryDefault(
      '[H*]',
      definition.deepHistoryDefault,
      buffer,
      spaces,
      aliases,
    );
    buffer.writeln('$spaces}');
  }

  void _encodeBorderPointDeclarations(
    S ownerId,
    Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
    StringBuffer buffer,
    String spaces,
    _StateAliases<S> aliases,
  ) {
    for (final port in entryPoints.keys) {
      final header = aliases.borderHeaderFor(ownerId, port, isEntry: true);
      buffer.writeln('$spaces  state $header <<entryPoint>>');
    }
    for (final port in exitPoints.keys) {
      final header = aliases.borderHeaderFor(ownerId, port, isEntry: false);
      buffer.writeln('$spaces  state $header <<exitPoint>>');
    }
  }

  void _encodeHistoryDefault(
    String pseudo,
    HistoryDefaultBlueprint<S>? historyDefault,
    StringBuffer buffer,
    String spaces,
    _StateAliases<S> aliases,
  ) {
    if (historyDefault == null) return;
    final targetAlias = historyDefault.entry != null
        ? aliases.borderAliasFor(
            historyDefault.target,
            historyDefault.entry!,
            isEntry: true,
          )
        : _formatStateId(historyDefault.target, aliases);
    buffer.write('$spaces  $pseudo --> $targetAlias');
    if (historyDefault.action != null) {
      buffer.write(' : / Action()');
    }
    buffer.writeln();
  }

  void _encodeStateDetails({
    required S id,
    required StateFunction? entry,
    required ActivityFunction? doActivity,
    required StateFunction? exit,
    required Map<E, TransitionBlueprint<S, E>>? on,
    required List<CompletionBlueprint<S>>? completion,
    required List<AfterBlueprint<S>>? after,
    required Set<E> defer,
    required StringBuffer buffer,
    required int indent,
    required _StateAliases<S> aliases,
  }) {
    final spaces = '  ' * indent;
    final stateId = _formatStateId(id, aliases);

    if (entry != null) {
      buffer.writeln('$spaces$stateId : onEnter: Action()');
    }
    if (doActivity != null) {
      buffer.writeln('$spaces$stateId : do / Activity()');
    }
    if (exit != null) {
      buffer.writeln('$spaces$stateId : onExit: Action()');
    }

    // Render targetless event handlers, completions, and after timers inside
    // the state body; transitions with a target are emitted as arrows in Pass 3.
    _encodeInternalTransitions(stateId, on, buffer, spaces);
    _encodeInternalCompletions(stateId, completion, buffer, spaces);
    _encodeInternalAfter(stateId, after, buffer, spaces);

    if (defer.isNotEmpty) {
      buffer.write('$spaces$stateId : defer:');
      for (final event in defer) {
        buffer.write('\\l  $event,');
      }
      buffer.writeln();
    }
  }

  void _encodeInternalTransitions(
    String stateId,
    Map<E, TransitionBlueprint<S, E>>? on,
    StringBuffer buffer,
    String spaces,
  ) {
    if (on == null) return;

    for (final MapEntry(key: event, value: trans) in on.entries) {
      for (final branch in trans.transitions) {
        if (branch.target == null &&
            branch.entry == null &&
            branch.exit == null) {
          _writeInternalTransition(
            buffer,
            spaces,
            stateId,
            eventLabel: '$event',
            hasGuard: branch.guard != null,
            hasAction: branch.action != null,
          );
        }
      }
    }
  }

  void _encodeInternalCompletions(
    String stateId,
    List<CompletionBlueprint<S>>? completions,
    StringBuffer buffer,
    String spaces,
  ) {
    if (completions == null) return;

    for (final comp in completions) {
      if (comp.target == null && comp.entry == null && comp.exit == null) {
        _writeInternalTransition(
          buffer,
          spaces,
          stateId,
          hasGuard: comp.guard != null,
          hasAction: comp.action != null,
        );
      }
    }
  }

  void _encodeInternalAfter(
    String stateId,
    List<AfterBlueprint<S>>? after,
    StringBuffer buffer,
    String spaces,
  ) {
    if (after == null) return;

    for (final timer in after) {
      if (timer.target == null && timer.entry == null && timer.exit == null) {
        _writeInternalTransition(
          buffer,
          spaces,
          stateId,
          eventLabel: 'after(${_formatDuration(timer.duration)})',
          hasGuard: timer.guard != null,
          hasAction: timer.action != null,
        );
      }
    }
  }

  String _formatDuration(Duration duration) {
    final us = duration.inMicroseconds;
    if (us == 0) return '0ms';
    if (us % Duration.microsecondsPerDay == 0) return '${duration.inDays}d';
    if (us % Duration.microsecondsPerHour == 0) return '${duration.inHours}h';
    if (us % Duration.microsecondsPerMinute == 0) {
      return '${duration.inMinutes}m';
    }
    if (us % Duration.microsecondsPerSecond == 0) {
      return '${duration.inSeconds}s';
    }
    if (us % Duration.microsecondsPerMillisecond == 0) {
      return '${duration.inMilliseconds}ms';
    }
    return '${us}us';
  }

  void _writeInternalTransition(
    StringBuffer buffer,
    String spaces,
    String stateId, {
    String? eventLabel,
    bool hasGuard = false,
    bool hasAction = false,
  }) {
    final labelParts = <String>[
      if (hasGuard) '[Guard()]',
      if (hasAction) '/ Action()',
    ];
    final details = labelParts.join(' ');

    if (eventLabel != null) {
      final suffix = details.isEmpty ? '' : ' $details';
      buffer.writeln('$spaces$stateId : $eventLabel:$suffix');
    } else if (details.isNotEmpty) {
      buffer.writeln('$spaces$stateId : $details');
    } else {
      buffer.writeln('$spaces$stateId : completion');
    }
  }

  void _encodeTransitions(
    BasicBlueprint<S, E> definition,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
    Map<S, List<BasicBlueprint<S, E>>> joinAncestors,
  ) {
    switch (definition) {
      case ChoiceBlueprint<S, E>():
        _encodeChoiceTransitions(definition, buffer, aliases, ancestors);
      case JunctionBlueprint<S, E>():
        _encodeJunctionTransitions(definition, buffer, aliases, ancestors);
      case ForkBlueprint<S, E>():
        for (final trans in definition.transitions) {
          _writeTransition(
            buffer,
            definition.id,
            aliases,
            ancestors,
            target: trans.target,
            entry: trans.entry,
            history: trans.history,
            hasAction: trans.action != null,
          );
        }
      case JoinBlueprint<S, E>():
        _encodeJoinTransitions(
          definition,
          buffer,
          aliases,
          joinAncestors[definition.id] ?? ancestors,
        );
      case CompositeBlueprint<S, E>():
        _encodeStateTransitions(
          definition,
          definition.id,
          definition.on,
          definition.completion,
          definition.after,
          definition.entryPoints,
          definition.exitPoints,
          definition.children,
          buffer,
          aliases,
          ancestors,
          joinAncestors,
        );
      case ParallelBlueprint<S, E>():
        _encodeStateTransitions(
          definition,
          definition.id,
          definition.on,
          definition.completion,
          definition.after,
          definition.entryPoints,
          definition.exitPoints,
          definition.children,
          buffer,
          aliases,
          ancestors,
          joinAncestors,
        );
      case FinalBlueprint<S, E>() || TerminateBlueprint<S, E>():
        break;
    }
  }

  void _encodeChoiceTransitions(
    ChoiceBlueprint<S, E> definition,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
  ) {
    // Emit the fallback default branch labeled `[else]`, then expand each
    // guarded transition (including any nested TransitionBlueprint.any branches).
    final def = definition.defaultTransition;
    _writeTransition(
      buffer,
      definition.id,
      aliases,
      ancestors,
      target: def.target,
      entry: def.entry,
      exit: def.exit,
      owner: def.owner,
      history: def.history,
      hasAction: def.action != null,
      isDefault: true,
    );

    for (final trans in definition.transitions) {
      for (final branch in trans.transitions) {
        _writeTransition(
          buffer,
          definition.id,
          aliases,
          ancestors,
          target: branch.target,
          entry: branch.entry,
          exit: branch.exit,
          owner: branch.owner,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
        );
      }
    }
  }

  void _encodeJunctionTransitions(
    JunctionBlueprint<S, E> definition,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
  ) {
    for (final trans in definition.transitions) {
      for (final branch in trans.transitions) {
        _writeTransition(
          buffer,
          definition.id,
          aliases,
          ancestors,
          target: branch.target,
          entry: branch.entry,
          exit: branch.exit,
          owner: branch.owner,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
        );
      }
    }
    if (definition.defaultTransition case final def?) {
      _writeTransition(
        buffer,
        definition.id,
        aliases,
        ancestors,
        target: def.target,
        entry: def.entry,
        exit: def.exit,
        owner: def.owner,
        history: def.history,
        hasAction: def.action != null,
        isDefault: true,
      );
    }
  }

  void _encodeJoinTransitions(
    JoinBlueprint<S, E> definition,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
  ) {
    for (final trans in definition.transitions) {
      _writeTransition(
        buffer,
        definition.id,
        aliases,
        ancestors,
        target: trans.target,
        entry: trans.entry,
        exit: trans.exit,
        owner: trans.owner,
        history: trans.history,
        hasGuard: trans.guard != null,
        hasAction: trans.action != null,
      );
    }
    if (definition.defaultTransition case final def?) {
      _writeTransition(
        buffer,
        definition.id,
        aliases,
        ancestors,
        target: def.target,
        entry: def.entry,
        exit: def.exit,
        owner: def.owner,
        history: def.history,
        hasAction: def.action != null,
        isDefault: true,
      );
    }
  }

  void _encodeStateTransitions(
    BasicBlueprint<S, E> ownerDef,
    S id,
    Map<E, TransitionBlueprint<S, E>>? on,
    List<CompletionBlueprint<S>>? completion,
    List<AfterBlueprint<S>>? after,
    Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
    List<BasicBlueprint<S, E>> children,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
    Map<S, List<BasicBlueprint<S, E>>> joinAncestors,
  ) {
    // Expand event handlers (including TransitionBlueprint.any multi-branches),
    // external completion transitions, after transitions, and border point
    // outgoing edges, then recurse.
    if (on != null) {
      for (final MapEntry(key: event, value: trans) in on.entries) {
        for (final branch in trans.transitions) {
          _writeTransition(
            buffer,
            id,
            aliases,
            ancestors,
            target: branch.target,
            entry: branch.entry,
            exit: branch.exit,
            owner: branch.owner,
            history: branch.history,
            hasGuard: branch.guard != null,
            hasAction: branch.action != null,
            eventLabel: '$event',
          );
        }
      }
    }

    if (completion != null) {
      for (final comp in completion) {
        _writeTransition(
          buffer,
          id,
          aliases,
          ancestors,
          target: comp.target,
          entry: comp.entry,
          exit: comp.exit,
          owner: comp.owner,
          history: comp.history,
          hasGuard: comp.guard != null,
          hasAction: comp.action != null,
        );
      }
    }

    _encodeAfterTransitions(id, after, buffer, aliases, ancestors);
    _encodeBorderPointTransitions(
      ownerDef,
      id,
      entryPoints,
      exitPoints,
      buffer,
      aliases,
      ancestors,
    );

    final childAncestors = [...ancestors, ownerDef];
    for (final child in children) {
      _encodeTransitions(child, buffer, aliases, childAncestors, joinAncestors);
    }
  }

  void _encodeBorderPointTransitions(
    BasicBlueprint<S, E> ownerDef,
    S ownerId,
    Map<Enum, BorderTransitionBlueprint<S, E>> entryPoints,
    Map<Enum, BorderTransitionBlueprint<S, E>> exitPoints,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
  ) {
    for (final MapEntry(key: port, value: trans) in entryPoints.entries) {
      final from = aliases.borderAliasFor(ownerId, port, isEntry: true);
      for (final branch in trans.branches) {
        final List<BasicBlueprint<S, E>> entryExitOwners =
            branch.owner == null && ownerDef is CompositeBlueprint<S, E>
            ? [ownerDef]
            : const [];
        _writeRawTransition(
          buffer,
          from,
          aliases,
          entryExitOwners,
          target: branch.target,
          entry: branch.entry,
          exit: branch.exit,
          owner: branch.owner,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
        );
      }
    }
    for (final MapEntry(key: port, value: trans) in exitPoints.entries) {
      final from = aliases.borderAliasFor(ownerId, port, isEntry: false);
      for (final branch in trans.branches) {
        _writeRawTransition(
          buffer,
          from,
          aliases,
          ancestors,
          target: branch.target,
          entry: branch.entry,
          exit: branch.exit,
          owner: branch.owner,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
        );
      }
    }
  }

  void _encodeAfterTransitions(
    S id,
    List<AfterBlueprint<S>>? after,
    StringBuffer buffer,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors,
  ) {
    if (after == null) return;
    for (final timer in after) {
      _writeTransition(
        buffer,
        id,
        aliases,
        ancestors,
        target: timer.target,
        entry: timer.entry,
        exit: timer.exit,
        owner: timer.owner,
        history: timer.history,
        hasGuard: timer.guard != null,
        hasAction: timer.action != null,
        eventLabel: 'after(${_formatDuration(timer.duration)})',
      );
    }
  }

  void _writeTransition(
    StringBuffer buffer,
    S sourceId,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors, {
    required S? target,
    Enum? entry,
    Enum? exit,
    S? owner,
    HistoryType history = .none,
    bool hasGuard = false,
    bool hasAction = false,
    String? eventLabel,
    bool isDefault = false,
  }) {
    _writeRawTransition(
      buffer,
      _formatStateId(sourceId, aliases),
      aliases,
      ancestors,
      target: target,
      entry: entry,
      exit: exit,
      owner: owner,
      history: history,
      hasGuard: hasGuard,
      hasAction: hasAction,
      eventLabel: eventLabel,
      isDefault: isDefault,
    );
  }

  void _writeRawTransition(
    StringBuffer buffer,
    String from,
    _StateAliases<S> aliases,
    List<BasicBlueprint<S, E>> ancestors, {
    required S? target,
    Enum? entry,
    Enum? exit,
    S? owner,
    HistoryType history = .none,
    bool hasGuard = false,
    bool hasAction = false,
    String? eventLabel,
    bool isDefault = false,
  }) {
    final String to;
    final bool isBorderTarget;
    if (entry != null && target != null) {
      to = aliases.borderAliasFor(target, entry, isEntry: true);
      isBorderTarget = true;
    } else if (exit != null) {
      final resolvedOwner = _resolveExitOwner(ancestors, exit, owner);
      if (resolvedOwner == null) return;
      to = aliases.borderAliasFor(resolvedOwner, exit, isEntry: false);
      isBorderTarget = true;
    } else if (target != null) {
      to = _formatStateId(target, aliases);
      isBorderTarget = false;
    } else {
      return;
    }

    final historySuffix = isBorderTarget
        ? ''
        : switch (history) {
            .deep => '[H*]',
            .shallow => '[H]',
            .none => '',
          };

    buffer.write('$from --> $to$historySuffix');

    final labelParts = <String>[
      if (isDefault) '[else]',
      ?eventLabel,
      if (hasGuard) '[Guard()]',
      if (hasAction) '/ Action()',
    ];

    if (labelParts.isNotEmpty) {
      buffer.write(' : ${labelParts.join(' ')}');
    }

    buffer.writeln();
  }

  S? _resolveExitOwner(
    List<BasicBlueprint<S, E>> ancestors,
    Enum port,
    S? explicitOwner,
  ) {
    for (var i = ancestors.length - 1; i >= 0; i--) {
      final anc = ancestors[i];
      if (explicitOwner != null && anc.id != explicitOwner) continue;
      final hasExit = switch (anc) {
        CompositeBlueprint<S, E>(:final exitPoints) => exitPoints.containsKey(
          port,
        ),
        ParallelBlueprint<S, E>(:final exitPoints) => exitPoints.containsKey(
          port,
        ),
        _ => false,
      };
      if (hasExit) return anc.id;
    }
    return null;
  }
}

/// Extension on [MachineBlueprint] to provide easy PlantUML generation.
extension PlantUmlExtension<S, E> on MachineBlueprint<S, E> {
  /// Converts this blueprint into a PlantUML string representation.
  String toPlantUml({
    String? direction,
    List<String> skinparams = const [],
    ParallelSeparator parallelSeparator = .horizontal,
  }) {
    return PlantUmlEncoder<S, E>(
      direction: direction,
      skinparams: skinparams,
      parallelSeparator: parallelSeparator,
    ).encode(this);
  }
}

final class _StateAliases<S> {
  // matches bare plantuml identifiers (letters, digits, underscores, leading non-digit)
  static final _identifierPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  // matches runs of characters outside plantuml bare identifier syntax
  static final _nonIdentifierPattern = RegExp(r'[^A-Za-z0-9_]+');
  // matches leading or trailing underscores after sanitization
  static final _edgeUnderscores = RegExp(r'^_+|_+$');
  // matches a leading ascii digit
  static final _leadingDigit = RegExp(r'^[0-9]');
  static const _reservedKeywords = {
    'state',
    'as',
    'end',
    'note',
    'title',
    'hide',
    'show',
    'skinparam',
    'scale',
    'left',
    'right',
    'up',
    'down',
    'top',
    'bottom',
    'direction',
    'header',
    'footer',
    'legend',
    'caption',
  };

  final Map<S, String> _aliases = {};
  final Map<(S, Enum, bool), String> _borderAliases = {};
  final Set<String> _usedAliases = {};

  _StateAliases(BasicBlueprint<S, Object?> root) {
    final nonIdentifiers = <S>[];
    _collectIds(root, nonIdentifiers);
    for (final id in nonIdentifiers) {
      aliasFor(id);
    }
  }

  bool _isBareIdentifier(String raw) =>
      _identifierPattern.hasMatch(raw) &&
      !_reservedKeywords.contains(raw.toLowerCase());

  void _collectIds(BasicBlueprint<S, Object?> node, List<S> nonIdentifiers) {
    final raw = '${node.id}';
    if (_isBareIdentifier(raw) && !_usedAliases.contains(raw)) {
      _aliases.putIfAbsent(node.id, () {
        _usedAliases.add(raw);
        return raw;
      });
    } else {
      nonIdentifiers.add(node.id);
    }

    final children = switch (node) {
      CompositeBlueprint<S, Object?>(:final children) ||
      ParallelBlueprint<S, Object?>(:final children) => children,
      ChoiceBlueprint<S, Object?>() ||
      JunctionBlueprint<S, Object?>() ||
      ForkBlueprint<S, Object?>() ||
      JoinBlueprint<S, Object?>() ||
      FinalBlueprint<S, Object?>() ||
      TerminateBlueprint<S, Object?>() => null,
    };
    if (children == null) return;
    for (final child in children) {
      _collectIds(child, nonIdentifiers);
    }
  }

  String aliasFor(S id) {
    if (_aliases[id] case final existing?) return existing;
    final raw = '$id';
    if (_isBareIdentifier(raw) && !_usedAliases.contains(raw)) {
      _usedAliases.add(raw);
      return _aliases[id] = raw;
    }

    final base = _sanitize(raw);
    var candidate = base;
    var suffix = 2;
    while (!_usedAliases.add(candidate)) {
      candidate = '${base}_$suffix';
      suffix++;
    }
    return _aliases[id] = candidate;
  }

  String headerFor(S id) {
    final raw = '$id';
    final alias = aliasFor(id);
    if (alias == raw) return raw;
    final escaped = _escape(raw);
    return '"$escaped" as $alias';
  }

  String borderAliasFor(S ownerId, Enum port, {required bool isEntry}) {
    final key = (ownerId, port, isEntry);
    if (_borderAliases[key] case final existing?) return existing;
    final kind = isEntry ? 'entry' : 'exit';
    final base = _sanitize('${aliasFor(ownerId)}_${kind}_${port.name}');
    var candidate = base;
    var suffix = 2;
    while (!_usedAliases.add(candidate)) {
      candidate = '${base}_$suffix';
      suffix++;
    }
    return _borderAliases[key] = candidate;
  }

  String borderHeaderFor(S ownerId, Enum port, {required bool isEntry}) {
    final alias = borderAliasFor(ownerId, port, isEntry: isEntry);
    return '"${_escape(port.name)}" as $alias';
  }

  String _escape(String raw) => raw
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\r', r'\r')
      .replaceAll('\n', r'\n');

  String _sanitize(String raw) {
    var cleaned = raw
        .replaceAll(_nonIdentifierPattern, '_')
        .replaceAll(_edgeUnderscores, '');
    if (cleaned.isEmpty) return 's_state';
    if (_leadingDigit.hasMatch(cleaned) ||
        _reservedKeywords.contains(cleaned.toLowerCase())) {
      cleaned = 's_$cleaned';
    }
    return cleaned;
  }
}
