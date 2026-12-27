import 'dart:convert';

import 'grader.dart';

/// Evaluation execution mode.
enum EvalMode {
  /// Consumer sandbox without the package skill installed.
  baseline('baseline'),

  /// Consumer sandbox with `hierarchical-state-machine-statecharts` installed.
  withSkill('with-skill');

  /// CLI / JSON string label for this mode.
  final String label;

  const EvalMode(this.label);
}

/// Metrics parsed from an `agy` (or compatible) `stream-json` NDJSON transcript.
final class AgentTraceMetrics {
  /// Number of file reads or searches targeting `<package>/lib`.
  final int libPeeks;

  /// Number of file reads, searches, or directory listings targeting non-`lib`
  /// paths inside the package dependency (`README.md`, `CHANGELOG.md`, `docs/`,
  /// `example/`, `test/`, etc.).
  final int repoDocPeeks;

  /// Total package-dependency peeks ([libPeeks] + [repoDocPeeks]).
  int get sourcePeeks => libPeeks + repoDocPeeks;

  /// Number of completed agent response turns observed in the stream.
  final int turns;

  /// Whether the first `dart analyze` run after writing `lib/solution.dart`
  /// succeeded (`null` if no analyze tool call was observed).
  final bool? firstAnalyzeClean;

  /// Status string from the final `result` envelope (e.g., `SUCCESS`, `ERROR`).
  final String? resultStatus;

  /// Error detail extracted from a non-success `result` envelope, if any.
  final String? resultError;

  /// Whether the agent read the installed package `SKILL.md`.
  final bool readSkill;

  /// Creates an [AgentTraceMetrics].
  const AgentTraceMetrics({
    required this.libPeeks,
    this.repoDocPeeks = 0,
    required this.turns,
    required this.firstAnalyzeClean,
    this.resultStatus,
    this.resultError,
    this.readSkill = false,
  });

  /// Whether the final `result` envelope reported a non-success status.
  bool get hasResultError =>
      resultStatus != null && resultStatus!.toUpperCase() != 'SUCCESS';
}

final _skillReadPattern = RegExp(
  r'hierarchical-state-machine-statecharts[/\\]SKILL\.md',
);

const _writeToolNames = {
  'write_file',
  'write_to_file',
  'edit_file',
  'replace_file_content',
  'multi_replace_file_content',
};

