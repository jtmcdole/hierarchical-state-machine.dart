import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

/// Ordered list of all 6 HSM v4.0 skill evaluation trap case IDs.
const List<String> allEvalCaseIds = [
  '01_parental_and_defer',
  '02_choice_and_timers',
  '03_transition_kinds',
  '04_parallel_and_history',
  '05_submachine_ports',
  '06_do_cancellation',
];

/// Result of AST-based idiom grading on a candidate `lib/solution.dart`.
final class IdiomGrade {
  /// Names of checks that passed.
  final List<String> passedChecks;

  /// Names of checks that failed.
  final List<String> failedChecks;

  /// Creates an [IdiomGrade].
  const IdiomGrade({required this.passedChecks, required this.failedChecks});

  /// Fraction of idiom checks passed (`0.0` to `1.0`).
  double get score {
    final total = passedChecks.length + failedChecks.length;
    if (total == 0) return 1.0;
    return passedChecks.length / total;
  }

  /// Serializes this grade to a JSON-compatible map.
  Map<String, Object?> toJson() => {
    'score': double.parse(score.toStringAsFixed(4)),
    'passed_checks': passedChecks,
    'failed_checks': failedChecks,
  };
}

/// Complete grading outcome for one candidate solution.
final class GradeResult {
  /// Case identifier (e.g. `01_parental_and_defer`).
  final String caseId;

  /// Whether `dart analyze --fatal-infos` succeeded on the final solution.
  final bool finalAnalyzeClean;

  /// Whether the blueprint compiled with `errors.isEmpty` and `machine != null`.
  final bool blueprintCompileClean;

  /// Whether all hidden behavioral tests passed.
  final bool behavioralPass;

  /// Whether `lib/contract.dart` remained unmodified.
  final bool contractIntact;

  /// AST idiom score and breakdown.
  final IdiomGrade idiom;

  /// Optional diagnostic details from failed analyze or test runs.
  final String? details;

  /// Creates a [GradeResult].
  const GradeResult({
    required this.caseId,
    required this.finalAnalyzeClean,
    required this.blueprintCompileClean,
    required this.behavioralPass,
    required this.contractIntact,
    required this.idiom,
    this.details,
  });
}

const List<String> _publishedTopLevelFiles = [
  'pubspec.yaml',
  'README.md',
  'CHANGELOG.md',
  'LICENSE',
];

/// Stages a clean published-package snapshot of [packageRoot] in a temporary
/// directory so eval sandboxes only see files shipped in a `pub.dev` archive.
///
/// Copies `pubspec.yaml`, `README.md`, `CHANGELOG.md`, `LICENSE`, and `lib/`.
/// Includes `skills/` only when [includeSkills] is `true`, and always omits
/// `docs/`, `test/`, `example/`, `tool/`, `.agents/`, and `.config/`.
Future<Directory> stagePublishedPackage({
  required String packageRoot,
  required bool includeSkills,
}) async {
  final staged = await Directory.systemTemp.createTemp('hsm_eval_pkg_');
  for (final fileName in _publishedTopLevelFiles) {
    final sourceFile = File(p.join(packageRoot, fileName));
    if (sourceFile.existsSync()) {
      await sourceFile.copy(p.join(staged.path, fileName));
    }
  }
  await _copyDirectoryRecursive(
    Directory(p.join(packageRoot, 'lib')),
    Directory(p.join(staged.path, 'lib')),
  );
  if (includeSkills) {
    final skillsSource = Directory(p.join(packageRoot, 'skills'));
    if (skillsSource.existsSync()) {
      await _copyDirectoryRecursive(
        skillsSource,
        Directory(p.join(staged.path, 'skills')),
      );
    }
  }
  return staged;
}

Future<void> _copyDirectoryRecursive(Directory source, Directory dest) async {
  await dest.create(recursive: true);
  for (final entity in source.listSync(followLinks: false)) {
    final targetPath = p.join(dest.path, p.basename(entity.path));
    if (entity is File) {
      await entity.copy(targetPath);
    } else if (entity is Directory) {
      await _copyDirectoryRecursive(entity, Directory(targetPath));
    }
  }
}

