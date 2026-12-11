# Advanced states

Once you know composite states and transitions, you can model concurrent behaviors, pause and resume workflows, and branch at runtime. This guide covers parallel states, history, pseudostates, and event deferral.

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
- All regions enter in declaration order when the parallel state enters.
- Every event goes to regions in declaration order. If an earlier region exits, resets, or stops the parallel state, later regions do not receive that event.
- Regions exit in declaration order when an external transition leaves the parallel state.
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

## History restoration

Composite states automatically remember their most recently active direct child. You do not need to turn history on. Instead, the incoming transition chooses how to enter the target by setting `history` to a `HistoryType` value.

| `HistoryType` | Behavior when target was visited before | Behavior on first visit |
| --- | --- | --- |
| `HistoryType.none` | Uses the target's `initial` child (default). | Uses the target's `initial` child. |
| `HistoryType.shallow` | Restores only the target's last active direct child, then uses normal `initial` entry below it. | Falls back to `initial`. |
| `HistoryType.deep` | Restores the full remembered chain down to the deepest previously active leaf. | Falls back to `initial`. |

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

## Choice pseudostates

A `ChoiceBlueprint` (`.choice(...)`) splits a transition at runtime based on guards. Unlike a composite state, a choice pseudostate is transient: the machine never stops inside it.

Every choice state has a list of guarded `options` and a required `defaultTransition` that runs when no option guard returns `true`.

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

Because `defaultTransition` is required, a choice state can never leave the machine stuck without a target.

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

Sometimes an event arrives while the machine is busy in a state that cannot process it yet. Instead of dropping the event, list it in `defer` on that `CompositeBlueprint`.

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

Two rules prevent duplicate work with deferred events:

- If the new state also defers the event, it goes back into that state's deferred queue.
- Inside a parallel state, one region may handle an event while another defers it. The handling region wins, and the parallel state drops the deferral.

## Next steps

Read [Serialization](serialization.md) to save and restore active machine state across sessions, or [PlantUML export](plantuml.md) to generate diagrams from your blueprints.
