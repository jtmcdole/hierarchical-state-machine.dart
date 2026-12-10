import 'dart:io';
import 'package:path/path.dart' as p;

Future<void> main() async {
  final current = Directory.current;

  if (await _run(['run', 'coverage:test_with_coverage']) != 0) return;

  if (await _run([
        'run',
        'coverage:format_coverage',
        '--lcov',
        '--in=coverage',
        '--check-ignore',
        '--out=coverage/lcov.info',
        '--report-on=lib',
      ]) !=
      0) {
    return;
  }

  final coverageFiles = [
    for (final file in current.listSync(recursive: true))
      if (file is File &&
          p.basename(file.path) == 'lcov.info' &&
          p.basename(file.parent.path) == 'coverage')
        p.relative(file.path),
  ];

  if (await _run([
        'run',
        'lcov_format',
        '-f',
        'html',
        '-o',
        'coverage',
        ...coverageFiles,
      ]) !=
      0) {
    return;
  }

  await _run([
    'run',
    'lcov_format',
    '-f',
    'stats',
    '-o',
    'coverage',
    ...coverageFiles,
  ]);
}

Future<int> _run(List<String> args) async {
  final process = await Process.start(Platform.resolvedExecutable, args);
  final (_, _, code) = await (
    stdout.addStream(process.stdout),
    stderr.addStream(process.stderr),
    process.exitCode,
  ).wait;
  if (code != 0) {
    exitCode = code;
  }
  return code;
}
