# Advanced states

Once you know composite states and transitions, you can model concurrent behaviors, ongoing activities, relative timers, pause-and-resume history, and static or dynamic branching. This guide covers parallel states, completion transitions, `doActivity`, `after` time events, history, pseudostates, and event deferral.

## Parallel states (orthogonal regions)

Use a `ParallelBlueprint` (`.parallel(...)`) when independent subsystems run side by side, such as a media player and its connection indicator. It activates all direct children at once, and each child is an independent region.

Think of a keyboard where Caps Lock and Num Lock change independently. Without parallel states, you would need four combined states (`lower_num`, `upper_num`, `lower_arrows`, `upper_arrows`). With a parallel state, you model two regions with two states each.

```mermaid
stateDiagram-v2
    state keyboard {
        state main_keypad {
            [*] --> main_default
            main_default --> caps_locked : CAPS_LOCK
            caps_locked --> main_default : CAPS_LOCK
        }
        --
        state numeric_keypad {
            [*] --> numbers
            numbers --> arrows : NUM_LOCK
            arrows --> numbers : NUM_LOCK
        }
    }
```

Key rules for parallel states:

- Every direct child of a `ParallelBlueprint` must be a `CompositeBlueprint` or nested `ParallelBlueprint` (otherwise `compile()` reports `InvalidRegionError`).
- Direct transitions between sibling orthogonal regions are rejected at compile time with `TransitionError`.
- All regions enter in declaration order when the parallel state enters, and exit in declaration order when an external transition leaves the parallel state.
- Orthogonal dispatch runs in two phases. Phase 1 evaluates guards and static junction chains across all active regions before any state exits, so cross-region guards observe the pre-step configuration.
- If any active region defers an event, deferral wins across the parallel state (matching PSSM `Deferred 004-A/B`), even if a sibling region could handle the event.
- If multiple regions select transitions for the same event, independent intra-region transitions run in declaration order. When an earlier region selects an escaping transition, declaration order resolves the conflict and later conflicting regions do not run.
- `ParallelBlueprint` also accepts `defer`, evaluated when no active region handles or defers the event.
- `machine.stateString` formats active parallel regions in parentheses, such as `ParallelState(keyboard)/(State(main_keypad)/State(main_default),State(numeric_keypad)/State(numbers))`.

See [example/keyboard.dart](../example/keyboard.dart) for the full Caps Lock and Num Lock implementation.

## Final states and completion transitions

Use final states and `completion` transitions when a workflow should advance as soon as its sub-steps finish. Common examples include shipping an order after payment and inventory finish, or exiting an onboarding wizard after the last step.

A `FinalBlueprint` (`.finish(id: ...)`) marks a region or composite state as finished. Once active, a final state ignores external events. When a composite state enters a direct `FinalBlueprint` child, it evaluates its `completion` list (`CompletionBlueprint`). A parallel state waits until every region reaches a final state before evaluating its `completion` list.

```mermaid
stateDiagram-v2
    state checkout {
        state payment {
            [*] --> charging
            charging --> payment_done : paid
            payment_done --> [*]
        }
        --
        state inventory {
            [*] --> reserving
            reserving --> stock_done : reserved
            stock_done --> [*]
        }
    }
    checkout --> shipped : completion
```

```dart
.parallel(
  id: .checkout,
  completion: [.to(target: .shipped)],
  children: [
    .composite(
      id: .payment,
      initial: .charging,
      children: [
        .composite(id: .charging, on: {.paid: .to(target: .paymentDone)}),
        .finish(id: .paymentDone),
      ],
    ),
    .composite(
      id: .inventory,
      initial: .reserving,
      children: [
        .composite(id: .reserving, on: {.reserved: .to(target: .stockDone)}),
        .finish(id: .stockDone),
      ],
    ),
  ],
)
```

Completion transitions take no event parameter because they fire automatically when work completes. You can still attach a `guard` and an `action` to each `CompletionBlueprint`.

Three completion rules keep complex hierarchies predictable:

- Simple (leaf) states with no children complete once `entry` and any `doActivity` finish. When no `completion` transition fires, the machine discards that completion event. The state stays active and does not complete its parent.
- Completion events queue and drain iteratively at the end of `start()` and each Run-to-Completion step, ahead of queued external events (PSSM completion priority).
- When the root composite or parallel state finishes without taking an outgoing completion transition, the machine halts without running `root.exit`, clears runtime state, and invokes `observer.onMachineStopped`.

