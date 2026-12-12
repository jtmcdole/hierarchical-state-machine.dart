# Advanced states

Once you know composite states and transitions, you can model concurrent behaviors, ongoing activities, relative timers, pause-and-resume history, and static or dynamic branching. This guide covers parallel states, completion transitions, `doActivity`, `after` time events, history, pseudostates, and event deferral.

## Parallel states (orthogonal regions)

A `ParallelBlueprint` (created with `.parallel(...)`) activates all of its direct children at the same time. Each direct child is an independent region.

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

A `FinalBlueprint` (`.finish(id: ...)`) marks a region or composite state as finished. Once active, a final state ignores external events.

When a composite state enters a direct `FinalBlueprint` child, the composite state becomes complete and evaluates its `completion` list (`CompletionBlueprint`).

For a parallel state, completion waits until every region reaches a final state. When the last region finishes, the parallel state evaluates its `completion` list.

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

- Simple (leaf) states with no children complete automatically once `entry` and any `doActivity` finish.
- Completion events queue and drain iteratively at the end of `start()` and each Run-to-Completion step, ahead of queued external events (PSSM completion priority).
- When the root composite or parallel state finishes without taking an outgoing completion transition, the machine halts without running `root.exit`, clears runtime state, and invokes `observer.onMachineStopped`.

## Cancelable `doActivity`

Attach an async `doActivity` (`ActivityFunction = Future<void> Function(CancellationToken token)`) to any `CompositeBlueprint` or `ParallelBlueprint` to bind background work to a state's lifetime.

```dart
.composite(
  id: .loading,
  doActivity: (token) async {
    token.whenCancelled(() => client.abort());
    await fetchData(token);
  },
  completion: [.to(target: .ready)],
)
```

Key rules for `doActivity`:

- The activity starts right after `entry` finishes.
- A state with a `doActivity` waits for the returned `Future` to complete (and for its regions to complete, if composite or parallel) before evaluating `completion` transitions.
- Exiting the state, calling `machine.stop()`, or entering a `TerminateBlueprint` cancels `token` synchronously before `exit` runs. Internal transitions (`target: null`) leave `doActivity` running.
- Uncaught errors from `doActivity` or `token.whenCancelled` callbacks route to `MachineObserver.onActivityError` instead of crashing the zone.

## Relative time events (`after`)

Add relative timeouts to any `CompositeBlueprint` or `ParallelBlueprint` with `List<AfterBlueprint<S, E>>? after`. Each entry accepts a non-negative `Duration`, an optional `target`, and zero-argument `guard` and `action` callbacks.

```dart
.composite(
  id: .waiting,
  after: [
    .to(const Duration(seconds: 10), action: () => print('Still waiting')),
    .to(const Duration(seconds: 30), target: .timedOut),
  ],
)
```

Key rules for `after` timers:

- Timers start after `entry` and cancel synchronously before `exit`, `machine.stop()`, or termination.
- Entries with the same `Duration` share a single `Timer` and evaluate their guards in declaration order.
- Timers use Dart's `Timer` directly, so `package:fake_async` tests run deterministically with no custom clock wiring.
- When a timer expires, it joins the FIFO event queue alongside `handle()` calls, counts toward `machine.settled`, and routes uncaught guard or action errors to `MachineObserver.onActivityError`.
- Internal `after` transitions (`target: null`) run in place without cancelling other active timers or `doActivity`. Negative durations are rejected at compile time with `TransitionError`.

## History restoration

Composite states automatically remember their most recently active direct child. You do not need to turn history on. Instead, the incoming transition chooses how to enter the target by setting `history` to a `HistoryType` value.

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

Set `shallowHistoryDefault` or `deepHistoryDefault` (`HistoryDefaultBlueprint.to(target: ..., action: ...)`) on a `CompositeBlueprint` to pick a custom target and action when a history transition enters with no recorded history. Entering a `FinalBlueprint` clears only its immediate parent composite's history, so the next history transition into that parent runs the history default again (matching PSSM `History 001-B` and `History 002-D`).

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

Both `ChoiceBlueprint` (`.choice(...)`) and `JunctionBlueprint` (`.junction(...)`) are transient conditional pseudostates, meaning the machine never stops inside them. They differ in when guards are evaluated:

