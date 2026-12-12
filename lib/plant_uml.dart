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
    // Pass 1: Scan for cross-region pseudostates (forks/joins) up front
    // because PlantUML rejects parallel region separators (`--` / `||`) when
    // arrows cross orthogonal region boundaries.
    final hasCrossRegion = _containsCrossRegionPseudostate(blueprint.root);
    final aliases = _StateAliases<S>(blueprint.root);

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
      hasCrossRegion: hasCrossRegion,
    );

    // Pass 3: Recursively emit all external transition arrows after every
    // state block has been declared.
    _encodeTransitions(blueprint.root, buffer, aliases);

    buffer.writeln('@enduml');
    return '$buffer';
  }

  String _formatStateId(S id, _StateAliases<S> aliases) => aliases.aliasFor(id);

  String _stateHeader(S id, _StateAliases<S> aliases) => aliases.headerFor(id);

  bool _containsCrossRegionPseudostate(BasicBlueprint<S, E> blueprint) =>
      switch (blueprint) {
        ForkBlueprint<S, E>() || JoinBlueprint<S, E>() => true,
        CompositeBlueprint<S, E>(:final children) ||
        ParallelBlueprint<S, E>(
          :final children,
        ) => children.any(_containsCrossRegionPseudostate),
        ChoiceBlueprint<S, E>() ||
        JunctionBlueprint<S, E>() ||
        FinalBlueprint<S, E>() ||
        TerminateBlueprint<S, E>() => false,
      };

  void _encodeState(
    BasicBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    _StateAliases<S> aliases, {
    required bool hasCrossRegion,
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
          hasCrossRegion: hasCrossRegion,
        );
      case CompositeBlueprint<S, E>():
        _encodeCompositeState(
          definition,
          buffer,
          indent,
          spaces,
          aliases,
          hasCrossRegion: hasCrossRegion,
        );
    }
  }

  void _encodeParallelState(
    ParallelBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces,
    _StateAliases<S> aliases, {
    required bool hasCrossRegion,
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
    for (var i = 0; i < definition.children.length; i++) {
      // Omit region separators when the blueprint contains a fork or join so
      // PlantUML can render cross-region arrows without syntax errors.
      if (i > 0 && !hasCrossRegion) {
        buffer.writeln('$spaces  ${parallelSeparator.value}');
      }
      _encodeState(
        definition.children[i],
        buffer,
        indent + 1,
        aliases,
        hasCrossRegion: hasCrossRegion,
      );
    }
    buffer.writeln('$spaces}');
  }

  void _encodeCompositeState(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces,
    _StateAliases<S> aliases, {
    required bool hasCrossRegion,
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
        hasCrossRegion: hasCrossRegion,
      );
    }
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

  void _encodeHistoryDefault(
    String pseudo,
    HistoryDefaultBlueprint<S>? historyDefault,
    StringBuffer buffer,
    String spaces,
    _StateAliases<S> aliases,
  ) {
    if (historyDefault == null) return;
    buffer.write(
      '$spaces  $pseudo --> ${_formatStateId(historyDefault.target, aliases)}',
    );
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
        if (branch.target == null) {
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
      if (comp.target == null) {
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
      if (timer.target == null) {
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
  ) {
    switch (definition) {
      case ChoiceBlueprint<S, E>():
        _encodeChoiceTransitions(definition, buffer, aliases);
      case JunctionBlueprint<S, E>():
        _encodeJunctionTransitions(definition, buffer, aliases);
      case ForkBlueprint<S, E>():
        for (final trans in definition.transitions) {
          _writeTransition(
            buffer,
            definition.id,
            aliases,
            target: trans.target,
            history: trans.history,
            hasAction: trans.action != null,
          );
        }
      case JoinBlueprint<S, E>():
        _encodeJoinTransitions(definition, buffer, aliases);
      case CompositeBlueprint<S, E>():
        _encodeStateTransitions(
          definition.id,
          definition.on,
          definition.completion,
          definition.after,
          definition.children,
          buffer,
          aliases,
        );
      case ParallelBlueprint<S, E>():
        _encodeStateTransitions(
          definition.id,
          definition.on,
          definition.completion,
          definition.after,
          definition.children,
          buffer,
          aliases,
        );
      case FinalBlueprint<S, E>() || TerminateBlueprint<S, E>():
        break;
    }
  }

  void _encodeChoiceTransitions(
    ChoiceBlueprint<S, E> definition,
    StringBuffer buffer,
    _StateAliases<S> aliases,
  ) {
    // Emit the fallback default branch labeled `[else]`, then expand each
    // guarded transition (including any nested TransitionBlueprint.any branches).
    final def = definition.defaultTransition;
    _writeTransition(
      buffer,
      definition.id,
      aliases,
      target: def.target,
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
          target: branch.target,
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
  ) {
    for (final trans in definition.transitions) {
      for (final branch in trans.transitions) {
        _writeTransition(
          buffer,
          definition.id,
          aliases,
          target: branch.target,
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
        target: def.target,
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
  ) {
    for (final trans in definition.transitions) {
      _writeTransition(
        buffer,
        definition.id,
        aliases,
        target: trans.target,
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
        target: def.target,
        history: def.history,
        hasAction: def.action != null,
        isDefault: true,
      );
    }
  }

  void _encodeStateTransitions(
    S id,
    Map<E, TransitionBlueprint<S, E>>? on,
    List<CompletionBlueprint<S>>? completion,
    List<AfterBlueprint<S>>? after,
    List<BasicBlueprint<S, E>> children,
    StringBuffer buffer,
    _StateAliases<S> aliases,
  ) {
    // Expand event handlers (including TransitionBlueprint.any multi-branches),
    // external completion transitions, and after transitions, then recurse.
    if (on != null) {
      for (final MapEntry(key: event, value: trans) in on.entries) {
        for (final branch in trans.transitions) {
          _writeTransition(
            buffer,
            id,
            aliases,
            target: branch.target,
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
          target: comp.target,
          history: comp.history,
          hasGuard: comp.guard != null,
          hasAction: comp.action != null,
        );
      }
    }

    _encodeAfterTransitions(id, after, buffer, aliases);

    for (final child in children) {
      _encodeTransitions(child, buffer, aliases);
    }
  }

  void _encodeAfterTransitions(
    S id,
    List<AfterBlueprint<S>>? after,
    StringBuffer buffer,
    _StateAliases<S> aliases,
  ) {
    if (after == null) return;
    for (final timer in after) {
      _writeTransition(
        buffer,
        id,
        aliases,
        target: timer.target,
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
    _StateAliases<S> aliases, {
    required S? target,
    HistoryType history = .none,
    bool hasGuard = false,
    bool hasAction = false,
    String? eventLabel,
    bool isDefault = false,
  }) {
    if (target == null) return;

    final historySuffix = switch (history) {
      .deep => '[H*]',
      .shallow => '[H]',
      .none => '',
    };

    final from = _formatStateId(sourceId, aliases);
    final to = _formatStateId(target, aliases);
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
    final escaped = raw
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n');
    return '"$escaped" as $alias';
  }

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