## Cancelable `doActivity`

Use `doActivity` (`ActivityFunction = Future<void> Function(CancellationToken token)`) on a `CompositeBlueprint` or `ParallelBlueprint` to tie ongoing async work to a state's lifetime. Examples include an HTTP request tied to `loading`, a WebSocket or sensor stream open in `connected`, or a polling loop that stops on exit.

Dart cannot forcibly kill a running `Future`. On state exit, the machine cancels `token` and ignores late results or errors from the activity. Cooperative checks stop wasted work and free open handles. `CancellationToken` gives you three ways to respond:

- **`token.isCancelled` (synchronous):** Poll inside loops or after `await` checkpoints before starting more work or mutating state.
- **`token.cancelled` (async `Future<void>`):** Race uncancelable async calls with `await Future.any([fetchPage(client), token.cancelled])`, then check `if (token.isCancelled) return;` so the activity unblocks right away on exit.
- **`token.whenCancelled(callback)` (synchronous callback):** Register immediate cleanup for external resources (closing an `http.Client`, cancelling a `StreamSubscription`, or closing a socket) before `exit` runs.

```dart
.composite(
  id: .loading,
  doActivity: (token) async {
    final client = http.Client();
    token.whenCancelled(client.close);

    try {
      while (!token.isCancelled) {
        await Future.any([fetchPage(client), token.cancelled]);
        if (token.isCancelled) return;

        if (hasAllPages) break;
        await Future.any([
          Future<void>.delayed(const Duration(seconds: 2)),
          token.cancelled,
        ]);
      }
    } finally {
      client.close();
    }
  },
  completion: [.to(target: .ready)],
)
```

Key rules for `doActivity`:

- The activity starts right after `entry` finishes.
- A state with a `doActivity` waits for the returned `Future` to complete (and for its regions to complete, if composite or parallel) before evaluating `completion` transitions.
- Exiting the state, calling `machine.stop()`, or entering a `TerminateBlueprint` cancels `token` synchronously before `exit` runs, firing `token.whenCancelled` whenever the activity is still running or threw an error. Put cleanup for normal completion inside `try/finally`. Internal transitions (`target: null`) leave `doActivity` running.
- Uncaught errors from `doActivity` or `token.whenCancelled` callbacks route to `MachineObserver.onAsyncError` instead of crashing the zone.

## Relative time events (`after`)

Use `after` when a state should react after staying active for a fixed duration. Common uses include request or splash timeouts, retry backoff, inactivity auto-lock, or a "still loading" notice fired in place.

Attach relative timers to any `CompositeBlueprint` or `ParallelBlueprint` with `List<AfterBlueprint<S>>? after`. Each `AfterBlueprint.to` entry accepts a non-negative `Duration`, an optional `target`, and zero-argument `guard` and `action` callbacks, and works inside `const` blueprints.

```dart
.composite(
  id: .waiting,
  after: [
    .to(
      duration: const Duration(seconds: 10),
      action: () => print('Still loading...'),
    ),
    // Same duration shares one Timer; guards run in declaration order.
    .to(
      duration: const Duration(seconds: 30),
      guard: () => retriesLeft > 0,
      target: .retrying,
    ),
    const .to(duration: Duration(seconds: 30), target: .timedOut),
  ],
)
```

Key rules for `after` timers:

- Timers start after `entry` and cancel synchronously before `exit`, `machine.stop()`, or termination.
- Entries with the same `Duration` share a single `Timer` and evaluate their guards in declaration order.
- Timers use Dart's `Timer` directly, so `package:fake_async` tests run deterministically with no custom clock wiring.
- When a timer expires, it joins the FIFO event queue alongside `handle()` calls, counts toward `machine.settled`, and routes uncaught guard or action errors to `MachineObserver.onAsyncError`.
- Internal `after` transitions (`target: null`) run in place without cancelling other active timers or `doActivity`. Negative durations are rejected at compile time with `TransitionError`.

## History restoration

Use history when a user can leave a nested workflow and return where they left off. Examples include closing a help modal, leaving settings, or recovering from a brief network drop.

Composite states automatically remember their most recently active direct child, so you do not need to turn history on. Instead, the incoming transition chooses how to enter the target by setting `history` to a `HistoryType` value.

