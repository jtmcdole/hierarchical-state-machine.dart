---
name: hierarchical-state-machine-statecharts
description: >-
  Models, builds, and tests UML 2.5.1 and PSSM v1.0 hierarchical state machines
  in Dart using package:hierarchical_state_machine v4.0. Use when designing
  statecharts, replacing boolean flags or flat enum switches, writing
  MachineBlueprint or PortMachineBlueprint trees with Dart dot-shorthands,
  configuring composite or parallel states, choosing pseudostates (choice,
  junction, fork, join, history, entryPoint, exitPoint, finish, terminate),
  handling defer queues, relative after timers, cancelable doActivity tasks, or
  debugging PSSM transition order.
---

# Hierarchical State Machine (Dart v4.0)

Use `package:hierarchical_state_machine` (`^4.0.0`, Dart 3.10+ dot-shorthands)
to model complex lifecycles as immutable `MachineBlueprint` (or
`PortMachineBlueprint`) trees compiled into PSSM-compliant `Machine` instances.
Everything below is exported from one canonical import (`lib/src/` is private
and not imported directly):

```text
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
```

## Guidelines

Replace tangled boolean flags (`isLoading && !isPaused && hasToken`) and flat
`enum` switches with state hierarchy, declarative timers, and orthogonal
regions:

- Group states that share cleanup, timeouts, or failure handling under a parent
  `.composite(...)` state. Lift shared handlers (`disconnect`, `abort`,
  `authFailed`) onto the parent once instead of repeating them on every child.
- Split independent concurrent concerns (such as audio vs. video, or Caps Lock
  vs. Num Lock) into `.parallel(...)` orthogonal regions instead of multiplying
  cross-product states (`connectedFocused`, `connectedBlurred`, ...).
- Use declarative `after:` timers (`[.to(duration:, ...)]`) instead of manual
  `dart:async` `Timer` fields. The runtime starts `after:` timers after
  `entry:` and cancels them synchronously before `exit:`.
- Use `defer: {...}` to queue events arriving during transient states (such as
  handshakes) instead of buffering them manually. Deferred events replay in
  FIFO order ahead of queued events when the deferring state exits.
- Keep `guard:` callbacks pure and side-effect-free. Guards run during Phase 1
  static lookahead and orthogonal conflict resolution before any state exits.
  Never mutate domain state, increment counters, or trigger I/O inside a guard.
- Bind long-running async work to state lifetime with `doActivity:`
  (`Future<void> Function(CancellationToken token)`). Check `token.isCancelled`,
  race `token.cancelled`, or register `token.whenCancelled(...)`.
- Encapsulate reusable composite or parallel submachines behind typed
  `entryPoints:` and `exitPoints:` on `PortMachineBlueprint<S, E, Ent, Ext>`.
  Pass `Never` for an unused port enum type instead of coupling outer edges to
  internal child IDs.
- Check every blueprint in unit tests by calling `blueprint.compile()` and
  asserting `errors.isEmpty` and `machine != null`.

## Blueprint API and callback arity cheat-sheet

`MachineBlueprint<S, E>` and `BasicBlueprint<S, E>` are typedef aliases for
`PortMachineBlueprint<S, E, Enum, Enum>` and
`PortBasicBlueprint<S, E, Enum, Enum>`. Use `PortMachineBlueprint<S, E, Ent, Ext>`
when you want dot-shorthand port names (`.warm`, `.abort`) and compile-time
port checks.

