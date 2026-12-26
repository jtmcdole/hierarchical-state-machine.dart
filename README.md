# Hierarchical State Machine (HSM)

[![Pub Version](https://img.shields.io/pub/v/hierarchical_state_machine)](https://pub.dev/packages/hierarchical_state_machine)

A type-safe hierarchical state machine library for Dart, built on UML 2.5.1 and Precise Semantics of UML State Machines (PSSM).

## Why use a hierarchical state machine?

HSMs cut down on duplicate code and transition explosion through shared behaviors. Nested parents handle common events for all of their children, and parallel states run independent regions without multiplying state counts.

```mermaid
stateDiagram-v2
    state Session {
        [*] --> Viewing
        Viewing --> Editing : edit
        Editing --> Viewing : save
    }
    Session --> LoggedOut : logout
```

Here, `logout` lives once on `Session` instead of on every child state.

## How it works: Blueprint vs. Machine

You work with two distinct objects: a `MachineBlueprint` (immutable structure) and a `Machine` (live runtime instance).

```mermaid
flowchart LR
    BP["MachineBlueprint (static rules)"] --> Compile["compile()"]
    Compile --> Machine["Machine (runtime state)"]
    Machine --> Start["start()"]
    Start --> Handle["handle(event, data)"]
```

You define your states and transitions once in a `MachineBlueprint`. Calling `compile()` validates the hierarchy, precomputes state paths and lowest common ancestors, and returns a `(Machine?, List<ValidationError>)` record. You can compile one blueprint into many independent `Machine` instances.

## Quick start

Add the package to your `pubspec.yaml`:

```yaml
dependencies:
  hierarchical_state_machine: ^4.0.0
```

Define your state and event enums, build a `MachineBlueprint`, compile it, and send events:

```dart
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

enum TurnstileState { root, locked, unlocked }
enum TurnstileEvent { coin, push }

Future<void> main() async {
  final blueprint = MachineBlueprint<TurnstileState, TurnstileEvent>(
    name: 'Turnstile',
    root: .composite(
      id: .root,
      initial: .locked,
      children: [
        .composite(
          id: .locked,
          on: {
            .coin: .to(
              target: .unlocked,
              guard: (event, data) => data == 0.25,
            ),
          },
        ),
        .composite(
          id: .unlocked,
          on: {.push: .to(target: .locked)},
        ),
      ],
    ),
  );

  final (machine, errors) = blueprint.compile();
  if (errors.isNotEmpty) {
    print('Invalid blueprint: $errors');
    return;
  }

  machine!.start();
  print(machine.stateString); // State(TurnstileState.root)/State(TurnstileState.locked)

  await machine.handle(.coin, 0.25);
  print(machine.stateString); // State(TurnstileState.root)/State(TurnstileState.unlocked)

  await machine.handle(.push);
  print(machine.stateString); // State(TurnstileState.root)/State(TurnstileState.locked)
}
```

## Transition execution order

PSSM defines a strict order for guards, exits, transition actions, and entries:

```text
Assume event T1 fires while s11 is the active state:
  1) T1 bubbles from s11 to s1
  2) Guard g() runs. If it returns false, stop.
  3) Callbacks run in order: a(), b(), t(), c(), d(), e()

┌──────────────────────────|s|──────────────────────────┐
│┌────|s1|────┐                    ┌────|s2|───────────┐│
││exit:b()    │                    │entry:c()          ││
││┌──|s11|──┐ │                    │-*:d()->┌──|s21|──┐││
│││exit:a() │ │--T1{guard:g(),     │        │entry:e()│││
│││         │ │      action:t()}-->│        │         │││
││└─────────┘ │                    │        └─────────┘││
│└────────────┘                    └───────────────────┘│
└───────────────────────────────────────────────────────┘
```

Exit callbacks run bottom-up, the transition action runs in between, and entry callbacks run top-down. See [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md#exact-order-of-execution) for the full sequence diagram and rules.

## Feature tour

| Feature | What it does | Learn more |
| --- | --- | --- |
| Composite states & bubbling | Nest states so parents handle shared events and transitions stay small. | [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md) |
| Local, external, and internal transitions | Control whether a transition restarts the enclosing state or runs in place. | [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md) |
| Blueprint reuse (`copyWith`, `replaceState`) | Derive new workflows from an immutable base blueprint. | [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md) |
| Parallel regions | Run multiple sub-states at the same time with 2-phase conflict resolution and completion. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| Cancelable `doActivity` | Bind async background work to state lifetime with automatic `CancellationToken` cleanup. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| Relative timers (`after`) | Fire `fake_async`-friendly timeout transitions grouped per duration and cancelled on exit. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| Shallow and deep history | Return to a composite state where you left off, with optional default history transitions. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| Choice, Junction, Fork, Join, EntryPoint, ExitPoint, Final, and Terminate | Branch dynamically or statically, encapsulate sub-machine entry and exit ports, enter or synchronize orthogonal regions, or halt execution. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| Event deferral | Pause events in states that cannot handle them yet and replay them on exit. | [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md) |
| JSON serialization | Snapshot a settled machine with a blueprint fingerprint and restore it later. | [Serialization](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/serialization.md) |
| PlantUML export | Generate PlantUML statechart diagrams directly from any `MachineBlueprint`. | [PlantUML export](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/plantuml.md) |

## Examples

Runnable programs live in the `example/` directory:

- [example/main.dart](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/example/main.dart) combines composite states, choice branching, parallel regions, history, forks, termination, and PlantUML export.
- [example/keyboard.dart](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/example/keyboard.dart) models independent Caps Lock and Num Lock keys with a parallel state.
- [example/copy_with.dart](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/example/copy_with.dart) extends a staging CI/CD blueprint into a production blueprint with `copyWith` and `replaceState`.
- [example/border_points.dart](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/example/border_points.dart) demonstrates typed `EntryPoint` and `ExitPoint` ports, static lookahead, orthogonal fan-out, and barrier synchronization.

## Documentation

- [Core concepts](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/concepts.md): blueprints, compilation, event bubbling, transition kinds, execution order, queues, observers, and blueprint reuse.
- [Advanced states](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/advanced-states.md): parallel regions, completion transitions, `doActivity`, `after` timers, shallow and deep history defaults, `Choice`, `Junction`, `Fork`, `Join`, `EntryPoint`, `ExitPoint`, `Terminate`, and event deferral.
- [Serialization](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/serialization.md): saving snapshots to JSON, restoring with factories, and validating blueprint fingerprints.
- [PlantUML export](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/plantuml.md): turning blueprints into PlantUML diagrams with `plant_uml.dart`.
- [Migration guide](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/docs/migration.md): compile-time API changes and runtime behavior updates for 4.0.0 and 3.0.0.
- [API Reference on pub.dev](https://pub.dev/documentation/hierarchical_state_machine/latest/): complete DartDoc for every public class and method.