RegExp _buildPackageRootPattern(String? packagePath) {
  final alternatives = <String>[
    r'hierarchical-state-machine\.dart',
    r'hierarchical_state_machine-[^/\\\s"\x27,;:\]\)\}]+',
    r'hsm_eval_pkg_[^/\\\s"\x27,;:\]\)\}]+',
  ];
  if (packagePath != null && packagePath.isNotEmpty) {
    final normalized = packagePath
        .replaceAll(r'\', '/')
        .replaceFirst(RegExp(r'/+$'), '');
    if (normalized.isNotEmpty) {
      alternatives.add(RegExp.escape(normalized));
    }
  }
  return RegExp('(?:${alternatives.join('|')})');
}

RegExp _buildLibPeekPattern(RegExp packageRootPattern) =>
    RegExp('${packageRootPattern.pattern}/lib(?:\$|[/\\s"\x27,;:\\]\\)\\}])');

/// Parses `agy` `stream-json` NDJSON events (`init`, `step_update`, `result`)
/// into [AgentTraceMetrics].
///
/// Pass [packagePath] when the eval sandbox points its `path:` dependency at a
/// staged published-package directory so all peeks into that path are counted.
AgentTraceMetrics parseAgentTrace(String rawOutput, {String? packagePath}) {
  final rootPattern = _buildPackageRootPattern(packagePath);
  final state = _TraceAccumulator(
    packageRootPattern: rootPattern,
    libPeekPattern: _buildLibPeekPattern(rootPattern),
  );
  for (final line in LineSplitter.split(rawOutput)) {
    final decoded = _tryDecodeJsonMap(line.trim());
    if (decoded == null) continue;
    state.consume(decoded);
  }
  return state.build();
}

final class _TraceAccumulator {
  final RegExp packageRootPattern;
  final RegExp libPeekPattern;
  final Set<int> _seenToolSteps = {};
  final Set<int> _seenAgentTurns = {};
  var _libPeeks = 0;
  var _repoDocPeeks = 0;
  var _sawSolutionWrite = false;
  var _readSkill = false;
  bool? _firstAnalyzeClean;
  String? _resultStatus;
  String? _resultError;

  _TraceAccumulator({
    required this.packageRootPattern,
    required this.libPeekPattern,
  });

  void consume(Map<String, Object?> envelope) {
    final event = envelope['event'];
    if (event == 'step_update') {
      final update = _asStringMap(envelope['step_update']);
      if (update != null) _consumeStepUpdate(update);
      return;
    }
    if (event == 'result') {
      final result = _asStringMap(envelope['result']);
      if (result != null) _consumeResult(result);
      return;
    }
    // Fallback for generic JSON-line runners (`type: message|assistant`).
    final type = envelope['type'];
    if ((type == 'message' && envelope['role'] == 'assistant') ||
        type == 'assistant' ||
        type == 'turn_end') {
      _seenAgentTurns.add(-(_seenAgentTurns.length + 1));
    }
  }

  void _consumeStepUpdate(Map<String, Object?> update) {
    final stepType = update['step_type'];
    final state = update['state'];
    final stepIndex = update['step_index'];

    if (stepType == 'agent_response' && state == 'DONE') {
      if (stepIndex is int) {
        _seenAgentTurns.add(stepIndex);
      } else {
        _seenAgentTurns.add(-(_seenAgentTurns.length + 1));
      }
      return;
    }
    if (stepType != 'tool' || state != 'DONE') return;
    if (stepIndex is int && !_seenToolSteps.add(stepIndex)) return;

    final toolInfo = _asStringMap(update['tool_info']);
    final toolName =
        (update['tool_name'] as String?) ?? (toolInfo?['name'] as String?);
    final params = _asStringMap(toolInfo?['parameters']);
    final paramsJson = params == null ? '' : jsonEncode(params);
    final output = (toolInfo?['output'] as String?) ?? '';

    if (_skillReadPattern.hasMatch(paramsJson)) {
      _readSkill = true;
    }
    _recordPackagePeek(toolName, paramsJson);
    if (_isSolutionWrite(toolName, paramsJson)) {
      _sawSolutionWrite = true;
    }
    if (_firstAnalyzeClean == null &&
        _sawSolutionWrite &&
        _isDartAnalyzeCommand(toolName, params)) {
      _firstAnalyzeClean = _extractAnalyzeOutcome(output, toolInfo);
    }
  }

  void _recordPackagePeek(String? toolName, String paramsJson) {
    if (_writeToolNames.contains(toolName)) return;
    final normalized = paramsJson.replaceAll(r'\\', '/');
    if (libPeekPattern.hasMatch(normalized)) {
      _libPeeks++;
    } else if (packageRootPattern.hasMatch(normalized)) {
      _repoDocPeeks++;
    }
  }

  void _consumeResult(Map<String, Object?> result) {
    if (result['status'] case final String status) {
      _resultStatus = status;
    }
    if (result['error'] case final Object err) {
      _resultError = '$err';
    }
  }

  AgentTraceMetrics build() => AgentTraceMetrics(
    libPeeks: _libPeeks,
    repoDocPeeks: _repoDocPeeks,
    turns: _seenAgentTurns.length,
    firstAnalyzeClean: _firstAnalyzeClean,
    resultStatus: _resultStatus,
    resultError: _resultError,
    readSkill: _readSkill,
  );
}

bool _isSolutionWrite(String? toolName, String paramsJson) {
  if (!paramsJson.contains('solution.dart')) return false;
  return toolName == 'write_file' ||
      toolName == 'write_to_file' ||
      toolName == 'edit_file' ||
      toolName == 'replace_file_content' ||
      toolName == 'multi_replace_file_content' ||
      toolName == 'run_command';
}

bool _isDartAnalyzeCommand(String? toolName, Map<String, Object?>? params) {
  if (toolName != 'run_command' || params == null) return false;
  final cmd = params['CommandLine'];
  return cmd is String && cmd.contains('dart analyze');
}

bool? _extractAnalyzeOutcome(String output, Map<String, Object?>? toolInfo) {
  if (toolInfo?['exit_code'] case final int code) return code == 0;
  if (output.contains('No issues found!')) return true;
  if (output.contains('issue found') ||
      output.contains('issues found') ||
      output.contains('error -') ||
      RegExp(r'exited with code [1-9]').hasMatch(output)) {
    return false;
  }
  return null;
}

Map<String, Object?>? _tryDecodeJsonMap(String line) {
  if (!line.startsWith('{') || !line.endsWith('}')) return null;
  try {
    return _asStringMap(jsonDecode(line));
  } on FormatException {
    return null;
  }
}

Map<String, Object?>? _asStringMap(Object? value) {
  if (value is! Map<Object?, Object?>) return null;
  return {
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String) key: value,
  };
}