/// Prepares a clean-room temporary consumer package for [caseId].
///
/// The workspace includes `pubspec.yaml` (path dependency on [dependencyPath]
/// or [packageRoot]), `analysis_options.yaml`, `lib/contract.dart`, and
/// `prompt.md`. The hidden `eval_behavior_test.dart` is intentionally NOT
/// copied until grading time.
Future<Directory> createEvalSandbox({
  required String packageRoot,
  required String caseId,
  required bool installSkill,
  String? dependencyPath,
}) async {
  final caseDir = p.join(packageRoot, 'tool', 'skill_eval', 'cases', caseId);
  final sandbox = await Directory.systemTemp.createTemp('hsm_eval_${caseId}_');
  await Directory(p.join(sandbox.path, 'lib')).create(recursive: true);
  await Directory(p.join(sandbox.path, 'test')).create(recursive: true);

  final escapedRoot = (dependencyPath ?? packageRoot).replaceAll(r'\', '/');
  await File(p.join(sandbox.path, 'pubspec.yaml')).writeAsString('''
name: hsm_eval_sandbox
publish_to: none

environment:
  sdk: ">=3.10.0 <4.0.0"

dependencies:
  hierarchical_state_machine:
    path: "$escapedRoot"

dev_dependencies:
  fake_async: ^1.3.3
  lints: ^6.1.0
  test: ^1.31.1
''');
  await File(p.join(sandbox.path, 'analysis_options.yaml')).writeAsString('''
include: package:lints/recommended.yaml

analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
''');

  await File(
    p.join(caseDir, 'lib', 'contract.dart'),
  ).copy(p.join(sandbox.path, 'lib', 'contract.dart'));
  await File(
    p.join(caseDir, 'prompt.md'),
  ).copy(p.join(sandbox.path, 'prompt.md'));

  final pubGet = await runPubGet(sandbox.path);
  if (pubGet.exitCode != 0) {
    throw StateError(
      'dart pub get failed for $caseId:\n${pubGet.stdout}\n${pubGet.stderr}',
    );
  }

  // Initialize a standalone git repository so `agy` anchors its workspace root
  // at this sandbox and discovers `.agents/skills/` cleanly.
  final gitInit = await Process.run('git', [
    'init',
    '-q',
  ], workingDirectory: sandbox.path);
  if (gitInit.exitCode != 0) {
    throw StateError(
      'git init failed for $caseId:\n${gitInit.stdout}\n${gitInit.stderr}',
    );
  }

  if (installSkill) {
    final install = await Process.run('dart', [
      'run',
      'skills@^1.0.0',
      'get',
      '--agent',
      'generic',
      '--package',
      'hierarchical_state_machine',
      '--all',
    ], workingDirectory: sandbox.path);
    if (install.exitCode != 0) {
      throw StateError(
        'dart run skills get failed for $caseId:\n'
        '${install.stdout}\n${install.stderr}',
      );
    }
    final installedSkill = File(
      p.join(
        sandbox.path,
        '.agents',
        'skills',
        'hierarchical-state-machine-statecharts',
        'SKILL.md',
      ),
    );
    if (!installedSkill.existsSync()) {
      throw StateError(
        'Expected skill at ${installedSkill.path} after dart run skills get.',
      );
    }
    await _mirrorSkillToGemini(sandbox.path);
  } else {
    final agentsSkills = Directory(p.join(sandbox.path, '.agents', 'skills'));
    if (agentsSkills.existsSync()) {
      throw StateError(
        'Baseline sandbox unexpectedly contains ${agentsSkills.path}.',
      );
    }
  }

  return sandbox;
}

Future<void> _mirrorSkillToGemini(String sandboxPath) async {
  const skillName = 'hierarchical-state-machine-statecharts';
  final sourceDir = Directory(
    p.join(sandboxPath, '.agents', 'skills', skillName),
  );
  if (!sourceDir.existsSync()) return;
  final geminiSkillsDir = Directory(p.join(sandboxPath, '.gemini', 'skills'));
  await geminiSkillsDir.create(recursive: true);
  final linkPath = p.join(geminiSkillsDir.path, skillName);
  await Link(linkPath).create(sourceDir.path);
}

/// Runs `dart pub get --offline`, falling back to online resolution if needed.
Future<ProcessResult> runPubGet(String workingDirectory) async {
  final offline = await Process.run('dart', [
    'pub',
    'get',
    '--offline',
  ], workingDirectory: workingDirectory);
  if (offline.exitCode == 0) return offline;
  return Process.run('dart', [
    'pub',
    'get',
  ], workingDirectory: workingDirectory);
}

/// Grades a candidate [solutionSource] for [caseId] in a fresh temporary
/// sandbox, cleaning up the sandbox when finished.
Future<GradeResult> gradeCaseSolution({
  required String packageRoot,
  required String caseId,
  required String solutionSource,
}) async {
  final sandbox = await createEvalSandbox(
    packageRoot: packageRoot,
    caseId: caseId,
    installSkill: false,
  );
  try {
    await File(
      p.join(sandbox.path, 'lib', 'solution.dart'),
    ).writeAsString(solutionSource);
    return await gradePreparedWorkspace(
      packageRoot: packageRoot,
      caseId: caseId,
      workspaceDir: sandbox.path,
    );
  } finally {
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  }
}

/// Grades an already-prepared [workspaceDir] by copying the hidden
/// `eval_behavior_test.dart` into `test/` and running analyze, compile,
/// behavioral tests, and AST idiom checks.
Future<GradeResult> gradePreparedWorkspace({
  required String packageRoot,
  required String caseId,
  required String workspaceDir,
}) async {
  final caseDir = p.join(packageRoot, 'tool', 'skill_eval', 'cases', caseId);
  final expectedContract = await File(
    p.join(caseDir, 'lib', 'contract.dart'),
  ).readAsString();
  final actualContractFile = File(p.join(workspaceDir, 'lib', 'contract.dart'));
  final contractIntact =
      actualContractFile.existsSync() &&
      await actualContractFile.readAsString() == expectedContract;

  final solutionFile = File(p.join(workspaceDir, 'lib', 'solution.dart'));
  if (!solutionFile.existsSync()) {
    return GradeResult(
      caseId: caseId,
      finalAnalyzeClean: false,
      blueprintCompileClean: false,
      behavioralPass: false,
      contractIntact: contractIntact,
      idiom: gradeSolutionAst(caseId, ''),
      details: 'lib/solution.dart was not created.',
    );
  }

  final solutionSource = await solutionFile.readAsString();
  final idiom = gradeSolutionAst(caseId, solutionSource);

  final analyze = await Process.run('dart', [
    'analyze',
    '--fatal-infos',
    'lib',
  ], workingDirectory: workspaceDir);
  final finalAnalyzeClean = analyze.exitCode == 0;

  // Copy the hidden behavioral test only during grading.
  await File(
    p.join(caseDir, 'eval_behavior_test.dart'),
  ).copy(p.join(workspaceDir, 'test', 'eval_behavior_test.dart'));

  final testRun = await Process.run('dart', [
    'test',
    '--reporter',
    'json',
    'test/eval_behavior_test.dart',
  ], workingDirectory: workspaceDir);
  final behavioralPass = testRun.exitCode == 0;
  final blueprintCompileClean =
      behavioralPass || _didCompileTestPass('${testRun.stdout}');

  final detailParts = <String>[
    if (!contractIntact) 'lib/contract.dart was modified.',
    if (!finalAnalyzeClean)
      'dart analyze failed:\n${analyze.stdout}\n${analyze.stderr}',
    if (!behavioralPass)
      'dart test failed:\n${testRun.stdout}\n${testRun.stderr}',
  ];

  return GradeResult(
    caseId: caseId,
    finalAnalyzeClean: finalAnalyzeClean,
    blueprintCompileClean: blueprintCompileClean,
    behavioralPass: behavioralPass,
    contractIntact: contractIntact,
    idiom: idiom,
    details: detailParts.isEmpty ? null : detailParts.join('\n---\n'),
  );
}

bool _didCompileTestPass(String jsonLines) {
  int? compileTestId;
  for (final line in LineSplitter.split(jsonLines)) {
    final event = _decodeJsonEvent(line);
    if (event == null) continue;
    final type = event['type'];
    if (type == 'testStart') {
      final testMap = event['test'];
      if (testMap is Map<Object?, Object?> &&
          testMap['name'] == 'blueprint compiles with zero validation errors') {
        compileTestId = testMap['id'] as int?;
      }
    } else if (type == 'testDone' &&
        compileTestId != null &&
        event['testID'] == compileTestId) {
      return event['result'] == 'success';
    }
  }
  return false;
}

Map<Object?, Object?>? _decodeJsonEvent(String line) {
  if (!line.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(line);
    return decoded is Map<Object?, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

/// Evaluates HSM v4.0 AST idiom checks on [source] for [caseId].
IdiomGrade gradeSolutionAst(String caseId, String source) {
  if (source.trim().isEmpty) {
    return const IdiomGrade(
      passedChecks: [],
      failedChecks: ['non_empty_solution'],
    );
  }

  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _IdiomAstVisitor();
  parsed.unit.visitChildren(visitor);

  final checks = <String, bool>{
    'uses_dot_shorthand': visitor.usesDotShorthand,
    'no_manual_timer': !visitor.usesManualTimer,
    'pure_guards': !visitor.hasImpureGuard,
    'no_dynamic': !visitor.usesDynamic,
    ..._caseSpecificChecks(caseId, visitor),
  };

  final passed = <String>[];
  final failed = <String>[];
  for (final MapEntry(:key, :value) in checks.entries) {
    if (value) {
      passed.add(key);
    } else {
      failed.add(key);
    }
  }
  return IdiomGrade(passedChecks: passed, failedChecks: failed);
}

Map<String, bool> _caseSpecificChecks(String caseId, _IdiomAstVisitor v) =>
    switch (caseId) {
      '01_parental_and_defer' => {
        'uses_defer': v.namedArgs.contains('defer'),
        'dry_parent_disconnect': v.disconnectedKeyCount == 1,
      },
      '02_choice_and_timers' => {
        'uses_after': v.namedArgs.contains('after'),
        'uses_choice':
            v.shorthandCalls.contains('choice') ||
            v.typeNames.contains('ChoiceBlueprint') ||
            v.typeNames.contains('PortChoiceBlueprint'),
        'uses_default_transition': v.namedArgs.contains('defaultTransition'),
      },
      '03_transition_kinds' => {
        'uses_targetless_internal': v.hasTargetlessInternalTo,
        'uses_explicit_external': v.usesExternalKind,
      },
      '04_parallel_and_history' => {
        'uses_parallel':
            v.shorthandCalls.contains('parallel') ||
            v.typeNames.contains('ParallelBlueprint') ||
            v.typeNames.contains('PortParallelBlueprint'),
        'uses_finish':
            v.shorthandCalls.contains('finish') ||
            v.typeNames.contains('FinalBlueprint') ||
            v.typeNames.contains('PortFinalBlueprint'),
        'uses_completion': v.namedArgs.contains('completion'),
        'uses_deep_history': v.usesDeepHistory,
      },
      '05_submachine_ports' => {
        'uses_port_machine_blueprint': v.typeNames.contains(
          'PortMachineBlueprint',
        ),
        'uses_entry_points': v.namedArgs.contains('entryPoints'),
        'uses_exit_points': v.namedArgs.contains('exitPoints'),
        'uses_entry_target': v.namedArgs.contains('entry'),
        'uses_exit_target': v.namedArgs.contains('exit'),
      },
      '06_do_cancellation' => {
        'uses_do_activity': v.namedArgs.contains('doActivity'),
        'uses_cancellation_token': v.usesCancellationTokenApi,
      },
      _ => const {},
    };

final class _IdiomAstVisitor extends RecursiveAstVisitor<void> {
  final Set<String> namedArgs = {};
  final Set<String> shorthandCalls = {};
  final Set<String> typeNames = {};

  bool usesDotShorthand = false;
  bool usesManualTimer = false;
  bool hasImpureGuard = false;
  bool usesDynamic = false;
  bool hasTargetlessInternalTo = false;
  bool usesExternalKind = false;
  bool usesDeepHistory = false;
  bool usesCancellationTokenApi = false;
  int disconnectedKeyCount = 0;

  @override
  void visitNamedType(NamedType node) {
    final name = node.name.lexeme;
    typeNames.add(name);
    if (name == 'dynamic') usesDynamic = true;
    if (name == 'Timer') usesManualTimer = true;
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final name = node.name;
    if (name == 'Timer') usesManualTimer = true;
    if (name == 'isCancelled' ||
        name == 'cancelled' ||
        name == 'whenCancelled') {
      usesCancellationTokenApi = true;
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) {
    usesDotShorthand = true;
    final methodName = node.memberName.name;
    shorthandCalls.add(methodName);
    if (methodName == 'to') {
      _checkTargetlessTo(node.argumentList.arguments);
    }
    super.visitDotShorthandInvocation(node);
  }

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) {
    usesDotShorthand = true;
    final ctorName = node.constructorName.name;
    shorthandCalls.add(ctorName);
    if (ctorName == 'to') {
      _checkTargetlessTo(node.argumentList.arguments);
    }
    super.visitDotShorthandConstructorInvocation(node);
  }

  @override
  void visitDotShorthandPropertyAccess(DotShorthandPropertyAccess node) {
    usesDotShorthand = true;
    super.visitDotShorthandPropertyAccess(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final methodName = node.methodName.name;
    if (methodName == 'to') {
      _checkTargetlessTo(node.argumentList.arguments);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final ctorName = node.constructorName.name?.name;
    if (ctorName == 'to') {
      _checkTargetlessTo(node.argumentList.arguments);
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    final label = node.name.lexeme;
    namedArgs.add(label);
    final expr = node.argumentExpression;
    if (label == 'guard') {
      final guardChecker = _GuardPurityVisitor();
      expr.visitChildren(guardChecker);
      if (guardChecker.isImpure) hasImpureGuard = true;
    } else if (label == 'kind' && _isNamedValue(expr, 'external')) {
      usesExternalKind = true;
    } else if (label == 'history' && _isNamedValue(expr, 'deep')) {
      usesDeepHistory = true;
    }
    super.visitNamedArgument(node);
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    if (_isNamedValue(node.key, 'disconnected')) {
      disconnectedKeyCount++;
    }
    super.visitMapLiteralEntry(node);
  }

  void _checkTargetlessTo(NodeList<Argument> arguments) {
    final names = <String>{
      for (final arg in arguments)
        if (arg is NamedArgument) arg.name.lexeme,
    };
    if (!names.contains('target') &&
        !names.contains('entry') &&
        !names.contains('exit')) {
      hasTargetlessInternalTo = true;
    }
  }

  bool _isNamedValue(Expression expr, String expected) => switch (expr) {
    DotShorthandPropertyAccess(:final propertyName) =>
      propertyName.name == expected,
    PrefixedIdentifier(:final identifier) => identifier.name == expected,
    PropertyAccess(:final propertyName) => propertyName.name == expected,
    _ => false,
  };
}

final class _GuardPurityVisitor extends RecursiveAstVisitor<void> {
  static const _mutatingMethods = {
    'add',
    'addAll',
    'remove',
    'removeAt',
    'clear',
    'handle',
    'stop',
    'start',
    'writeAsString',
    'writeAsStringSync',
  };

  bool isImpure = false;

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    isImpure = true;
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    final op = node.operator.lexeme;
    if (op == '++' || op == '--') isImpure = true;
    super.visitPostfixExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    final op = node.operator.lexeme;
    if (op == '++' || op == '--') isImpure = true;
    super.visitPrefixExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_mutatingMethods.contains(node.methodName.name)) {
      isImpure = true;
    }
    super.visitMethodInvocation(node);
  }
}