| `HistoryType` | Behavior when target was visited before | Behavior on first visit or after `FinalBlueprint` |
| --- | --- | --- |
| `HistoryType.none` | Uses the target's `initial` child (default). | Uses the target's `initial` child. |
| `HistoryType.shallow` | Restores only the target's last active direct child, then uses normal `initial` entry below it. | Uses `shallowHistoryDefault` if set, otherwise `initial`. |
| `HistoryType.deep` | Restores the full remembered chain down to the deepest previously active leaf. | Uses `deepHistoryDefault` if set, otherwise `initial`. |

Suppose a user is in `work / editor / review` and opens `help`. Look at the difference when they leave `help` back to `work`:

```mermaid
stateDiagram-v2
    state work {
        [*] --> dashboard
        state editor {
            [*] --> draft
            draft --> review : submit
        }
        dashboard --> editor : open
    }
    work --> help : openHelp
    help --> work : resumeShallow (shallow to editor/draft)
    help --> work : resumeDeep (deep to editor/review)
```

```dart
.composite(
  id: .help,
  on: {
    .resumeShallow: .to(target: .work, history: .shallow),
    .resumeDeep: .to(target: .work, history: .deep),
  },
)
```

With `HistoryType.shallow`, `work` remembers `editor`, and `editor` starts fresh at its `initial` state `draft`. With `HistoryType.deep`, `work` restores `editor` and `editor` restores `review`.

### Default history transitions

Use default history transitions when a first-time or post-completion resume needs a different target than normal entry. For example, a resume transition might jump straight to an editor or onboarding step.

Set `shallowHistoryDefault` or `deepHistoryDefault` (`HistoryDefaultBlueprint.to(target: ..., action: ...)`) on a `CompositeBlueprint` to pick that fallback target and optional action. Entering a `FinalBlueprint` clears only its immediate parent composite's history, so the next history transition into that parent runs the history default again (matching PSSM `History 001-B` and `History 002-D`).

```dart
.composite(
  id: .work,
  initial: .dashboard,
  shallowHistoryDefault: .to(target: .editor, action: () => log('first shallow')),
  deepHistoryDefault: .to(target: .review, action: () => log('first deep')),
  children: [...],
)
```

Targets for `shallowHistoryDefault` and `deepHistoryDefault` must be proper descendants of the composite state.

## Choice and Junction pseudostates

Both `ChoiceBlueprint` (`.choice(...)`) and `JunctionBlueprint` (`.junction(...)`) are transient conditional pseudostates that work inside any composite state hierarchy (not just parallel regions). The machine never stops inside either one, but they differ in when guards run:

| Aspect | `ChoiceBlueprint` (`.choice`) | `JunctionBlueprint` (`.junction`) |
| --- | --- | --- |
| Evaluation model | Dynamic ("leap, then decide") | Static ("look before you leap") |
| When outgoing guards run | After source state exits and incoming `action` runs | Before source state exits or any `action` runs |
| Sees incoming `action` side effects | Yes | No |
| When all guards return `false` | Runs required `defaultTransition`; if a matched guarded branch dead-ends on a `JunctionBlueprint` (or composite with an initial junction), later guarded branches still run, and `StateError` is thrown without falling back to `defaultTransition` only if no later guarded branch resolves (or if `defaultTransition` itself dead-ends) | Disables the whole transition (unless `defaultTransition` is set); source stays active and external events can bubble up |
| `defaultTransition` | Required | Optional (`[else]` fallback) |
| Chained routing | Commits one hop at a time | Backtracks across chained junctions and target `initial` junctions before committing |
| Best fit | Incoming action computes the value you branch on | Reusable fan-in routers shared by multiple states, guarded composite `initial` entry, all-or-nothing chained checks |

### Dynamic branching with `ChoiceBlueprint`

Use `ChoiceBlueprint` when the incoming transition's `action` computes or mutates the value you want to branch on:

```mermaid
stateDiagram-v2
    state checkAuth <<choice>>
    loading --> checkAuth : gameLoaded
    checkAuth --> gameplay : [isLoggedIn]
    checkAuth --> loginScreen : [else]
```

```dart
.choice(
  id: .checkAuth,
  defaultTransition: .to(target: .loginScreen),
  transitions: [
    .to(
      target: .gameplay,
      guard: (_, data) => (data as Map?)?['isLoggedIn'] == true,
    ),
  ],
)
```