/// Telemetry record for a single `(case, mode)` evaluation run.
final class CaseRunTelemetry {
  /// Case identifier.
  final String caseId;

  /// Execution mode (`baseline` or `with-skill`).
  final EvalMode mode;

  /// Non-null when the agent harness failed (non-zero exit, error envelope,
  /// or missing `lib/solution.dart`).
  final String? harnessError;

  /// Process exit code returned by the agent CLI.
  final int agentExitCode;

  /// Whether the first analyze attempt passed cleanly.
  final bool firstAttemptAnalyzeClean;

  /// Whether final `dart analyze --fatal-infos` succeeded.
  final bool finalAnalyzeClean;

  /// Whether `blueprint.compile()` returned zero errors.
  final bool blueprintCompileClean;

  /// Number of agent reads or searches targeting `<package>/lib`.
  final int libPeeks;

  /// Number of agent reads, searches, or listings targeting non-`lib` paths in
  /// the package dependency (`README.md`, `CHANGELOG.md`, `docs/`, `test/`,
  /// etc.).
  final int repoDocPeeks;

  /// Total package-dependency peeks ([libPeeks] + [repoDocPeeks]).
  int get sourcePeeks => libPeeks + repoDocPeeks;

  /// Whether all hidden behavioral tests passed.
  final bool behavioralPass;

  /// AST idiom score (`0.0` to `1.0`), or `null` on [harnessError].
  final double? idiomScore;

  /// Detailed idiom check results.
  final IdiomGrade? idiom;

  /// Number of agent turns observed.
  final int turns;

  /// Total elapsed wall-clock milliseconds for the run.
  final int wallTimeMs;

  /// Whether `lib/contract.dart` remained unmodified.
  final bool contractIntact;

  /// Whether the agent read the installed `SKILL.md` file.
  final bool readSkill;

  /// Relative or absolute directory containing saved run artifacts.
  final String? artifactDir;

  /// Optional diagnostic details if the run failed.
  final String? details;

  /// Creates a [CaseRunTelemetry] record.
  const CaseRunTelemetry({
    required this.caseId,
    required this.mode,
    this.harnessError,
    this.agentExitCode = 0,
    required this.firstAttemptAnalyzeClean,
    required this.finalAnalyzeClean,
    required this.blueprintCompileClean,
    required this.libPeeks,
    this.repoDocPeeks = 0,
    required this.behavioralPass,
    required this.idiomScore,
    required this.idiom,
    required this.turns,
    required this.wallTimeMs,
    required this.contractIntact,
    this.readSkill = false,
    this.artifactDir,
    this.details,
  });

  /// Whether this run failed at the harness level instead of producing a
  /// gradable solution.
  bool get isHarnessError => harnessError != null;

  /// Serializes this record to JSON matching the telemetry schema.
  Map<String, Object?> toJson() => {
    'case_id': caseId,
    'mode': mode.label,
    'agent_exit_code': agentExitCode,
    if (harnessError != null) 'harness_error': harnessError,
    'first_attempt_analyze_clean': firstAttemptAnalyzeClean,
    'final_analyze_clean': finalAnalyzeClean,
    'blueprint_compile_clean': blueprintCompileClean,
    'source_peeks': sourcePeeks,
    'lib_peeks': libPeeks,
    'repo_doc_peeks': repoDocPeeks,
    'read_skill': readSkill,
    'behavioral_pass': behavioralPass,
    'idiom_score': idiomScore == null
        ? null
        : double.parse(idiomScore!.toStringAsFixed(4)),
    if (idiom != null) 'idiom_checks': idiom!.toJson(),
    'turns': turns,
    'wall_time_ms': wallTimeMs,
    'contract_intact': contractIntact,
    if (artifactDir != null) 'artifact_dir': artifactDir,
    if (details != null) 'details': details,
  };
}

