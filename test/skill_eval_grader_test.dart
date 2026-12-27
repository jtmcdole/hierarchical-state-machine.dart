import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/skill_eval/grader.dart';
import '../tool/skill_eval/telemetry.dart';

void main() {
  final packageRoot = Directory.current.path;

  group('Skill eval grader self-test (6 gold solutions, zero LLM calls)', () {
    for (final caseId in allEvalCaseIds) {
      test('gold solution passes full grader for $caseId', () async {
        final caseDir = p.join(
          packageRoot,
          'tool',
          'skill_eval',
          'cases',
          caseId,
        );
        expect(File(p.join(caseDir, 'prompt.md')).existsSync(), isTrue);
        expect(
          File(p.join(caseDir, 'lib', 'contract.dart')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(caseDir, 'eval_behavior_test.dart')).existsSync(),
          isTrue,
        );

        final goldSource = await File(
          p.join(caseDir, 'gold_solution.dart'),
        ).readAsString();
        final result = await gradeCaseSolution(
          packageRoot: packageRoot,
          caseId: caseId,
          solutionSource: goldSource,
        );

        expect(result.contractIntact, isTrue, reason: result.details);
        expect(result.finalAnalyzeClean, isTrue, reason: result.details);
        expect(result.blueprintCompileClean, isTrue, reason: result.details);
        expect(result.behavioralPass, isTrue, reason: result.details);
        expect(
          result.idiom.failedChecks,
          isEmpty,
          reason:
              'Gold solution failed idiom checks: ${result.idiom.failedChecks}',
        );
        expect(result.idiom.score, equals(1.0));
      });
    }
  });

  group('AST idiom grader negative assertions and telemetry formatting', () {
    test('flags manual Timer, impure guard mutations, and missing idioms', () {
      const badTimerSolution = '''
import 'dart:async';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

MachineBlueprint<String, String> build(dynamic hooks) {
  Timer(const Duration(seconds: 5), () {});
  var counter = 0;
  return MachineBlueprint<String, String>(
    root: CompositeBlueprint<String, String>(
      id: 'root',
      children: [
        CompositeBlueprint<String, String>(
          id: 'a',
          on: {
            'ev': TransitionBlueprint<String, String>.to(
              target: 'a',
              guard: (_, _) {
                counter++;
                return counter > 0;
              },
            ),
          },
        ),
      ],
    ),
  );
}
''';
      final grade = gradeSolutionAst('02_choice_and_timers', badTimerSolution);
      expect(
        grade.failedChecks,
        containsAll([
          'uses_dot_shorthand',
          'no_manual_timer',
          'pure_guards',
          'no_dynamic',
          'uses_after',
          'uses_choice',
          'uses_default_transition',
        ]),
      );
      expect(grade.score, equals(0.0));
    });

    test(
      'triggers.json is valid and has positive and negative trigger cases',
      () {
        final raw = File(
          p.join(packageRoot, 'tool', 'skill_eval', 'triggers.json'),
        ).readAsStringSync();
        final decoded = jsonDecode(raw) as Map<String, Object?>;
        expect(
          decoded['skill'],
          equals('hierarchical-state-machine-statecharts'),
        );
        final cases = decoded['cases'] as List<Object?>;
        var positives = 0;
        var negatives = 0;
        for (final item in cases) {
          final map = item as Map<String, Object?>;
          expect(map['id'], isA<String>());
          expect((map['prompt'] as String).trim(), isNotEmpty);
          if (map['should_trigger'] as bool) {
            positives++;
          } else {
            negatives++;
          }
        }
        expect(positives, greaterThanOrEqualTo(4));
        expect(negatives, greaterThanOrEqualTo(3));
      },
    );

    test('telemetry formatter emits valid JSON and Markdown tables', () {
      const sampleIdiom = IdiomGrade(
        passedChecks: ['uses_dot_shorthand', 'pure_guards'],
        failedChecks: [],
      );
      final runs = [
        const CaseRunTelemetry(
          caseId: '01_parental_and_defer',
          mode: .baseline,
          firstAttemptAnalyzeClean: false,
          finalAnalyzeClean: true,
          blueprintCompileClean: true,
          libPeeks: 2,
          repoDocPeeks: 1,
          behavioralPass: false,
          idiomScore: 0.5,
          idiom: sampleIdiom,
          turns: 4,
          wallTimeMs: 4200,
          contractIntact: true,
        ),
        const CaseRunTelemetry(
          caseId: '01_parental_and_defer',
          mode: .withSkill,
          firstAttemptAnalyzeClean: true,
          finalAnalyzeClean: true,
          blueprintCompileClean: true,
          libPeeks: 0,
          repoDocPeeks: 0,
          behavioralPass: true,
          idiomScore: 1.0,
          idiom: sampleIdiom,
          turns: 2,
          wallTimeMs: 2100,
          contractIntact: true,
        ),
      ];

      final md = formatTelemetryMarkdown(runs);
      expect(md, contains('| Case | Mode |'));
      expect(md, contains('01_parental_and_defer'));
      expect(md, contains('`with-skill`: 1/1 behavioral pass'));

      final parsed =
          jsonDecode(formatTelemetryJson(runs)) as Map<String, Object?>;
      final summary = parsed['summary'] as Map<String, Object?>;
      expect(
        (summary['with-skill'] as Map<String, Object?>)['behavioral_pass'],
        equals(1),
      );
      expect(
        (summary['baseline'] as Map<String, Object?>)['total_source_peeks'],
        equals(3),
      );
      expect(
        (summary['baseline'] as Map<String, Object?>)['total_lib_peeks'],
        equals(2),
      );
      expect(
        (summary['baseline'] as Map<String, Object?>)['total_repo_doc_peeks'],
        equals(1),
      );
    });

    test('parses agy stream-json init, step_update, and result events', () {
      const ndjson = '''
{"event":"init","conversation_id":"c1","init":{"cwd":"/tmp/sb","permission_mode":"always-proceed"}}
{"event":"step_update","step_update":{"step_index":0,"state":"DONE","step_type":"user_input"}}
{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"agent_response"}}
{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/tmp/sb/.agents/skills/hierarchical-state-machine-statecharts/SKILL.md"}}}}
{"event":"step_update","step_update":{"step_index":2,"state":"DONE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/tmp/sb/.agents/skills/hierarchical-state-machine-statecharts/SKILL.md"},"output":"330 lines"}}}
{"event":"step_update","step_update":{"step_index":3,"state":"ACTIVE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/home/dev/hierarchical-state-machine.dart/lib/src/blueprints/states.dart"}}}}
{"event":"step_update","step_update":{"step_index":3,"state":"DONE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/home/dev/hierarchical-state-machine.dart/lib/src/blueprints/states.dart"},"output":"200 lines"}}}
{"event":"step_update","step_update":{"step_index":9,"state":"DONE","step_type":"tool","tool_name":"read_file","tool_info":{"name":"read_file","parameters":{"Path":"/tmp/hsm_eval_pkg_xyz123/README.md"},"output":"120 lines"}}}
{"event":"step_update","step_update":{"step_index":10,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"ls -la /tmp/hsm_eval_pkg_xyz123/lib"},"output":"src"}}}
{"event":"step_update","step_update":{"step_index":11,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"rg Foo /tmp/hsm_eval_pkg_xyz123/CHANGELOG.md"},"output":""}}}
{"event":"step_update","step_update":{"step_index":4,"state":"DONE","step_type":"agent_response"}}
{"event":"step_update","step_update":{"step_index":5,"state":"DONE","step_type":"tool","tool_name":"write_file","tool_info":{"name":"write_file","parameters":{"Path":"/tmp/sb/lib/solution.dart","Content":"// note about hierarchical-state-machine.dart"}}}}
{"event":"step_update","step_update":{"step_index":6,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"dart analyze --fatal-infos lib"},"output":"1 issue found."}}}
{"event":"step_update","step_update":{"step_index":7,"state":"DONE","step_type":"agent_response"}}
{"event":"step_update","step_update":{"step_index":8,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"dart analyze --fatal-infos lib"},"output":"No issues found!"}}}
{"event":"result","result":{"conversation_id":"c1","status":"SUCCESS","num_turns":1}}
''';
      final metrics = parseAgentTrace(
        ndjson,
        packagePath: '/tmp/hsm_eval_pkg_xyz123',
      );
      expect(metrics.turns, equals(3));
      expect(metrics.libPeeks, equals(2));
      expect(metrics.repoDocPeeks, equals(2));
      expect(metrics.sourcePeeks, equals(4));
      expect(metrics.readSkill, isTrue);
      expect(metrics.firstAnalyzeClean, isFalse);
      expect(metrics.resultStatus, equals('SUCCESS'));
      expect(metrics.hasResultError, isFalse);

      const errorResult =
          '{"event":"result","result":{"status":"ERROR","error":"quota exceeded"}}';
      final errMetrics = parseAgentTrace(errorResult);
      expect(errMetrics.hasResultError, isTrue);
      expect(errMetrics.resultError, equals('quota exceeded'));
    });

    test(
      'surfaces HARNESS_ERROR cleanly instead of scoring missing solution as 0%',
      () {
        final runs = [
          const CaseRunTelemetry(
            caseId: '05_submachine_ports',
            mode: .baseline,
            harnessError: 'Agent exited with code 2: auth failed',
            agentExitCode: 2,
            firstAttemptAnalyzeClean: false,
            finalAnalyzeClean: false,
            blueprintCompileClean: false,
            libPeeks: 0,
            repoDocPeeks: 0,
            behavioralPass: false,
            idiomScore: null,
            idiom: null,
            turns: 0,
            wallTimeMs: 120,
            contractIntact: false,
          ),
        ];

        final md = formatTelemetryMarkdown(runs);
        expect(md, contains('HARNESS_ERROR'));
        expect(md, contains('| N/A |'));
        expect(md, isNot(contains('| 0% |')));

        final parsed =
            jsonDecode(formatTelemetryJson(runs)) as Map<String, Object?>;
        final summary =
            (parsed['summary'] as Map<String, Object?>)['baseline']
                as Map<String, Object?>;
        expect(summary['harness_errors'], equals(1));
        expect(summary['graded_count'], equals(0));
        expect(summary['avg_idiom_score'], isNull);
      },
    );

    test(
      'stagePublishedPackage includes only published files and hides skills in baseline',
      () async {
        final baselinePkg = await stagePublishedPackage(
          packageRoot: packageRoot,
          includeSkills: false,
        );
        addTearDown(() async {
          if (baselinePkg.existsSync()) {
            await baselinePkg.delete(recursive: true);
          }
        });

        expect(
          File(p.join(baselinePkg.path, 'pubspec.yaml')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(baselinePkg.path, 'README.md')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(baselinePkg.path, 'CHANGELOG.md')).existsSync(),
          isTrue,
        );
        expect(File(p.join(baselinePkg.path, 'LICENSE')).existsSync(), isTrue);
        expect(
          File(
            p.join(baselinePkg.path, 'lib', 'hierarchical_state_machine.dart'),
          ).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(baselinePkg.path, 'skills')).existsSync(),
          isFalse,
        );
        for (final excluded in const [
          'docs',
          'test',
          'example',
          'tool',
          '.agents',
          '.config',
        ]) {
          expect(
            Directory(p.join(baselinePkg.path, excluded)).existsSync(),
            isFalse,
            reason: 'Expected $excluded to be omitted from staged snapshot',
          );
        }

        final skillPkg = await stagePublishedPackage(
          packageRoot: packageRoot,
          includeSkills: true,
        );
        addTearDown(() async {
          if (skillPkg.existsSync()) {
            await skillPkg.delete(recursive: true);
          }
        });
        expect(
          File(
            p.join(
              skillPkg.path,
              'skills',
              'hierarchical-state-machine-statecharts',
              'SKILL.md',
            ),
          ).existsSync(),
          isTrue,
        );
        expect(Directory(p.join(skillPkg.path, 'docs')).existsSync(), isFalse);
      },
    );

    test(
      'createEvalSandbox isolates baseline vs with-skill and runs git init',
      () async {
        final baselinePkg = await stagePublishedPackage(
          packageRoot: packageRoot,
          includeSkills: false,
        );
        addTearDown(() async {
          if (baselinePkg.existsSync()) {
            await baselinePkg.delete(recursive: true);
          }
        });

        final baselineDir = await createEvalSandbox(
          packageRoot: packageRoot,
          dependencyPath: baselinePkg.path,
          caseId: '05_submachine_ports',
          installSkill: false,
        );
        addTearDown(() async {
          if (baselineDir.existsSync()) {
            await baselineDir.delete(recursive: true);
          }
        });

        expect(
          Directory(p.join(baselineDir.path, '.git')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(baselineDir.path, '.agents', 'skills')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(baselineDir.path, 'pubspec.yaml')).readAsStringSync(),
          contains(baselinePkg.path.replaceAll(r'\', '/')),
        );

        final skillPkg = await stagePublishedPackage(
          packageRoot: packageRoot,
          includeSkills: true,
        );
        addTearDown(() async {
          if (skillPkg.existsSync()) {
            await skillPkg.delete(recursive: true);
          }
        });

        final skillDir = await createEvalSandbox(
          packageRoot: packageRoot,
          dependencyPath: skillPkg.path,
          caseId: '05_submachine_ports',
          installSkill: true,
        );
        addTearDown(() async {
          if (skillDir.existsSync()) {
            await skillDir.delete(recursive: true);
          }
        });

        expect(Directory(p.join(skillDir.path, '.git')).existsSync(), isTrue);
        expect(
          File(
            p.join(
              skillDir.path,
              '.agents',
              'skills',
              'hierarchical-state-machine-statecharts',
              'SKILL.md',
            ),
          ).existsSync(),
          isTrue,
        );
        expect(
          File(
            p.join(
              skillDir.path,
              '.gemini',
              'skills',
              'hierarchical-state-machine-statecharts',
              'SKILL.md',
            ),
          ).existsSync(),
          isTrue,
        );
      },
    );

    test(
      'run_evals fails loudly with HARNESS_ERROR and saves logs when agent exits non-zero',
      () async {
        final outDir = await Directory.systemTemp.createTemp(
          'hsm_eval_err_out_',
        );
        addTearDown(() async {
          if (outDir.existsSync()) {
            await outDir.delete(recursive: true);
          }
        });

        final proc = await Process.run('dart', [
          'run',
          'tool/skill_eval/run_evals.dart',
          '--mode=baseline',
          '--case=05_submachine_ports',
          '--agent-cmd=echo simulated-boom >&2; exit 2',
          '--out-dir=${outDir.path}',
        ], workingDirectory: packageRoot);

        expect(proc.exitCode, equals(1));
        expect('${proc.stderr}', contains('HARNESS_ERROR'));
        expect('${proc.stderr}', contains('exitCode=2'));
        expect('${proc.stderr}', contains('simulated-boom'));

        final runDirs = outDir.listSync().whereType<Directory>().toList();
        expect(runDirs, hasLength(1));
        final caseArtifacts = Directory(
          p.join(runDirs.single.path, '05_submachine_ports_baseline'),
        );
        expect(
          File(p.join(caseArtifacts.path, 'stdout.ndjson')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(caseArtifacts.path, 'stderr.log')).readAsStringSync(),
          contains('simulated-boom'),
        );
        expect(
          File(p.join(runDirs.single.path, 'report.md')).readAsStringSync(),
          contains('HARNESS_ERROR'),
        );
      },
    );
  });
}