```text
// Core enums & primary non-port typedefs (no TransitionKind.internal; omit target/entry/exit on .to())
enum TransitionKind { external, local }   // default: .local
enum HistoryType { none, shallow, deep }  // default: .none
typedef MachineBlueprint<S, E>    = PortMachineBlueprint<S, E, Enum, Enum>;
typedef BasicBlueprint<S, E>      = PortBasicBlueprint<S, E, Enum, Enum>;
typedef TransitionBlueprint<S, E> = PortTransitionBlueprint<S, E, Enum, Enum>;

// Root blueprints (`compile` returns `(Machine<S, E>?, List<ValidationError>)`)
const MachineBlueprint<S, E>({String? name, required BasicBlueprint<S, E> root})
const PortMachineBlueprint<S, E, Ent extends Enum, Ext extends Enum>({String? name, required PortBasicBlueprint<S, E, Ent, Ext> root})
(Machine<S, E>?, List<ValidationError>) compile({void Function()? onTerminated, MachineObserver<S, E>? observer})

// State factories (dot-shorthands inside `root:` and `children:`)
.composite({
  required S id, S? initial, void Function()? initialAction,
  List<PortBasicBlueprint<S, E, Ent, Ext>> children = const [],
  Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer = const {},
  List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after,
  void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit,
  PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault, PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault,
  Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints = const {},
  Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints = const {},
})
.parallel({
  required S id, List<PortBasicBlueprint<S, E, Ent, Ext>> children = const [],
  Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer = const {},
  List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after,
  void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit,
  Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints = const {},
  Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints = const {},
})
.choice({required S id, required PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions = const []})
.junction({required S id, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions = const [], PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition})
.fork({required S id, required List<PortForkTransitionBlueprint<S, E, Ent>> transitions})
.join({required S id, List<PortCompletionBlueprint<S, Ent, Ext>> transitions = const [], PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition})
.finish({required S id})  |  .terminate({required S id})

// Transition factories (dot-shorthands inside each slot)
// `on:`, `.choice`/`.junction` `transitions:`
.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind kind = .local, HistoryType history = .none})
.any(List<PortTransitionBlueprint<S, E, Ent, Ext>> targets)
// `.choice`/`.junction` `defaultTransition:` (no guard)
.to({S? target, Ent? entry, Ext? exit, S? owner, void Function(E?, Object?)? action, TransitionKind kind = .local, HistoryType history = .none})
// `after:`
.to({required Duration duration, S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind = .local, HistoryType history = .none})
// `completion:` & `.join` `transitions:` (`.join` `defaultTransition:` omits `guard`)
.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind = .local, HistoryType history = .none})
// `entryPoints:` & `exitPoints:` (`kind:` defaults to null: local on entry, external on exit)
.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind? kind, HistoryType history = .none})
.any(List<PortBorderTransitionBlueprint<S, E, Ent, Ext>> branches)  |  .defaultEntry()
// `.fork` `transitions:` & history defaults
.to({required S target, Ent? entry, void Function(E?, Object?)? action, HistoryType history = .none}) // fork
.to({required S target, Ent? entry, void Function()? action}) // shallowHistoryDefault / deepHistoryDefault
```

### Callback arity rule

Match every callback parameter list to its slot:

- **2-arg `(E? event, Object? data)`**: `on:` guards and actions, `.choice` and
  `.junction` guards and actions, `entryPoints:` and `exitPoints:` guards and
  actions, and `.fork` actions.
- **0-arg `()`**: `entry:`, `exit:`, `initialAction:`, `after:` guards and
  actions, `completion:` guards and actions, `.join` guards and actions, and
  `shallowHistoryDefault` / `deepHistoryDefault` actions.
- **1-arg `Future<void> Function(CancellationToken token)`**: `doActivity:`
  (note the parameter name is `doActivity:`, not `do:`).

### Transition kinds and pseudostate pitfalls

