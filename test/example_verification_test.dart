import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

void main() {
  group('Example Verification', () {
    test('main.dart compiles and runs', () async {
      final result = await Process.run('dart', ['run', 'example/main.dart']);

      expect(
        result.exitCode,
        0,
        reason:
            'Example should run successfully\n'
            'STDOUT: ${result.stdout}\n'
            'STDERR: ${result.stderr}',
      );
      expect(
        LineSplitter.split(result.stdout as String),
        containsAllInOrder([
          'Machine compiled successfully: GameMachine',
          'Active states: State(root)/State(loading)',
          'Handling gameLoaded with isLoggedIn: true...',
          'Active states: State(root)/ParallelState(gameplay)/(State(movement)/State(idle),State(combat)/State(peaceful))',
          'Handling move...',
          'Active states: State(root)/ParallelState(gameplay)/(State(movement)/State(walking),State(combat)/State(peaceful))',
          'Handling attack...',
          'Active states: State(root)/ParallelState(gameplay)/(State(movement)/State(walking),State(combat)/State(fighting))',
          'Handling stop...',
          'Active states: State(root)/ParallelState(gameplay)/(State(movement)/State(idle),State(combat)/State(fighting))',
          'Handling flee...',
          'Active states: State(root)/ParallelState(gameplay)/(State(movement)/State(idle),State(combat)/State(peaceful))',
          'Alt-F4',
          'Active states: State(root)',
        ]),
      );
    });

    test('keyboard.dart compiles and runs', () async {
      final result = await Process.run('dart', [
        'run',
        'example/keyboard.dart',
      ], stdoutEncoding: utf8);

      expect(
        result.exitCode,
        0,
        reason:
            'Example should run successfully\n'
            'STDOUT: ${result.stdout}\n'
            'STDERR: ${result.stderr}',
      );

      expect(
        LineSplitter.split(result.stdout as String),
        containsAllInOrder([
          'Simulating typing...',
          'Toggling CAPS_LOCK...',
          'Toggling NUM_LOCK...',
          'Final Output: abcABC123ABCABC↙↓↘',
        ]),
      );
    });

    test('copy_with.dart compiles and runs', () async {
      final result = await Process.run('dart', [
        'run',
        'example/copy_with.dart',
      ], stdoutEncoding: utf8);

      expect(
        result.exitCode,
        0,
        reason:
            'Example should run successfully\n'
            'STDOUT: ${result.stdout}\n'
            'STDERR: ${result.stderr}',
      );

      expect(
        LineSplitter.split(result.stdout as String),
        containsAllInOrder([
          '--- starting staging cicd ---',
          'checkout',
          'build',
          'test',
          'deploy to staging',
          'terminate',
          '--- starting prod cicd ---',
          'checkout',
          'build',
          'test',
          'deploy to staging',
          'approval',
          'promote to prod',
          'terminate',
        ]),
      );
    });

    test('border_points.dart compiles and runs', () async {
      final result = await Process.run('dart', [
        'run',
        'example/border_points.dart',
      ], stdoutEncoding: utf8);

      expect(
        result.exitCode,
        0,
        reason:
            'Example should run successfully\n'
            'STDOUT: ${result.stdout}\n'
            'STDERR: ${result.stderr}',
      );

      expect(
        LineSplitter.split(result.stdout as String),
        containsAllInOrder([
          'Compiled DeploymentWorkflow with EntryPoint and ExitPoint ports',
          '1. Warm start into session::entry(warm)',
          '  enter session',
          '  action: warm resume',
          '   ready active: true',
          '2. Chain session::exit(success) -> pipeline::entry(fast)',
          '  exit session',
          '  enter pipeline',
          '   pipeline active: compileFast=true, testFast=true, telemetry=true',
          '3. Synchronize buildDone + testsDone through pipeline::exit(success)',
          '   after buildDone, pipeline still active: true',
          '   testsDone while releaseApproved=false handled: false',
          '  exit pipeline',
          '  action: promote release',
          '   deployed active: true',
          '4. Reset and cold start with hasWarmCache=true',
          '  enter session',
          '   cachedInit active: true',
          '5. PlantUML includes border stereotypes: entryPoint=true, exitPoint=true',
        ]),
      );
    });
  });
}
