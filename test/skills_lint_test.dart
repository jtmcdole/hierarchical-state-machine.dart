import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart'
    show
        CompilationUnit,
        FunctionDeclaration,
        NamedType,
        TopLevelVariableDeclaration,
        TypeAnnotation;
import 'package:path/path.dart' as p;
import 'package:skills_lint/skills_lint.dart';
import 'package:test/test.dart';

/// Custom [SkillRule] that extracts fenced `dart` code blocks from `SKILL.md`,
/// runs `dart analyze --fatal-infos` against this workspace package, and
/// executes complete blueprint snippets to assert `blueprint.compile()` returns
/// zero validation errors.
final class CompiledDartExamplesRule extends SkillRule {
  /// Absolute path to the `hierarchical_state_machine` package root.
  final String packageRoot;

  /// Creates a [CompiledDartExamplesRule] anchored at [packageRoot].
  CompiledDartExamplesRule({required this.packageRoot});

  @override
  final String name = 'compiled-dart-examples';

  @override
  final AnalysisSeverity severity = AnalysisSeverity.error;

  static final _dartFencePattern = RegExp(
    r'```dart\s*\r?\n(.*?)```',
    dotAll: true,
  );

  @override
  Future<List<ValidationError>> validate(SkillContext context) async {
    final matches = _dartFencePattern.allMatches(context.rawContent).toList();
    if (matches.isEmpty) return const [];

    final tempDir = await Directory.systemTemp.createTemp('hsm_skill_check_');
    try {
      await _writeTempPackage(tempDir);
      final blocks = <_CodeBlock>[];
      for (var i = 0; i < matches.length; i++) {
        final match = matches[i];
        final code = match.group(1)!.trim();
        final startLine = context.offsetToLine(match.start);
        final fileName = 'example_$i.dart';
        await File(
          p.join(tempDir.path, 'lib', fileName),
        ).writeAsString('$code\n');
        blocks.add(
          _CodeBlock(
            index: i,
            fileName: fileName,
            code: code,
            startLine: startLine,
          ),
        );
      }

      final errors = <ValidationError>[];
      final pubGet = await _runPubGet(tempDir.path);
      if (pubGet.exitCode != 0) {
        return [
          ValidationError(
            ruleId: name,
            severity: severity,
            file: SkillContext.skillFileName,
            message:
                'Failed to resolve temporary package for SKILL.md examples:\n'
                '${pubGet.stdout}\n${pubGet.stderr}',
          ),
        ];
      }

      final analyze = await Process.run('dart', [
        'analyze',
        '--fatal-infos',
      ], workingDirectory: tempDir.path);
      if (analyze.exitCode != 0) {
        errors.add(
          ValidationError(
            ruleId: name,
            severity: severity,
            file: SkillContext.skillFileName,
            message:
                'Fenced Dart examples in SKILL.md failed `dart analyze '
                '--fatal-infos`:\n${analyze.stdout}\n${analyze.stderr}',
          ),
        );
        return errors;
      }

      for (final block in blocks) {
        final compileError = await _verifyBlueprintCompiles(tempDir, block);
        if (compileError != null) errors.add(compileError);
      }
      return errors;
    } finally {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  Future<void> _writeTempPackage(Directory tempDir) async {
    final escapedRoot = packageRoot.replaceAll(r'\', '/');
    await Directory(p.join(tempDir.path, 'lib')).create(recursive: true);
    await Directory(p.join(tempDir.path, 'bin')).create(recursive: true);
    await File(p.join(tempDir.path, 'pubspec.yaml')).writeAsString('''
name: hsm_skill_example_check
publish_to: none

environment:
  sdk: ">=3.10.0 <4.0.0"

dependencies:
  hierarchical_state_machine:
    path: "$escapedRoot"

dev_dependencies:
  lints: ^6.1.0
''');
    await File(p.join(tempDir.path, 'analysis_options.yaml')).writeAsString('''
include: package:lints/recommended.yaml

analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
''');
  }

  Future<ProcessResult> _runPubGet(String workingDirectory) async {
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

  Future<ValidationError?> _verifyBlueprintCompiles(
    Directory tempDir,
    _CodeBlock block,
  ) async {
    final parsed = parseString(content: block.code, throwIfDiagnostics: false);
    final hasMain = parsed.unit.declarations.any(
      (d) => d is FunctionDeclaration && d.name.lexeme == 'main',
    );

    final String targetScript;
    if (hasMain) {
      targetScript = p.join('lib', block.fileName);
    } else {
      final harness = _buildHarnessSource(block.fileName, parsed.unit);
      if (harness == null) return null;
      targetScript = p.join('bin', 'run_${block.index}.dart');
      await File(p.join(tempDir.path, targetScript)).writeAsString(harness);
    }

    final result = await Process.run('dart', [
      'run',
      targetScript,
    ], workingDirectory: tempDir.path);
    if (result.exitCode == 0) return null;

    return ValidationError(
      ruleId: name,
      severity: severity,
      file: SkillContext.skillFileName,
      region: SourceRegion(
        startLine: block.startLine,
        startColumn: 1,
        endLine: block.startLine,
        endColumn: 1,
      ),
      message:
          'Dart example #${block.index + 1} (line ${block.startLine}) failed '
          'blueprint compilation check:\n${result.stdout}\n${result.stderr}',
    );
  }

  String? _buildHarnessSource(String fileName, CompilationUnit unit) {
    final checks = <String>[];
    for (final decl in unit.declarations) {
      if (decl is FunctionDeclaration &&
          !decl.name.lexeme.startsWith('_') &&
          _isBlueprintType(decl.returnType) &&
          (decl.functionExpression.parameters?.parameters.isEmpty ?? false)) {
        checks.add(_compileAssertion('example.${decl.name.lexeme}()'));
      } else if (decl is TopLevelVariableDeclaration &&
          _isBlueprintType(decl.variables.type)) {
        for (final variable in decl.variables.variables) {
          if (!variable.name.lexeme.startsWith('_')) {
            checks.add(_compileAssertion('example.${variable.name.lexeme}'));
          }
        }
      }
    }
    if (checks.isEmpty) return null;

    return '''
import 'package:hsm_skill_example_check/$fileName' as example;

void main() {
${checks.join('\n')}
}
''';
  }

  bool _isBlueprintType(TypeAnnotation? type) {
    if (type is! NamedType) return false;
    final name = type.name.lexeme;
    return name == 'MachineBlueprint' || name == 'PortMachineBlueprint';
  }

  String _compileAssertion(String expr) =>
      '''
  {
    final (machine, errors) = ($expr).compile();
    if (errors.isNotEmpty || machine == null) {
      throw StateError('Blueprint failed to compile: \$errors');
    }
  }''';
}

final class _CodeBlock {
  final int index;
  final String fileName;
  final String code;
  final int startLine;

  const _CodeBlock({
    required this.index,
    required this.fileName,
    required this.code,
    required this.startLine,
  });
}

void main() {
  test(
    'skills pass skills_lint with compiled Dart example validation',
    () async {
      final Configuration config = await ConfigParser.loadConfig();
      expect(
        config.parsingErrors,
        isEmpty,
        reason: 'Fix the skills_lint.yaml errors listed in this failure.',
      );
      expect(
        config.directoryConfigs,
        isNotEmpty,
        reason: 'skills_lint.yaml must list at least one skills directory.',
      );

      final bool passed = await validateSkills(
        config: config,
        customRules: [
          CompiledDartExamplesRule(packageRoot: Directory.current.path),
        ],
      );

      expect(
        passed,
        isTrue,
        reason: 'skills_lint found errors. Its findings are printed above.',
      );
    },
  );

  test(
    'consumer package discovers and installs hierarchical-state-machine-statecharts via dart run skills',
    () async {
      final packageRoot = Directory.current.path.replaceAll(r'\', '/');
      final consumerDir = await Directory.systemTemp.createTemp(
        'hsm_skill_consumer_',
      );
      addTearDown(() async {
        if (consumerDir.existsSync()) {
          await consumerDir.delete(recursive: true);
        }
      });

      await File(p.join(consumerDir.path, 'pubspec.yaml')).writeAsString('''
name: hsm_skill_consumer
publish_to: none

environment:
  sdk: ">=3.10.0 <4.0.0"

dependencies:
  hierarchical_state_machine:
    path: "$packageRoot"
''');

      var pubGet = await Process.run('dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: consumerDir.path);
      if (pubGet.exitCode != 0) {
        pubGet = await Process.run('dart', [
          'pub',
          'get',
        ], workingDirectory: consumerDir.path);
      }
      expect(
        pubGet.exitCode,
        0,
        reason: 'dart pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}',
      );

      final install = await Process.run('dart', [
        'run',
        'skills@^1.0.0',
        'get',
        '--agent',
        'generic',
        '--package',
        'hierarchical_state_machine',
        '--all',
      ], workingDirectory: consumerDir.path);
      expect(
        install.exitCode,
        0,
        reason:
            'dart run skills get failed:\n${install.stdout}\n${install.stderr}',
      );

      final installedSkill = File(
        p.join(
          consumerDir.path,
          '.agents',
          'skills',
          'hierarchical-state-machine-statecharts',
          'SKILL.md',
        ),
      );
      expect(installedSkill.existsSync(), isTrue);
      final sourceSkill = File(
        p.join(
          Directory.current.path,
          'skills',
          'hierarchical-state-machine-statecharts',
          'SKILL.md',
        ),
      );
      expect(
        installedSkill.readAsStringSync(),
        equals(sourceSkill.readAsStringSync()),
      );
    },
  );
}