### Static lookahead and fan-in with `JunctionBlueprint`

Think of a `JunctionBlueprint` as a reusable router shared by multiple states so you do not have to copy-paste the same guarded transitions on every source state. Use it for fan-in merges, static guard lookahead, or guarded composite initial entry:

```mermaid
flowchart LR
    draft["draft"] -->|submit| J(("validateOrder"))
    retrying["retrying"] -->|retry| J
    J -->|"[hasStock]"| approved["approved"]
    J -->|"[else]"| rejected["rejected"]
```

```dart
.junction(
  id: .validateOrder,
  transitions: [
    .to(target: .approved, guard: (_, _) => hasStock),
  ],
  defaultTransition: .to(target: .rejected),
)
```

Key rules for `JunctionBlueprint`:

- Static lookahead works across event transitions, completion transitions, `after` timers, composite `initial` targets, and region `initial` targets when entering a `ParallelBlueprint` directly or through a `ForkBlueprint`.
- `defaultTransition` is optional and runs only when every non-default guard returns `false` (UML `[else]`).
- Junction placement controls exit scope: placing a junction inside a composite lets an upward `.local` branch complete that composite without exiting it, while placing it outside exits the composite.
- Compound exits run below the LCA of the source state and final target before incoming and junction actions run.
- The compiler rejects empty junctions and pseudostate cycles at compile time.

Keep junction guards pure and cheap: if an earlier branch dead-ends, backtracking across chained junctions can re-evaluate shared downstream guards. Keep chains shallow (one or two hops), and use `TransitionBlueprint.any` or `ChoiceBlueprint` when you do not need static pre-exit lookahead or fan-in reuse.

## Fork pseudostates

Use a `ForkBlueprint` (`.fork(...)`) to enter a `ParallelBlueprint` at specific sub-states across regions instead of each region's default `initial` state. For example, deep-link into multiple active panels or restore a saved game directly into mid-combat states. It splits one incoming transition into two or more targets in distinct orthogonal regions.

```mermaid
stateDiagram-v2
    state gameplay {
        state movement {
            [*] --> idle
            idle --> walking : move
        }
        --
        state combat {
            [*] --> peaceful
            peaceful --> fighting : attack
        }
    }

    state resumeGame <<fork>>
    settingsMenu --> resumeGame : resume
    resumeGame --> walking
    resumeGame --> fighting
```

```dart
.fork(
  id: .resumeGame,
  transitions: [
    .to(target: .walking, history: .deep),
    .to(target: .fighting, history: .deep),
  ],
)
```

Each branch in `transitions` is a `ForkTransitionBlueprint`. Fork branches cannot have guards (per UML 14.2.3.7), but each branch can define an `action` and a `history` mode. Any region not targeted by the fork enters through its normal `initial` state.

A container-local `ForkBlueprint` targeting an outside `ParallelBlueprint` follows PSSM §8.5.3/§8.5.7 segment-by-segment exit order. The incoming segment exits to `LCA(source, fork)` and runs its action before the fork exits the container. By contrast, `JunctionBlueprint` collapses all exits below `LCA(source, finalTarget)` before running incoming and junction actions.

### Compile-time fork validation

The compiler checks five rules during `blueprint.compile()` and reports violations as `ForkValidationError`:

1. A fork must define at least two outgoing transitions.
2. The lowest common ancestor of all fork targets must be a `ParallelBlueprint`.
3. The fork cannot be placed inside its own target `ParallelBlueprint`.
4. The fork cannot list more targets than the parallel state has regions.
5. No two targets can belong to the same orthogonal region.

### Nested forks

To target specific states inside a nested parallel state, point one branch of an outer fork at an inner fork:

```mermaid
flowchart LR
    ForkA["ForkA"] --> ForkB["ForkB"]
    ForkA --> C1["Region C: C1"]
    ForkB --> B1["Nested Region B1"]
    ForkB --> B2["Nested Region B2"]
```

## Join pseudostates

A `JoinBlueprint` (`.join(...)`) is the mirror image of a `ForkBlueprint`. It waits for specific states in different orthogonal regions of a `ParallelBlueprint` to complete before continuing (UML §14.2.3.7 / PSSM `Join 001` through `Join 003`).

Reach for a join instead of `ParallelBlueprint.completion` when you need more than "wait for every region to hit a `FinalBlueprint`":