| Mechanism or feature | Semantics and when to use | Common pitfalls |
| --- | --- | --- |
| Internal (`target`, `entry`, `exit` all `null`) | Runs `action:` in place; preserves active `doActivity:`, `after:` timers, and `entry:` counts. No `TransitionKind.internal` exists; omit `target:`, `entry:`, and `exit:`. | Passing `target: .sameState` instead of omitting `target:` (self-transitions `S -> S` normalize to `.external` and reset the state). |
| Local (`kind: .local`, default) | Applies only on proper ancestor-descendant edges (`source != target`); keeps the enclosing ancestor active without firing its `exit:`/`entry:`. | Expecting `.local` on `S -> S` self-transitions or sibling edges (both normalize to `.external`). |
| External (`kind: .external`) | Exits and re-enters source or LCA container (`S -> S` self-transitions already normalize to `.external`). Pass explicitly on proper ancestor-descendant edges to reset timers and `doActivity:`. | Omitting `kind: .external` on a proper ancestor-descendant edge when resetting a composite container. |
| `.parallel` | Direct children run concurrently as regions; completes when every region completes. | Putting `defer:` on a direct region child instead of substates or the parallel state (`InvalidRegionError`). |
| `.choice` vs. `.junction` | `.choice` exits source first, then evaluates guards (`defaultTransition:` required). `.junction` evaluates guards statically before exit. | Expecting `exit:` side effects inside a `.junction` guard, or omitting `defaultTransition:` on `.choice`. |
| `history: .shallow` / `.deep` | Restores last direct child (`.shallow`) or recursive active leaves (`.deep`). | Using `.shallow` targeting `.parallel` (use `.deep`), or expecting history to survive `.finish` or `stop()`. |
| `.fork` / `.join` | `.fork` splits to 2+ distinct regions. `.join` merges unguarded `completion:` edges from distinct regions. | Targeting `.join` from `on:`/`after:`/`initial:` instead of `completion:` (`JoinValidationError`). |
| `.finish` vs. `.terminate` | `.finish` completes only its enclosing region and fires `completion:`. `.terminate` halts the machine permanently without `exit:`. | Calling `machine.start()` after termination (machines are one-shot; compile a fresh `Machine`). |
| `entryPoints:` / `exitPoints:` | Encapsulated border ports with static guard lookahead. Parallel `exitPoints:` synchronize across multiple arriving regions. | Declaring ports on a leaf state, wiring >1 incoming edge to a non-orthogonal composite `ExitPoint` (`BorderPointValidationError`), or setting `kind: .external` on an `EntryPoint`. |

## `Machine<S, E>` runtime, inspection, and testing API

Use these exact members when driving or asserting against a compiled machine
(there is no `isIn()`, `.active`, `isStarted`, or `isTerminated` on `Machine`):

```text
// Machine<S, E>
bool start()                                     // Synchronous; returns false if already started/stopped.
Future<bool> handle(E event, [Object? data])     // Queues event; resolves true if handled or deferred.
bool stop()                                      // Synchronous permanent teardown; runs exit bottom-up.
HsmState<S, E>? getState(S id)                   // Query state handle; check `machine.getState(.x)!.isActive`.
bool get isRunning                               // True between start() and stop()/termination.
bool get isHandlingEvent                         // True while an RTC step is executing.
Future<void> get settled                         // Completes when event and completion queues are empty.
Stream<Machine<S, E>> get onSettled              // Broadcast stream emitting each time queues empty.
String get stateString                           // Readable active-state path summary for logs/debugging.
HsmState<S, E> get root
Serializer<S, E> get serializer

// HsmState<S, E>
S get id;  bool get isActive;  HsmState<S, E>? get parent;  List<HsmState<S, E>> get path;
StateType get type;  String? get debugLabel;  Enum? get port;

// MachineObserver<S, E> (pass to compile(observer: ...); all methods have empty defaults)
// Lifecycle:   onMachineStarting, onMachineStarted, onMachineStopped, onMachineTerminated
// Events:      onEventQueued, onEventHandling, onEventHandled, onEventUnhandled,
//              onEventDeferred, onEventError, onAsyncError
// States:      onStateEnter, onStateExit
// Transitions: onTransition(source, target, event, data, kind),
//              onInternalTransition(state, event, data),
//              onTransitionConflict(parallelState, suppressedSource, event, data)
```

Drive relative `after:` timers deterministically in tests with `package:fake_async`
(`fakeAsync((async) { ... async.elapse(...); })`).

## `CancellationToken` and `doActivity:` lifecycle contract