/// Formats an A/B evaluation [runs] list into pretty-printed JSON.
String formatTelemetryJson(List<CaseRunTelemetry> runs) {
  final payload = <String, Object?>{
    'generated_at': DateTime.now().toUtc().toIso8601String(),
    'summary': {
      for (final mode in EvalMode.values)
        mode.label: _summarizeMode(runs, mode),
    },
    'runs': [for (final r in runs) r.toJson()],
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// Formats an A/B evaluation [runs] list into a Markdown comparison report.
String formatTelemetryMarkdown(List<CaseRunTelemetry> runs) {
  final buf = StringBuffer();
  buf.writeln('# HSM Package Skill A/B Eval Report');
  buf.writeln();
  buf.writeln(
    '| Case | Mode | 1st Analyze | Final Analyze | Compile | '
    'Source Peeks | Behavior | Idiom | Turns | Wall (ms) |',
  );
  buf.writeln(
    '| --- | --- | :---: | :---: | :---: | ---: | :---: | ---: | ---: | ---: |',
  );
  for (final r in runs) {
    if (r.isHarnessError) {
      buf.writeln(
        '| ${r.caseId} | ${r.mode.label} | HARNESS_ERROR | HARNESS_ERROR | '
        'HARNESS_ERROR | ${r.sourcePeeks} | HARNESS_ERROR | N/A | '
        '${r.turns} | ${r.wallTimeMs} |',
      );
      continue;
    }
    final idiomPct = r.idiomScore == null
        ? 'N/A'
        : '${(r.idiomScore! * 100).toStringAsFixed(0)}%';
    buf.writeln(
      '| ${r.caseId} | ${r.mode.label} | '
      '${_mark(r.firstAttemptAnalyzeClean)} | '
      '${_mark(r.finalAnalyzeClean)} | '
      '${_mark(r.blueprintCompileClean)} | '
      '${r.sourcePeeks} | '
      '${_mark(r.behavioralPass)} | '
      '$idiomPct | '
      '${r.turns} | '
      '${r.wallTimeMs} |',
    );
  }
  buf.writeln();
  buf.writeln('## Mode Totals');
  buf.writeln();
  for (final mode in EvalMode.values) {
    final line = _formatModeSummaryLine(runs, mode);
    if (line != null) buf.writeln(line);
  }
  return '$buf';
}

String? _formatModeSummaryLine(List<CaseRunTelemetry> runs, EvalMode mode) {
  final modeRuns = [
    for (final r in runs)
      if (r.mode == mode) r,
  ];
  if (modeRuns.isEmpty) return null;
  final harnessErrors = modeRuns.where((r) => r.isHarnessError).length;
  final graded = [
    for (final r in modeRuns)
      if (!r.isHarnessError) r,
  ];
  final passed = graded.where((r) => r.behavioralPass).length;
  final avgIdiom = graded.isEmpty
      ? 'N/A'
      : '${(graded.fold<double>(0, (s, r) => s + (r.idiomScore ?? 0)) / graded.length * 100).toStringAsFixed(1)}%';
  final peeks = modeRuns.fold<int>(0, (sum, r) => sum + r.sourcePeeks);
  final libPeeks = modeRuns.fold<int>(0, (sum, r) => sum + r.libPeeks);
  final docPeeks = modeRuns.fold<int>(0, (sum, r) => sum + r.repoDocPeeks);
  final errorSuffix = harnessErrors > 0 ? ', $harnessErrors HARNESS_ERROR' : '';
  return '- `${mode.label}`: $passed/${graded.length} behavioral pass, '
      'avg idiom $avgIdiom, $peeks total source peeks '
      '($libPeeks lib, $docPeeks doc)$errorSuffix';
}

Map<String, Object?> _summarizeMode(
  List<CaseRunTelemetry> runs,
  EvalMode mode,
) {
  final subset = [
    for (final r in runs)
      if (r.mode == mode) r,
  ];
  if (subset.isEmpty) return const {'count': 0};
  final graded = [
    for (final r in subset)
      if (!r.isHarnessError) r,
  ];
  return {
    'count': subset.length,
    'graded_count': graded.length,
    'harness_errors': subset.length - graded.length,
    'first_attempt_analyze_clean': graded
        .where((r) => r.firstAttemptAnalyzeClean)
        .length,
    'final_analyze_clean': graded.where((r) => r.finalAnalyzeClean).length,
    'blueprint_compile_clean': graded
        .where((r) => r.blueprintCompileClean)
        .length,
    'behavioral_pass': graded.where((r) => r.behavioralPass).length,
    'total_source_peeks': subset.fold<int>(0, (s, r) => s + r.sourcePeeks),
    'total_lib_peeks': subset.fold<int>(0, (s, r) => s + r.libPeeks),
    'total_repo_doc_peeks': subset.fold<int>(0, (s, r) => s + r.repoDocPeeks),
    'avg_idiom_score': graded.isEmpty
        ? null
        : double.parse(
            (graded.fold<double>(0, (s, r) => s + (r.idiomScore ?? 0)) /
                    graded.length)
                .toStringAsFixed(4),
          ),
    'total_turns': subset.fold<int>(0, (s, r) => s + r.turns),
    'total_wall_time_ms': subset.fold<int>(0, (s, r) => s + r.wallTimeMs),
  };
}

String _mark(bool value) => value ? 'PASS' : 'FAIL';