- A `ChoiceBlueprint` evaluates guards dynamically after the source state exits and the incoming action runs. It requires a `defaultTransition` so a runtime branch always exists.
- A `JunctionBlueprint` evaluates guards statically before the source state exits or any action runs (compound-transition lookahead). If every outgoing branch fails its guard or dead-ends through chained junctions, the entire incoming transition is disabled, the source state stays active, and external events can bubble up.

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
  options: [
    .to(
      target: .gameplay,
      guard: (_, data) => (data as Map?)?['isLoggedIn'] == true,
    ),
  ],
)
```

Use `JunctionBlueprint` for static guard lookahead, fan-in merges from multiple source states, or guarded composite initial entry:

```dart
.junction(
  id: .validateOrder,
  transitions: [
    .to(target: .approved, guard: (_, _) => hasStock),
  ],
  defaultTransition: .to(target: .rejected),
)
```

Static lookahead works across event transitions, completion transitions, `after` timers, and composite or parallel `initial` targets. On a `JunctionBlueprint`, `defaultTransition` is optional and runs only when every non-default guard returns `false` (UML `[else]`). Compound exits run below the LCA of the source state and final target before incoming and junction actions run. The compiler rejects empty junctions and pseudostate cycles at compile time.

## Fork pseudostates

A `ForkBlueprint` (`.fork(...)`) splits one incoming transition into two or more targets inside different orthogonal regions of a `ParallelBlueprint`. Use a fork when you want to enter a parallel state at specific sub-states instead of each region's default `initial` state.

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

### Compile-time fork validation

The compiler checks four rules during `blueprint.compile()` and reports violations as `ForkValidationError`:

1. A fork must define at least two outgoing transitions.
2. The lowest common ancestor of all fork targets must be a `ParallelBlueprint`.
3. The fork cannot list more targets than the parallel state has regions.
4. No two targets can belong to the same orthogonal region.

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

A `JoinBlueprint` (`.join(...)`) synchronizes unguarded completion transitions coming from distinct orthogonal regions of a `ParallelBlueprint` (UML §14.2.3.7 / PSSM `Join 001` through `Join 003`). Unlike `ParallelBlueprint.completion`, which waits for all regions to reach a `FinalBlueprint`, a join can synchronize specific non-final states across all regions or a subset of regions.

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
5. The join must define at least one outgoing transition (or `defaultTransition`) with a non-null target.

## Terminate pseudostates

A `TerminateBlueprint` (`.terminate(id: ...)`) halts the machine immediately.

A transition to a terminate state exits active states below its lowest common ancestor (LCA). Ancestor states at or above the LCA do not run `exit` callbacks. By contrast, `machine.stop()` exits the full active hierarchy up through the root.

Both `stop()` and termination are terminal: a stopped or terminated machine frees its queues and state and cannot be restarted or decoded again. To run again or restore from a snapshot, compile a new `Machine`.

When the transition enters the terminate state:

1. `machine.isRunning` becomes `false`.
2. The machine drains pending events from the queue as unhandled (`false`).
3. The machine clears all active flags, recorded history, and deferred queues.
4. The machine invokes `observer.onMachineTerminated(machine)` and the `onTerminated` callback passed to `compile()`.

## Event deferral

Sometimes an event arrives while the machine is busy in a state that cannot process it yet. Instead of dropping the event, list it in `defer` on a `CompositeBlueprint` or `ParallelBlueprint`.

When the deferred event arrives, the state stores it in its deferred queue. When the machine exits that state, it moves those deferred events to the front of the main queue. The next active state processes them before later events.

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

Two rules keep deferred events consistent across nested and parallel states:

- If the next active state also defers the event, it goes back into that state's deferred queue.
- Inside a parallel state, if any active region defers an event while a sibling region has a matching handler, the deferral takes priority and the sibling transition does not run (matching PSSM `Deferred 004-A/B`).

## Next steps

Read [Serialization](serialization.md) to save and restore active machine state across sessions, or [PlantUML export](plantuml.md) to generate diagrams from your blueprints.
