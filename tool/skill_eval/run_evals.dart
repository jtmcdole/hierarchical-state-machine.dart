import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'grader.dart';
import 'telemetry.dart';

/// Clean-room A/B evaluation runner for the `hierarchical_state_machine`
/// package skill.
///
/// Defaults to headless Antigravity CLI (`agy`) with `--output-format
/// stream-json`.
///
/// Usage:
/// ```bash
/// dart run tool/skill_eval/run_evals.dart \
///   [--mode=baseline|with-skill|both] \
///   [--case=<case_id>] \
///   [--agent-cmd=agy] \
///   [--model=<model_id>] \
///   [--effort=none|low|medium|high|xhigh|max] \
///   [--concurrency=3] \
///   [--out-dir=<path>]
/// ```
Future<void> main(List<String> args) async {
  final options = _parseArgs(args);
  if (options == null) return;

  final packageRoot = _findPackageRoot();
  final runId = _formatRunId(DateTime.now().toUtc());
  final runOutDir = Directory(p.join(options.outDir, runId));
  await runOutDir.create(recursive: true);

  final tasks = [
    for (final caseId in options.cases)
      for (final mode in options.modes) (caseId, mode),
  ];
  final runs = await _executeTasks(
    tasks: tasks,
    packageRoot: packageRoot,
    options: options,
    runOutDir: runOutDir.path,
  );
  final anyHarnessError = runs.any((r) => r.isHarnessError);

  final mdReport = formatTelemetryMarkdown(runs);
  final jsonReport = formatTelemetryJson(runs);
  await File(p.join(runOutDir.path, 'report.md')).writeAsString(mdReport);
  await File(p.join(runOutDir.path, 'report.json')).writeAsString(jsonReport);

  stdout.writeln();
  stdout.write(mdReport);
  stdout.writeln('Saved run artifacts and reports to ${runOutDir.path}');
  if (anyHarnessError) {
    exitCode = 1;
  }
}

Future<List<CaseRunTelemetry>> _executeTasks({
  required List<(String, EvalMode)> tasks,
  required String packageRoot,
  required _EvalCliOptions options,
  required String runOutDir,
}) async {
  final results = List<CaseRunTelemetry?>.filled(tasks.length, null);
  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      final index = nextIndex;
      if (index >= tasks.length) return;
      nextIndex++;
      final (caseId, mode) = tasks[index];
      stdout.writeln('==> Running $caseId [${mode.label}]...');
      final result = await _runSingleCase(
        packageRoot: packageRoot,
        caseId: caseId,
        mode: mode,
        options: options,
        runOutDir: runOutDir,
      );
      results[index] = result;
      _logRunResult(result);
    }
  }

  final workerCount = math.min(options.concurrency, tasks.length);
  await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
  return [for (final r in results) r!];
}

void _logRunResult(CaseRunTelemetry result) {
  if (result.isHarnessError) {
    stderr.writeln(
      'HARNESS_ERROR [${result.caseId} / ${result.mode.label}] '
      '(exitCode=${result.agentExitCode}): ${result.harnessError}',
    );
    return;
  }
  stdout.writeln(
    '<<< Done ${result.caseId} [${result.mode.label}]: '
    'analyze=${result.finalAnalyzeClean} '
    'compile=${result.blueprintCompileClean} '
    'behavior=${result.behavioralPass} '
    'idiom=${((result.idiomScore ?? 0) * 100).toStringAsFixed(0)}% '
    'peeks=${result.sourcePeeks}(${result.libPeeks}L+${result.repoDocPeeks}D) '
    'skill=${result.readSkill} '
    'turns=${result.turns} '
    'wall=${result.wallTimeMs}ms',
  );
}

