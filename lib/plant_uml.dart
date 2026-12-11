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
class PlantUmlEncoder<S, E> {
  /// Options for configuring the layout direction (e.g., 'left to right').
  final String? direction;

  /// Custom PlantUML skin parameters to include in the output.
  final List<String> skinparams;

  /// The separator to use for parallel regions.
  final ParallelSeparator parallelSeparator;

  /// Creates a new [PlantUmlEncoder] with the specified options.
  PlantUmlEncoder({
    this.direction,
    this.skinparams = const [],
    this.parallelSeparator = ParallelSeparator.horizontal,
  });

  /// Encodes the given [blueprint] into a PlantUML string.
  String encode(MachineBlueprint<S, E> blueprint) {
    // Pass 1: Scan for forks up front because PlantUML rejects parallel region
    // separators (`--` / `||`) when fork transitions target states across
    // orthogonal regions.
    final hasForks = _containsFork(blueprint.root);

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

    // Pass 2: Recursively emit state declarations, nested regions, initial
    // pointers, and internal state details (entry/exit, internal transitions,
    // internal completions, deferrals).
    _encodeState(blueprint.root, buffer, 0, hasForks: hasForks);

    // Pass 3: Recursively emit all external transition arrows after every
    // state block has been declared.
    _encodeTransitions(blueprint.root, buffer);

    buffer.writeln('@enduml');
    return '$buffer';
  }

  bool _containsFork(BasicBlueprint<S, E> blueprint) => switch (blueprint) {
    ForkBlueprint<S, E>() => true,
    CompositeBlueprint<S, E>(:final children) => children.any(
      (child) => _containsFork(child),
    ),
    _ => false,
  };

  void _encodeState(
    BasicBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent, {
    required bool hasForks,
  }) {
    final spaces = '  ' * indent;

    switch (definition) {
      case ChoiceBlueprint<S, E>():
        buffer.writeln('${spaces}state ${definition.id} <<choice>>');
      case ForkBlueprint<S, E>():
        buffer.writeln('${spaces}state ${definition.id} <<fork>>');
      case FinalBlueprint<S, E>() || TerminateBlueprint<S, E>():
        buffer.writeln('${spaces}state ${definition.id} <<end>>');
      case ParallelBlueprint<S, E>():
        _encodeParallelState(
          definition,
          buffer,
          indent,
          spaces,
          hasForks: hasForks,
        );
      case CompositeBlueprint<S, E>():
        _encodeCompositeState(
          definition,
          buffer,
          indent,
          spaces,
          hasForks: hasForks,
        );
      default:
        buffer.writeln('${spaces}state ${definition.id}');
    }
  }

  void _encodeParallelState(
    ParallelBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces, {
    required bool hasForks,
  }) {
    buffer.writeln('${spaces}state ${definition.id} {');
    _encodeStateDetails(definition, buffer, indent + 1);
    for (var i = 0; i < definition.children.length; i++) {
      // Omit region separators when the blueprint contains a fork so PlantUML
      // can render cross-region fork arrows without syntax errors.
      if (i > 0 && !hasForks) {
        buffer.writeln('$spaces  ${parallelSeparator.value}');
      }
      _encodeState(
        definition.children[i],
        buffer,
        indent + 1,
        hasForks: hasForks,
      );
    }
    buffer.writeln('$spaces}');
  }

  void _encodeCompositeState(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
    String spaces, {
    required bool hasForks,
  }) {
    buffer.writeln('${spaces}state ${definition.id} {');
    _encodeStateDetails(definition, buffer, indent + 1);
    if (definition.initial != null) {
      buffer.write('$spaces  [*] --> ${definition.initial}');
      if (definition.initialAction != null) {
        buffer.write(' : / Action()');
      }
      buffer.writeln();
    }
    for (final child in definition.children) {
      _encodeState(child, buffer, indent + 1, hasForks: hasForks);
    }
    buffer.writeln('$spaces}');
  }

