# Core concepts

This guide explains how `hierarchical_state_machine` organizes states, routes events, and runs transitions. Every rule follows the UML 2.5.1 and Precise Semantics of UML State Machines (PSSM) specifications.

## Blueprints and machines

You build a state machine in two stages. First, you declare the structure as an immutable `MachineBlueprint`. Second, you call `compile()` to turn that blueprint into a live `Machine`.

```mermaid
flowchart LR
    BP["MachineBlueprint (immutable data)"] --> Compile["compile()"]
    Compile --> Valid{"Validation errors?"}
    Valid -->|Yes| Errors["(null, List of ValidationError)"]
    Valid -->|No| Machine["(Machine, [])"]
    Machine --> Start["start()"]
    Start --> Handle["handle(event, data)"]
```

Separating the blueprint from the runtime machine gives you three benefits:

- You can compile one blueprint into many independent `Machine` instances.
- The compiler checks for duplicate IDs, missing targets, invalid initial states, and invalid forks before your code runs.
- The compiler precomputes state paths and lowest common ancestors (LCAs), so transitions do not search the tree at runtime.

```dart
final (machine, errors) = blueprint.compile();
if (errors.isNotEmpty) {
  for (final error in errors) {
    print(error);
  }
  return;
}
machine!.start();
```

## Composite states and event bubbling

A `CompositeBlueprint` (created with `.composite(...)`) can hold child states. Only one direct child of a composite state is active at a time.

When you call `machine.handle(event, data)`, the machine delivers the event to the deepest active state first. If that state has no matching handler, the event bubbles up to its parent. Bubbling continues upward until a state handles the event or the root ignores it.

```mermaid
stateDiagram-v2
    state Authenticated {
        [*] --> Viewing
        Viewing --> Editing : edit
        Editing --> Viewing : save
    }
    Authenticated --> LoggedOut : logout
```

In this diagram, `Viewing` and `Editing` do not need their own `logout` handlers. If `logout` arrives while `Editing` is active, `Editing` ignores it and `Authenticated` handles it. The machine exits `Editing`, exits `Authenticated`, and enters `LoggedOut`.

### Resting composite states

If a composite state defines an `initial` child, entering the parent automatically enters that child. If you omit `initial`, the composite state is a resting composite. The machine stops at the parent until an event explicitly targets a child.

## Transition kinds

A transition in the `on` map can behave in three ways depending on its `target` and `kind` (`TransitionKind`).

| Configuration | Exits source? | Enters target? | When to use |
| --- | --- | --- | --- |
| `target: null` (internal) | No | No | Run an action in place without leaving the state or resetting children. |
| `kind: .local` (default) | Only descendants below LCA | Descendants below LCA | Transition between a parent and its own child without restarting the parent. |
| `kind: .external` | Yes, including parent/self | Yes, including parent/self | Force a state to run its `exit` and `entry` callbacks again. |

The difference between `TransitionKind.local` and `TransitionKind.external` only matters when the source and target share a parent-child lineage (or are the same state).

```mermaid
flowchart TB
    subgraph Local["TransitionKind.local (s1 -> s11)"]
        L1["s1 stays active (no exit, no entry)"] --> L2["Exit active child if any"]
        L2 --> L3["Run transition action"]
        L3 --> L4["Enter s11"]
    end

    subgraph External["TransitionKind.external (s1 -> s11)"]
        E1["Exit active child"] --> E2["Exit s1"]
        E2 --> E3["Run transition action"]
        E3 --> E4["Enter s1"]
        E4 --> E5["Enter s11"]
    end
```

## Guards and multiple transitions

A transition can carry a `guard` function that returns `true` or `false`. If the guard returns `false`, the machine skips that transition and keeps searching.

When one event needs different targets based on runtime data, wrap the options in `TransitionBlueprint.any(...)`. The machine tests each guard in list order and takes the first branch that passes.

```dart
.composite(
  id: .locked,
  on: {
    .coin: .any([
      .to(target: .unlocked, guard: (_, data) => data == 0.25),
      .to(action: (_, _) => print('Insert 25 cents')),
    ]),
  },
)
```

If all guards in `.any(...)` return `false`, the event stays unhandled and bubbles up to the parent state.

## Exact order of execution