- **Synchronize specific named states** without adding dummy final states.
- **Synchronize a subset of regions** (for example, 2 of 3 regions finishing while the 3rd keeps running until the barrier fires and exits the parallel state).
- **Wire multiple distinct joins** out of the same parallel state for different outcome combinations (for example, `(compiled, tested) -> deploy` alongside `(compileFailed, testFailed) -> rollback`).

```mermaid
flowchart LR
    subgraph build["Parallel: build"]
        compiled["Region 1: compiled"]
        compileFailed["Region 1: compileFailed"]
        tested["Region 2: tested"]
        testFailed["Region 2: testFailed"]
    end
    compiled --> J1["Join: deployJoin"]
    tested --> J1
    J1 --> deploy["deploy"]
    compileFailed --> J2["Join: rollbackJoin"]
    testFailed --> J2
    J2 --> rollback["rollback"]
```

```dart
.parallel(
  id: .build,
  children: [
    .composite(
      id: .compile,
      initial: .compiling,
      children: [
        .composite(id: .compiling, on: {.ok: .to(target: .compiled)}),
        .composite(id: .compiled, completion: [.to(target: .sync)]),
      ],
    ),
    .composite(
      id: .test,
      initial: .testing,
      children: [
        .composite(id: .testing, on: {.pass: .to(target: .tested)}),
        .composite(id: .tested, completion: [.to(target: .sync)]),
      ],
    ),
  ],
),
.join(
  id: .sync,
  transitions: [.to(target: .deploy, guard: () => canDeploy)],
),
```

Runtime rules for joins:

- When a non-final region arrives, the machine exits that branch (including any nested composites up to the owning direct region), runs the incoming action, and records the arrival while keeping the parallel state and sibling regions active.
- When the final remaining region completes, the join statically checks its outgoing guards (including any chained `JunctionBlueprint`). If no outgoing path is enabled, the final region stays active without exiting (`Join 003`).
- When an outgoing path is enabled, the machine exits all remaining active regions and the source parallel state up to the LCA of `(sourceParallel, outgoingTarget)`, runs incoming then outgoing actions, clears arrived branches, and enters the target.
- Exiting the source parallel state early clears any partial join arrivals.

### Compile-time join validation

The compiler enforces UML §14.2.3.7 and reports violations as `JoinValidationError`:

1. Incoming edges must be unguarded `completion` transitions (events, `after` timers, `initial`, history defaults, and pseudostate transitions cannot target a join).
2. A join must receive at least two incoming completion transitions.
3. The lowest common ancestor of all incoming sources must be a `ParallelBlueprint`, and each source must belong to a distinct orthogonal region.
4. The join itself must reside outside its source `ParallelBlueprint`.
5. The join must define at least one outgoing transition (or `defaultTransition`) with a non-null target or exit port.

## EntryPoint and ExitPoint border pseudostates

Use `entryPoints` and `exitPoints` on a `CompositeBlueprint` or `ParallelBlueprint` to expose named border ports (PSSM §8.5.7.2). Callers connect to those ports without coupling to internal substates.

Define enum types for your entry and exit ports. Standard `MachineBlueprint<S, E>` accepts any `Enum` value using qualified names such as `EntryPort.warm`. When you want Dart dot-shorthand (`.warm`, `.abort`) and compile-time port type checks, build the tree with `PortMachineBlueprint<S, E, EntryPort, ExitPort>`:

```dart
enum EntryPort { warm, cold, fast }
enum ExitPort { success, abort }

final blueprint = PortMachineBlueprint<AppState, AppEvent, EntryPort, ExitPort>(
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        on: {
          .warmStart: .to(target: .session, entry: .warm),
          .coldStart: .to(target: .session, entry: .cold),
        },
      ),
      .composite(
        id: .session,
        initial: .fullInit,
        entryPoints: {
          .warm: .to(target: .ready),
          .cold: .any([
            .to(target: .cachedInit, guard: (_, _) => isCached),
            .to(target: .fullInit),
          ]),
          // Perform default entry on session (PSSM Entry 002-A).
          .fast: .defaultEntry(),
        },
        exitPoints: {
          .success: .to(target: .deployed),
          .abort: .to(target: .error, action: (_, _) => logAbort()),
        },
        children: [
          .composite(id: .cachedInit),
          .composite(id: .fullInit),
          .composite(
            id: .ready,
            on: {
              .done: .to(exit: .success),
              .fault: .to(exit: .abort),
            },
          ),
        ],
      ),
      .composite(id: .deployed),
      .composite(id: .error),
    ],
  ),
);
```