  void _encodeStateDetails(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    int indent,
  ) {
    final spaces = '  ' * indent;
    final id = definition.id;

    if (definition.entry != null) {
      buffer.writeln('$spaces$id : onEnter: Action()');
    }
    if (definition.exit != null) {
      buffer.writeln('$spaces$id : onExit: Action()');
    }

    // Render targetless event handlers and completions inside the state body;
    // transitions with a target are emitted as arrows in Pass 3.
    _encodeInternalTransitions(definition, buffer, spaces);
    _encodeInternalCompletions(definition, buffer, spaces);

    if (definition.defer.isNotEmpty) {
      buffer.write('$spaces$id : defer:');
      for (final event in definition.defer) {
        buffer.write('\\l  $event,');
      }
      buffer.writeln();
    }
  }

  void _encodeInternalTransitions(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    String spaces,
  ) {
    final on = definition.on;
    if (on == null) return;

    for (final MapEntry(key: event, value: trans) in on.entries) {
      for (final branch in trans.transitions) {
        if (branch.target == null) {
          _writeInternalTransition(
            buffer,
            spaces,
            definition.id,
            eventLabel: '$event',
            hasGuard: branch.guard != null,
            hasAction: branch.action != null,
          );
        }
      }
    }
  }

  void _encodeInternalCompletions(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
    String spaces,
  ) {
    final completions = definition.completion;
    if (completions == null) return;

    for (final comp in completions) {
      if (comp.target == null) {
        _writeInternalTransition(
          buffer,
          spaces,
          definition.id,
          hasGuard: comp.guard != null,
          hasAction: comp.action != null,
        );
      }
    }
  }

  void _writeInternalTransition(
    StringBuffer buffer,
    String spaces,
    S id, {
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
      buffer.writeln('$spaces$id : $eventLabel:$suffix');
    } else if (details.isNotEmpty) {
      buffer.writeln('$spaces$id : $details');
    } else {
      buffer.writeln('$spaces$id : completion');
    }
  }

  void _encodeTransitions(
    BasicBlueprint<S, E> definition,
    StringBuffer buffer,
  ) {
    switch (definition) {
      case ChoiceBlueprint<S, E>():
        _encodeChoiceTransitions(definition, buffer);
      case ForkBlueprint<S, E>():
        for (final trans in definition.transitions) {
          _writeTransition(
            buffer,
            definition.id,
            target: trans.target,
            history: trans.history,
            hasAction: trans.action != null,
          );
        }
      case CompositeBlueprint<S, E>():
        _encodeCompositeTransitions(definition, buffer);
    }
  }

  void _encodeChoiceTransitions(
    ChoiceBlueprint<S, E> definition,
    StringBuffer buffer,
  ) {
    // Emit the fallback default branch labeled `[else]`, then expand each
    // guarded option (including any nested TransitionBlueprint.any branches).
    final def = definition.defaultTransition;
    _writeTransition(
      buffer,
      definition.id,
      target: def.target,
      history: def.history,
      hasAction: def.action != null,
      isDefault: true,
    );

    for (final option in definition.options) {
      for (final branch in option.transitions) {
        _writeTransition(
          buffer,
          definition.id,
          target: branch.target,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
        );
      }
    }
  }

  void _encodeCompositeTransitions(
    CompositeBlueprint<S, E> definition,
    StringBuffer buffer,
  ) {
    // Expand event handlers (including TransitionBlueprint.any multi-branches)
    // and external completion transitions, then recurse into child states.
    final onEntries = definition.on?.entries ?? const [];
    for (final MapEntry(key: event, value: trans) in onEntries) {
      for (final branch in trans.transitions) {
        _writeTransition(
          buffer,
          definition.id,
          target: branch.target,
          history: branch.history,
          hasGuard: branch.guard != null,
          hasAction: branch.action != null,
          eventLabel: '$event',
        );
      }
    }

    if (definition.completion case final completions?) {
      for (final comp in completions) {
        _writeTransition(
          buffer,
          definition.id,
          target: comp.target,
          history: comp.history,
          hasGuard: comp.guard != null,
          hasAction: comp.action != null,
        );
      }
    }

    for (final child in definition.children) {
      _encodeTransitions(child, buffer);
    }
  }

  void _writeTransition(
    StringBuffer buffer,
    S sourceId, {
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

    buffer.write('$sourceId --> $target$historySuffix');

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
    ParallelSeparator parallelSeparator = ParallelSeparator.horizontal,
  }) {
    return PlantUmlEncoder<S, E>(
      direction: direction,
      skinparams: skinparams,
      parallelSeparator: parallelSeparator,
    ).encode(this);
  }
}