PSSM defines a strict order for every transition. Suppose `s1` and `s2` share a parent `root`. The active leaf is `s11` (a child of `s1`), and `s1` handles event `T1` by transitioning to `s2` (whose initial child is `s21`).

```mermaid
stateDiagram-v2
    state root {
        state s1 {
            [*] --> s11
        }
        state s2 {
            [*] --> s21
        }
        s1 --> s2 : T1 [g()] / t()
    }
```

Here is the exact call order when `T1` fires:

```mermaid
sequenceDiagram
    participant M as Machine
    participant s11 as s11 (active leaf)
    participant s1 as s1 (source)
    participant s2 as s2 (target)
    participant s21 as s21 (initial child)

    M->>s1: Check guard g()
    Note over M,s1: Stop here if g() returns false
    M->>s11: exit()
    M->>s1: exit()
    M->>M: Run transition action t()
    M->>s2: entry()
    M->>s2: initialAction()
    M->>s21: entry()
```

Keep these rules in mind when writing callbacks:

1. Guards run before any state exits. Keep guards pure and free of side effects.
2. Exit callbacks run bottom-up, from the deepest active leaf up to (but not including) the lowest common ancestor.
3. The transition action runs after all exits finish and before any target state enters.
4. Entry callbacks run top-down from the lowest common ancestor to the target state.
5. If the target has an `initial` child, `initialAction` runs after the target's `entry` and before the child's `entry`.

## Run-to-Completion and the event queue

A machine processes one event completely before starting the next. This rule is called Run-to-Completion (RTC).

If an `entry`, `exit`, or `action` callback calls `machine.handle(nextEvent)`, the machine does not interrupt the current transition. It appends `nextEvent` to an internal queue and runs it after the active transition finishes.

```mermaid
flowchart TD
    Call["machine.handle(event, data)"] --> Running{"isRunning?"}
    Running -->|No| ReturnFalse["Return Future.value(false)"]
    Running -->|Yes| Enqueue["Add to event queue"]
    Enqueue --> Busy{"Already handling an event?"}
    Busy -->|Yes| Wait["Wait for queued turn"]
    Busy -->|No| Loop["Dequeue next event"]
    Loop --> Dispatch["Dispatch to active states"]
    Dispatch --> More{"Queue empty?"}
    More -->|No| Loop
    More -->|Yes| Settled["Emit onSettled and complete settled"]
```

You can coordinate with the queue in three ways:

- `await machine.handle(event, data)` returns `true` if a state handled the event, or `false` if no handler accepted it. It does not wait for async code inside your action callbacks.
- `await machine.settled` completes once the entire event queue is empty.
- `machine.onSettled` is a broadcast stream that emits the machine each time the queue empties.

## Observing a machine

Pass a `MachineObserver` to `compile(observer: ...)` to log transitions, track metrics, or update UI listeners without cluttering state actions.

```dart
final (machine, errors) = blueprint.compile(
  observer: PrintObserver(),
);
```

`MachineObserver` provides hooks for every lifecycle point: `onMachineStarting`, `onMachineStarted`, `onMachineStopped`, `onMachineTerminated`, `onEventQueued`, `onEventHandling`, `onEventHandled`, `onEventDeferred`, `onEventDropped`, `onEventUnhandled`, `onEventError`, `onStateEnter`, `onStateExit`, `onTransition`, and `onInternalTransition`.

## Reusing and modifying blueprints

Because blueprints are immutable, you can derive new variants without changing the original. Use `copyWith`, `findState`, and `replaceState` to extend a base workflow.

```dart
final root = baseBlueprint.findState(.root)!.asComposite;
final extended = baseBlueprint
    .copyWith(
      name: (to: 'prod'),
      root: root.copyWith(
        children: [...root.children, .composite(id: .approval)],
      ),
    )
    .replaceState(
      .deploy,
      (state) => state.asComposite.copyWith(
        on: (to: {.next: .to(target: .approval)}),
      ),
    );
```

Nullable fields in `copyWith` accept a named record `(to: value)` so you can distinguish between leaving a field unchanged and setting it to `null` with `(to: null)`. See [example/copy_with.dart](../example/copy_with.dart) for a complete runnable program.

## Next steps

Read [Advanced states](advanced-states.md) to learn about parallel regions, history restoration, forks, choices, completion transitions, and event deferral.