### EntryPoint behavior

Entering a state through an `EntryPoint` runs callbacks in strict PSSM order:

1. Exit the source state up to the lowest common ancestor, then run the incoming transition action.
2. Enter the owning state (`owner.entry`).
3. Run the selected `EntryPoint` outgoing action, then enter the target substate.

Three outgoing shapes are supported in `entryPoints`:

- `.to(target: ...)` enters a single substate (or chains into a nested `EntryPoint`).
- `.any([...])` depends on the owning state type. On a composite state, it evaluates guards statically before the source exits (matching `TransitionBlueprint.any([...])` and `JunctionBlueprint`, not dynamic `ChoiceBlueprint`). On a `ParallelBlueprint`, it fans out concurrently into distinct regions while untargeted regions take their default `initial` states. If any parallel entry branch carries a guard, all branch guards must return `true` before the transition fires (PSSM `Entry 002-E`).
- `.defaultEntry()` enters the owning state and runs its default entry behavior (PSSM `Entry 002-A` and `Entry 002-D`). Composite states enter their `initial` child, and parallel states enter every region by default.

### ExitPoint behavior

Leaving a state through an `ExitPoint` runs callbacks in strict PSSM order:

1. Exit the internal source state up to the owning state, then run the incoming transition action.
2. Exit the owning state (including any remaining active parallel regions and `owner.exit`).
3. Run the selected `ExitPoint` outgoing action, then enter the outer target.

Two outgoing shapes are supported in `exitPoints`:

- `.to(target: ...)` (or `.to(exit: ...)`) routes to a single outer target (or chains into an enclosing `ExitPoint`) with an optional guard and action.
- `.any([...])` evaluates guarded outgoing branches statically before exiting the source state (matching `TransitionBlueprint.any([...])` and `JunctionBlueprint`), selecting the first branch whose guard returns `true`.

```mermaid
flowchart LR
    entry_fast(["entry: fast"])
    exit_success(["exit: success"])
    exit_abort(["exit: abort"])
    deployed["deployed"]
    error["error"]

    subgraph pipeline["pipeline (Parallel)"]
        subgraph buildRegion["buildRegion"]
            compileDefault["compileDefault"]
            compileFast["compileFast"]
        end
        subgraph testRegion["testRegion"]
            testDefault["testDefault"]
            testFast["testFast"]
        end
        subgraph telemetryRegion["telemetryRegion"]
            telemetryActive["telemetryActive"]
        end
    end

    entry_fast --> compileFast
    entry_fast --> testFast
    compileFast -->|buildDone| exit_success
    testFast -->|testsDone| exit_success
    compileFast -->|abort| exit_abort
    exit_success -->|"[releaseApproved]"| deployed
    exit_abort --> error
```

On a `ParallelBlueprint`, the number of incoming regions determines whether an `ExitPoint` preempts or synchronizes:

- One incoming region exits every active region and the parallel state right away.
- Two or more incoming regions act as an orthogonal barrier. Earlier regions exit up to the parallel state and park without exiting sibling regions. Once the final required region arrives and an outgoing guard passes, the parallel state exits and the outgoing branch runs.

When an internal transition writes `.to(exit: .abort)`, the compiler walks up the ancestor chain to the nearest composite or parallel state declaring `.abort`. Pass `owner: AppState.outer` when you want to target a shadowed exit point on an outer ancestor.

### Validation rules for border points

The compiler checks border points during `compile()` and reports violations as `BorderPointValidationError` (alongside `MissingStateError`, `JoinValidationError`, `InvalidInitialStateError`, and `TransitionError`):