```text
final class CancellationToken {
  bool get isCancelled;                            // Poll before and after each await checkpoint.
  Future<void> get cancelled;                      // Completes on cancellation (already completed if cancelled).
  void whenCancelled(void Function() callback);    // Runs synchronously on cancel (immediately if already cancelled).
}
```

Two runtime guarantees hold for every `doActivity:`:

1. `whenCancelled` callbacks run **synchronously** during state exit right
   **before** `exit:` runs (and during `machine.stop()` / `.terminate`). They
   **never** fire when `doActivity:` completes normally.
2. Once `token.isCancelled` becomes `true`, any subsequent return or error from
   that `doActivity:` is ignored and **never** triggers `completion:` on the
   exited state.

## PSSM execution order and lifecycle discipline

1. Dispatch from deepest active leaf outward. On `.parallel`, Phase 1 scans all
   active regions in declaration order for deferrals and conflicts (notifying
   `onTransitionConflict` on suppression) before Phase 2 mutates state.
2. Evaluate `guard:` and static lookahead (`Junction`, `EntryPoint`,
   `ExitPoint`) before exiting any state. Check `defer:` before bubbling up.
3. Cancel `after:` timers and synchronously cancel `doActivity:` via
   `CancellationToken` on each exiting state.
4. Run `exit:` bottom-up to the precomputed LCA, then run transition `action:`.
   Next run `entry:` top-down (starting `doActivity:` and `after:` timers),
   then enter `initial:`, restore history, or run `.choice` guards.
5. Drain `completion:` transitions to fixpoint, then release deferred events in
   FIFO order ahead of queued events.
6. Construct and cache blueprints once; compile fresh one-shot `Machine`
   instances as needed and always call `machine.stop()` on dispose.

## Examples

### Hierarchy, `defer:`, `after:`, `.choice`, `doActivity:`, transition kinds, and runtime checks

```dart
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

/// States for the offline sync workflow.
enum SyncState { root, disconnected, connected, auth, checkToken, ready, upload }

/// Events for the offline sync workflow.
enum SyncEvent { connect, authOk, upload, heartbeat, reset, disconnect }

/// Builds a sync statechart with parental recovery, FIFO deferral, timers,
/// `.choice`, internal vs. external transitions, and cancelable `doActivity:`.
MachineBlueprint<SyncState, SyncEvent> buildSyncBlueprint({
  required bool Function() isTokenValid,
  required Future<void> Function(CancellationToken token) runUpload,
  required void Function() onHeartbeat,
}) => MachineBlueprint<SyncState, SyncEvent>(
  name: 'OfflineSync',
  root: .composite(
    id: .root,
    initial: .disconnected,
    children: [
      .composite(id: .disconnected, on: {.connect: .to(target: .connected)}),
      .composite(
        id: .connected,
        initial: .auth,
        on: {
          .disconnect: .to(target: .disconnected),
          .heartbeat: .to(action: (_, _) => onHeartbeat()),
          .reset: .to(target: .connected, kind: .external),
        },
        children: [
          .composite(
            id: .auth,
            defer: {.upload},
            after: [
              .to(duration: const Duration(seconds: 10), target: .disconnected),
            ],
            on: {.authOk: .to(target: .checkToken)},
          ),
          .choice(
            id: .checkToken,
            transitions: [
              .to(target: .ready, guard: (_, _) => isTokenValid()),
            ],
            defaultTransition: .to(target: .disconnected),
          ),
          .composite(id: .ready, on: {.upload: .to(target: .upload)}),
          .composite(
            id: .upload,
            doActivity: runUpload,
            completion: [.to(target: .ready)],
          ),
        ],
      ),
    ],
  ),
);

Future<void> main() async {
  var heartbeats = 0;
  final blueprint = buildSyncBlueprint(
    isTokenValid: () => true,
    runUpload: (token) async {
      token.whenCancelled(() {});
      if (token.isCancelled) return;
    },
    onHeartbeat: () => heartbeats++,
  );
  final (machine, errors) = blueprint.compile();
  if (errors.isNotEmpty || machine == null) {
    throw StateError('Blueprint validation failed: $errors');
  }
  machine.start();
  await machine.handle(.connect);
  await machine.handle(.authOk);
  await machine.handle(.heartbeat);
  await machine.settled;
  if (!machine.getState(.ready)!.isActive || heartbeats != 1) {
    throw StateError('Unexpected state: ${machine.stateString}');
  }
  machine.stop();
}
```