Future<CaseRunTelemetry> _runSingleCase({
  required String packageRoot,
  required String caseId,
  required EvalMode mode,
  required _EvalCliOptions options,
  required String runOutDir,
}) async {
  final artifactDir = Directory(p.join(runOutDir, '${caseId}_${mode.label}'));
  await artifactDir.create(recursive: true);

  final stagedPkg = await stagePublishedPackage(
    packageRoot: packageRoot,
    includeSkills: mode == .withSkill,
  );
  Directory? sandbox;
  final stopwatch = Stopwatch()..start();
  try {
    sandbox = await createEvalSandbox(
      packageRoot: packageRoot,
      dependencyPath: stagedPkg.path,
      caseId: caseId,
      installSkill: mode == .withSkill,
    );
    final promptText = _buildAgentPrompt(sandbox.path);
    final agentResult = await _invokeAgent(
      options: options,
      workspaceDir: sandbox.path,
      prompt: promptText,
    );
    stopwatch.stop();

    final rawStdout = '${agentResult.stdout}';
    final rawStderr = '${agentResult.stderr}';
    await File(
      p.join(artifactDir.path, 'stdout.ndjson'),
    ).writeAsString(rawStdout);
    await File(p.join(artifactDir.path, 'stderr.log')).writeAsString(rawStderr);

    final trace = parseAgentTrace(rawStdout, packagePath: stagedPkg.path);
    final solutionFile = File(p.join(sandbox.path, 'lib', 'solution.dart'));
    if (solutionFile.existsSync()) {
      await solutionFile.copy(p.join(artifactDir.path, 'solution.dart'));
    }

    final harnessError = _detectHarnessError(
      exitCode: agentResult.exitCode,
      stderrText: rawStderr,
      trace: trace,
      solutionExists: solutionFile.existsSync(),
    );
    if (harnessError != null) {
      return CaseRunTelemetry(
        caseId: caseId,
        mode: mode,
        harnessError: harnessError,
        agentExitCode: agentResult.exitCode,
        firstAttemptAnalyzeClean: false,
        finalAnalyzeClean: false,
        blueprintCompileClean: false,
        libPeeks: trace.libPeeks,
        repoDocPeeks: trace.repoDocPeeks,
        behavioralPass: false,
        idiomScore: null,
        idiom: null,
        turns: trace.turns,
        wallTimeMs: stopwatch.elapsedMilliseconds,
        contractIntact: false,
        readSkill: trace.readSkill,
        artifactDir: artifactDir.path,
        details: harnessError,
      );
    }

    final grade = await gradePreparedWorkspace(
      packageRoot: packageRoot,
      caseId: caseId,
      workspaceDir: sandbox.path,
    );

    return CaseRunTelemetry(
      caseId: caseId,
      mode: mode,
      agentExitCode: agentResult.exitCode,
      firstAttemptAnalyzeClean:
          trace.firstAnalyzeClean ?? grade.finalAnalyzeClean,
      finalAnalyzeClean: grade.finalAnalyzeClean,
      blueprintCompileClean: grade.blueprintCompileClean,
      libPeeks: trace.libPeeks,
      repoDocPeeks: trace.repoDocPeeks,
      behavioralPass: grade.behavioralPass,
      idiomScore: grade.idiom.score,
      idiom: grade.idiom,
      turns: trace.turns,
      wallTimeMs: stopwatch.elapsedMilliseconds,
      contractIntact: grade.contractIntact,
      readSkill: trace.readSkill,
      artifactDir: artifactDir.path,
      details: grade.details,
    );
  } finally {
    if (sandbox != null && sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
    if (stagedPkg.existsSync()) {
      await stagedPkg.delete(recursive: true);
    }
  }
}

String? _detectHarnessError({
  required int exitCode,
  required String stderrText,
  required AgentTraceMetrics trace,
  required bool solutionExists,
}) {
  final stderrTail = stderrText.trim();
  if (exitCode != 0) {
    return 'Agent exited with code $exitCode'
        '${stderrTail.isEmpty ? '' : ': $stderrTail'}';
  }
  if (trace.hasResultError) {
    return 'Agent returned error result status "${trace.resultStatus}"'
        '${trace.resultError == null ? '' : ': ${trace.resultError}'}'
        '${stderrTail.isEmpty ? '' : '\n$stderrTail'}';
  }
  if (!solutionExists) {
    return 'Agent completed without writing lib/solution.dart'
        '${stderrTail.isEmpty ? '' : '\n$stderrTail'}';
  }
  return null;
}

String _buildAgentPrompt(String sandboxPath) =>
    '''
Read prompt.md and lib/contract.dart in the current workspace ($sandboxPath),
and implement lib/solution.dart to satisfy all requirements in prompt.md.

Rules:
- Do NOT modify lib/contract.dart or pubspec.yaml.
- Run `dart analyze --fatal-infos lib` before finishing.
- Keep all guards pure and side-effect-free.
''';

Future<ProcessResult> _invokeAgent({
  required _EvalCliOptions options,
  required String workspaceDir,
  required String prompt,
}) async {
  if (options.agentCmd == 'agy') {
    final agyArgs = <String>[
      '--dangerously-skip-permissions',
      '--output-format',
      'stream-json',
      if (options.model case final m?) ...['--model', m],
      if (options.effort case final e?) ...['--effort', e],
      '-p',
      prompt,
    ];
    return Process.run('agy', agyArgs, workingDirectory: workspaceDir);
  }
  if (options.agentCmd == 'gemini') {
    final geminiArgs = <String>[
      '--yolo',
      '--output-format',
      'stream-json',
      if (options.model case final m?) ...['--model', m],
      '-p',
      prompt,
    ];
    return Process.run('gemini', geminiArgs, workingDirectory: workspaceDir);
  }
  final promptFile = File(p.join(workspaceDir, '.eval_agent_prompt.md'));
  await promptFile.writeAsString(prompt);
  final expanded = options.agentCmd
      .replaceAll('{prompt_file}', promptFile.path)
      .replaceAll('{workspace}', workspaceDir);
  return Process.run('sh', ['-c', expanded], workingDirectory: workspaceDir);
}

String _formatRunId(DateTime utc) {
  String pad2(int n) => n.toString().padLeft(2, '0');
  return '${utc.year}${pad2(utc.month)}${pad2(utc.day)}T'
      '${pad2(utc.hour)}${pad2(utc.minute)}${pad2(utc.second)}Z';
}

final class _EvalCliOptions {
  final List<EvalMode> modes;
  final List<String> cases;
  final String agentCmd;
  final String? model;
  final String? effort;
  final int concurrency;
  final String outDir;

  const _EvalCliOptions({
    required this.modes,
    required this.cases,
    required this.agentCmd,
    required this.model,
    required this.effort,
    required this.concurrency,
    required this.outDir,
  });
}

const _validEfforts = {'none', 'low', 'medium', 'high', 'xhigh', 'max'};

_EvalCliOptions? _parseArgs(List<String> args) {
  var modeArg = 'both';
  final selectedCases = <String>[];
  var agentCmd = 'agy';
  String? model;
  String? effort;
  var concurrencyArg = '3';
  var outDir = p.join('tool', 'skill_eval', 'results');

  for (final arg in args) {
    if (arg == '--help' || arg == '-h') {
      _printUsage();
      return null;
    }
    final parsed = _applyOption(
      arg,
      selectedCases: selectedCases,
      onMode: (v) => modeArg = v,
      onAgentCmd: (v) => agentCmd = v,
      onModel: (v) => model = v,
      onEffort: (v) => effort = v,
      onConcurrency: (v) => concurrencyArg = v,
      onOutDir: (v) => outDir = v,
    );
    if (!parsed) {
      stderr.writeln('Unknown option: $arg');
      exitCode = 64;
      return null;
    }
  }

  return _validateOptions(
    modeArg: modeArg,
    selectedCases: selectedCases,
    agentCmd: agentCmd,
    model: model,
    effort: effort,
    concurrencyArg: concurrencyArg,
    outDir: outDir,
  );
}

void _printUsage() {
  stdout.writeln(
    'Usage: dart run tool/skill_eval/run_evals.dart '
    '[--mode=baseline|with-skill|both] [--case=<id>] '
    '[--agent-cmd=agy] [--model=<id>] '
    '[--effort=none|low|medium|high|xhigh|max] '
    '[--concurrency=3] [--out-dir=<path>]',
  );
}

bool _applyOption(
  String arg, {
  required List<String> selectedCases,
  required void Function(String) onMode,
  required void Function(String) onAgentCmd,
  required void Function(String) onModel,
  required void Function(String) onEffort,
  required void Function(String) onConcurrency,
  required void Function(String) onOutDir,
}) {
  if (arg.startsWith('--mode=')) {
    onMode(arg.substring('--mode='.length));
    return true;
  }
  if (arg.startsWith('--case=')) {
    selectedCases.addAll(
      arg.substring('--case='.length).split(',').where((s) => s.isNotEmpty),
    );
    return true;
  }
  if (arg.startsWith('--agent-cmd=')) {
    onAgentCmd(arg.substring('--agent-cmd='.length));
    return true;
  }
  if (arg.startsWith('--model=')) {
    onModel(arg.substring('--model='.length));
    return true;
  }
  if (arg.startsWith('--effort=')) {
    onEffort(arg.substring('--effort='.length));
    return true;
  }
  if (arg.startsWith('--concurrency=')) {
    onConcurrency(arg.substring('--concurrency='.length));
    return true;
  }
  if (arg.startsWith('--out-dir=')) {
    onOutDir(arg.substring('--out-dir='.length));
    return true;
  }
  return false;
}

_EvalCliOptions? _validateOptions({
  required String modeArg,
  required List<String> selectedCases,
  required String agentCmd,
  required String? model,
  required String? effort,
  required String concurrencyArg,
  required String outDir,
}) {
  final modes = switch (modeArg) {
    'baseline' => [EvalMode.baseline],
    'with-skill' => [EvalMode.withSkill],
    'both' => [EvalMode.baseline, EvalMode.withSkill],
    _ => null,
  };
  if (modes == null) {
    stderr.writeln(
      'Invalid --mode="$modeArg". Use baseline, with-skill, both.',
    );
    exitCode = 64;
    return null;
  }
  if (effort != null && !_validEfforts.contains(effort)) {
    stderr.writeln(
      'Invalid --effort="$effort". Valid: ${_validEfforts.join(', ')}',
    );
    exitCode = 64;
    return null;
  }
  final concurrency = int.tryParse(concurrencyArg);
  if (concurrency == null || concurrency < 1) {
    stderr.writeln(
      'Invalid --concurrency="$concurrencyArg". Expected integer >= 1.',
    );
    exitCode = 64;
    return null;
  }
  final cases = selectedCases.isEmpty ? allEvalCaseIds : selectedCases;
  for (final id in cases) {
    if (!allEvalCaseIds.contains(id)) {
      stderr.writeln(
        'Unknown --case="$id". Valid: ${allEvalCaseIds.join(', ')}',
      );
      exitCode = 64;
      return null;
    }
  }
  return _EvalCliOptions(
    modes: modes,
    cases: cases,
    agentCmd: agentCmd,
    model: model,
    effort: effort,
    concurrency: concurrency,
    outDir: outDir,
  );
}

String _findPackageRoot() {
  var dir = Directory.current;
  while (!File(p.join(dir.path, 'pubspec.yaml')).existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Could not locate pubspec.yaml from ${Directory.current.path}',
      );
    }
    dir = parent;
  }
  return dir.path;
}