1. Only composite and parallel states can declare `entryPoints` or `exitPoints` (never simple leaf states).
2. Every `entry:` target must exist on the target state. Every `exit:` target must resolve to a strict enclosing ancestor. On a composite state, an `EntryPoint` can also pass through directly to an `ExitPoint` on the same owner (rejected on `ParallelBlueprint`).
3. Incoming transitions and intermediate border branches targeting another border point cannot set `history` (put `history` on the final outgoing border branch instead).
4. Incoming `EntryPoint` transitions must start outside the owner (where the default `kind` normalizes to `TransitionKind.external`), or start on the owner itself with explicit `TransitionKind.external` (descendants must exit via an `ExitPoint` or outer pseudostate first). UML 2.5.1 §14.2.4.9 rejects `TransitionKind.local` transitions terminating on an `EntryPoint` of the source or an enclosing ancestor. Outgoing `EntryPoint` branches reject `TransitionKind.external` and must target vertices inside the owner (or an `ExitPoint` on the same composite owner).
5. Incoming `ExitPoint` transitions must start inside the owner (or from the owner with `TransitionKind.local` through an interior `JunctionBlueprint` per PSSM `Transition 011-D`; external transitions and sources outside the owner cannot route through an interior `JunctionBlueprint` to an `ExitPoint`), and outgoing branches must target vertices outside or on the boundary of the owner. Outgoing `ExitPoint` branches targeting another `ExitPoint` reject explicit `TransitionKind.local`.
6. On a `ParallelBlueprint`, an `EntryPoint` cannot target the same orthogonal region twice, and an `ExitPoint` cannot receive two incoming edges from the same region. On a non-orthogonal composite state, an `ExitPoint` accepts at most one incoming edge.
7. Cycles formed only by border points and pseudostates (without passing through an active state) are rejected.
8. All `entryPoints` on one state must have unique `'<EnumType>.<portName>'` keys, and all `exitPoints` on one state must have unique keys.

See [example/border_points.dart](../example/border_points.dart) for a complete runnable workflow using `EntryPoint` and `ExitPoint` ports.

## Terminate pseudostates

Use a `TerminateBlueprint` (`.terminate(id: ...)`) for an unrecoverable fault, revoked session, or emergency shutdown where the machine must stop immediately without running ancestor cleanup.

A transition to a terminate state exits active states below its lowest common ancestor (LCA). Ancestor states at or above the LCA do not run `exit` callbacks. By contrast, `machine.stop()` exits the full active hierarchy up through the root.

Both `stop()` and termination are terminal: a stopped or terminated machine frees its queues and state and cannot be restarted or decoded again. To run again or restore from a snapshot, compile a new `Machine`.

When the transition enters the terminate state:

1. `machine.isRunning` becomes `false`.
2. The machine drains pending events from the queue as unhandled (`false`).
3. The machine clears all active flags, recorded history, and deferred queues.
4. The machine invokes `observer.onMachineTerminated(machine)` and the `onTerminated` callback passed to `compile()`.

## Event deferral

Use `defer` on a `CompositeBlueprint` or `ParallelBlueprint` when valid events arrive before the machine is ready for them, instead of dropping them. For example, queue outgoing messages or API calls that arrive while reconnecting or authenticating.

When a deferred event arrives, the state stores it in its deferred queue. When the machine exits that state, it moves those deferred events to the front of the main queue. The next active state processes them before later events.

```mermaid
sequenceDiagram
    participant Caller
    participant Machine
    participant Connecting
    participant Connected

    Caller->>Machine: handle(sendData)
    Machine->>Connecting: sendData is in defer set
    Note over Connecting: Store sendData in deferredQueue
    Caller->>Machine: handle(connected)
    Machine->>Connecting: exit()
    Note over Connecting,Machine: Prepend sendData to front of event queue
    Machine->>Connected: entry()
    Machine->>Connected: Replay sendData
    Connected->>Connected: Handle sendData
```

```dart
.composite(
  id: .connecting,
  defer: {.sendData},
  on: {.connected: .to(target: .connected)},
)
```

Three rules keep deferred events consistent across nested and parallel states:

- If the next active state also defers the event, it goes back into that state's deferred queue.
- Inside a parallel state, if any active region defers an event while a sibling region has a matching handler, the deferral takes priority and the sibling transition does not run (matching PSSM `Deferred 004-A/B`).
- Composite and nested-parallel direct children of a `ParallelBlueprint` act as orthogonal regions. They cannot declare `defer` (`InvalidRegionError`, per UML 2.5.1 §14.2.2 and PSSM §8.5.5). Place `defer` on a substate inside the region or on the enclosing `ParallelBlueprint`.

## Next steps

Read [Serialization](serialization.md) to save and restore active machine state across sessions, or [PlantUML export](plantuml.md) to generate diagrams from your blueprints.