### Composite & parallel `PortMachineBlueprint` border ports and `.deep` history

```dart
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

/// States for the workflow combining composite ports and parallel regions.
enum JobState {
  root, idle, auth, checkCache, login, paused, pipeline,
  buildRegion, compile, buildDone, testRegion, unitTests, testDone,
  deployed, failed,
}

/// Events driving the workflow.
enum JobEvent {
  start, expressStart, loginOk, loginFail, pause, resume, buildOk, testOk, abort,
}

/// Typed EntryPoint and ExitPoint ports.
enum JobEntry { express, fast }
enum JobExit { authed, denied, abort }

/// Builds a workflow with composite `entryPoints`/`exitPoints` (with guards
/// and actions), `.parallel` `.finish` completion, and `.deep` history.
PortMachineBlueprint<JobState, JobEvent, JobEntry, JobExit>
buildWorkflowBlueprint({
  required bool Function() hasSession,
  required void Function() onExpressAuth,
  required void Function() onDenied,
}) => PortMachineBlueprint<JobState, JobEvent, JobEntry, JobExit>(
  name: 'Workflow',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        on: {
          .start: .to(target: .auth),
          .expressStart: .to(target: .auth, entry: .express),
        },
      ),
      .composite(
        id: .auth,
        initial: .checkCache,
        entryPoints: {
          .express: .to(
            target: .login,
            guard: (_, _) => hasSession(),
            action: (_, _) => onExpressAuth(),
          ),
        },
        exitPoints: {
          .authed: .to(target: .pipeline, entry: .fast),
          .denied: .to(target: .failed, action: (_, _) => onDenied()),
        },
        children: [
          .composite(id: .checkCache, on: {.loginOk: .to(target: .login)}),
          .composite(
            id: .login,
            on: {.loginOk: .to(exit: .authed), .loginFail: .to(exit: .denied)},
          ),
        ],
      ),
      .parallel(
        id: .pipeline,
        entryPoints: {
          .fast: .any([.to(target: .compile), .to(target: .unitTests)]),
        },
        exitPoints: {.abort: .to(target: .failed)},
        on: {.pause: .to(target: .paused)},
        completion: [.to(target: .deployed)],
        children: [
          .composite(
            id: .buildRegion,
            initial: .compile,
            children: [
              .composite(
                id: .compile,
                on: {.buildOk: .to(target: .buildDone), .abort: .to(exit: .abort)},
              ),
              .finish(id: .buildDone),
            ],
          ),
          .composite(
            id: .testRegion,
            initial: .unitTests,
            children: [
              .composite(id: .unitTests, on: {.testOk: .to(target: .testDone)}),
              .finish(id: .testDone),
            ],
          ),
        ],
      ),
      .composite(id: .paused, on: {.resume: .to(target: .pipeline, history: .deep)}),
      .composite(id: .deployed),
      .composite(id: .failed),
    ],
  ),
);

Future<void> main() async {
  var expressRuns = 0;
  final bp = buildWorkflowBlueprint(
    hasSession: () => true,
    onExpressAuth: () => expressRuns++,
    onDenied: () {},
  );
  final (machine, errors) = bp.compile();
  if (errors.isNotEmpty || machine == null) {
    throw StateError('Blueprint validation failed: $errors');
  }
  machine.start();
  await machine.handle(.expressStart);
  await machine.handle(.loginOk);
  await machine.handle(.pause);
  await machine.handle(.resume);
  await machine.handle(.buildOk);
  await machine.handle(.testOk);
  await machine.settled;
  if (!machine.getState(.deployed)!.isActive || expressRuns != 1) {
    throw StateError('Unexpected state: ${machine.stateString}');
  }
  machine.stop();
}
```
