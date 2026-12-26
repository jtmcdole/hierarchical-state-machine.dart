import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';

enum AppState {
  root,
  idle,
  session,
  cachedInit,
  fullInit,
  ready,
  pipeline,
  buildRegion,
  compileDefault,
  compileFast,
  testRegion,
  testDefault,
  testFast,
  telemetryRegion,
  telemetryActive,
  deployed,
  error,
}

enum AppEvent {
  warmStart,
  coldStart,
  runPipeline,
  buildDone,
  testsDone,
  abort,
  reset,
}

enum EntryPort { warm, cold, fast }

enum ExitPort { success, abort }

Future<void> main() async {
  var hasWarmCache = false;
  var releaseApproved = false;

  final blueprint =
      PortMachineBlueprint<AppState, AppEvent, EntryPort, ExitPort>(
        name: 'DeploymentWorkflow',
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {
                .warmStart: .to(target: .session, entry: .warm),
                .coldStart: .to(target: .session, entry: .cold),
                .runPipeline: .to(target: .pipeline, entry: .fast),
              },
            ),
            .composite(
              id: .session,
              initial: .fullInit,
              entry: () => print('  enter session'),
              exit: () => print('  exit session'),
              entryPoints: {
                // Single entry branch straight into ready.
                .warm: .to(
                  target: .ready,
                  action: (_, _) => print('  action: warm resume'),
                ),
                // Static guard lookahead: chooses cachedInit or fullInit before
                // leaving idle.
                .cold: .any([
                  .to(target: .cachedInit, guard: (_, _) => hasWarmCache),
                  .to(target: .fullInit),
                ]),
              },
              exitPoints: {
                .success: .to(target: .pipeline, entry: .fast),
                .abort: .to(
                  target: .error,
                  action: (_, _) => print('  action: session aborted'),
                ),
              },
              children: [
                .composite(
                  id: .cachedInit,
                  on: {.runPipeline: .to(target: .ready)},
                ),
                .composite(
                  id: .fullInit,
                  on: {.warmStart: .to(target: .ready)},
                ),
                .composite(
                  id: .ready,
                  on: {
                    .runPipeline: .to(exit: .success),
                    .abort: .to(exit: .abort),
                  },
                ),
              ],
            ),
            .parallel(
              id: .pipeline,
              entry: () => print('  enter pipeline'),
              exit: () => print('  exit pipeline'),
              entryPoints: {
                // Concurrent fan-out into buildRegion and testRegion while
                // telemetryRegion takes its default initial state.
                .fast: .any([
                  .to(target: .compileFast),
                  .to(target: .testFast),
                ]),
              },
              exitPoints: {
                // Two incoming branches (buildRegion + testRegion) synchronize
                // before exiting pipeline; outgoing guard gates final release.
                .success: .to(
                  target: .deployed,
                  guard: (_, _) => releaseApproved,
                  action: (_, _) => print('  action: promote release'),
                ),
                // Single incoming branch preemptively exits all regions at once.
                .abort: .to(
                  target: .error,
                  action: (_, _) => print('  action: pipeline aborted'),
                ),
              },
              children: [
                .composite(
                  id: .buildRegion,
                  initial: .compileDefault,
                  children: [
                    .composite(id: .compileDefault),
                    .composite(
                      id: .compileFast,
                      on: {
                        .buildDone: .to(exit: .success),
                        .abort: .to(exit: .abort),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: .testRegion,
                  initial: .testDefault,
                  children: [
                    .composite(id: .testDefault),
                    .composite(
                      id: .testFast,
                      on: {.testsDone: .to(exit: .success)},
                    ),
                  ],
                ),
                .composite(
                  id: .telemetryRegion,
                  initial: .telemetryActive,
                  children: [.composite(id: .telemetryActive)],
                ),
              ],
            ),
            .composite(
              id: .deployed,
              on: {.reset: .to(target: .idle)},
            ),
            .composite(
              id: .error,
              on: {.reset: .to(target: .idle)},
            ),
          ],
        ),
      );

  final (machine, errors) = blueprint.compile();
  if (errors.isNotEmpty) {
    print('Compilation errors: $errors');
    return;
  }

  print('Compiled ${machine!.name} with EntryPoint and ExitPoint ports');
  machine.start();

  print('1. Warm start into session::entry(warm)');
  await machine.handle(.warmStart);
  print('   ready active: ${machine.getState(.ready)!.isActive}');

  print('2. Chain session::exit(success) -> pipeline::entry(fast)');
  await machine.handle(.runPipeline);
  print(
    '   pipeline active: compileFast=${machine.getState(.compileFast)!.isActive}, '
    'testFast=${machine.getState(.testFast)!.isActive}, '
    'telemetry=${machine.getState(.telemetryActive)!.isActive}',
  );

  print('3. Synchronize buildDone + testsDone through pipeline::exit(success)');
  await machine.handle(.buildDone);
  print(
    '   after buildDone, pipeline still active: ${machine.getState(.pipeline)!.isActive}',
  );

  final blocked = await machine.handle(.testsDone);
  print('   testsDone while releaseApproved=false handled: $blocked');

  releaseApproved = true;
  await machine.handle(.testsDone);
  print('   deployed active: ${machine.getState(.deployed)!.isActive}');

  print('4. Reset and cold start with hasWarmCache=true');
  hasWarmCache = true;
  await machine.handle(.reset);
  await machine.handle(.coldStart);
  print('   cachedInit active: ${machine.getState(.cachedInit)!.isActive}');

  final plantUml = blueprint.toPlantUml();
  print(
    '5. PlantUML includes border stereotypes: '
    'entryPoint=${plantUml.contains('<<entryPoint>>')}, '
    'exitPoint=${plantUml.contains('<<exitPoint>>')}',
  );
}
