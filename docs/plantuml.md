# PlantUML export

The package includes an optional library, `package:hierarchical_state_machine/plant_uml.dart`, that converts any `MachineBlueprint` into PlantUML statechart text. Because it reads your blueprint directly, generated diagrams stay accurate as your code changes.

## Quick start

Import `plant_uml.dart` alongside the core library and call `toPlantUml()` on your blueprint:

```dart
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';

enum TurnstileState { root, locked, unlocked }
enum TurnstileEvent { coin, push }

void main() {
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
              guard: (_, data) => data == 0.25,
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

  print(blueprint.toPlantUml());
}
```

That program prints:

```plantuml
@startuml
title Turnstile
state "TurnstileState.root" as TurnstileState_root {
  state "TurnstileState.locked" as TurnstileState_locked {
  }
  state "TurnstileState.unlocked" as TurnstileState_unlocked {
  }
  [*] --> TurnstileState_locked
}
TurnstileState_locked --> TurnstileState_unlocked : TurnstileEvent.coin [Guard()]
TurnstileState_unlocked --> TurnstileState_locked : TurnstileEvent.push
@enduml
```

## Formatting options

Both `blueprint.toPlantUml(...)` and `PlantUmlEncoder` accept three optional settings:

```dart
final encoder = PlantUmlEncoder<TurnstileState, TurnstileEvent>(
  direction: 'left to right',
  skinparams: ['backgroundColor #FFFFFF', 'stateFontName Inter'],
  parallelSeparator: ParallelSeparator.vertical,
);

final diagram = encoder.encode(blueprint);
```

- `direction` writes `<direction> direction` near the top of the diagram (for example, `'left to right'` or `'top to bottom'`).
- `skinparams` emits one `skinparam <entry>` line for each string in the list.
- `parallelSeparator` chooses between `ParallelSeparator.horizontal` (`--`, the default) and `ParallelSeparator.vertical` (`||`) for orthogonal regions.

## How blueprints map to PlantUML

The encoder walks the blueprint tree in three passes. Pass 1 builds aliases and finds cross-boundary parallel states. Pass 2 declares states, and Pass 3 emits transition arrows.

```mermaid
flowchart LR
    BP["MachineBlueprint"] --> Pass1["Pass 1: Build aliases, join ancestors, and cross-boundary parallels"]
    Pass1 --> Pass2["Pass 2: Declare states, details, children, and initials"]
    Pass2 --> Pass3["Pass 3: Emit arrows for events, completions, timers, and pseudostates"]
    Pass3 --> Output["PlantUML text (@startuml ... @enduml)"]
```

The table below shows how each blueprint element appears in the output:

| Blueprint element | PlantUML output |
| --- | --- |
| `CompositeBlueprint` | `state id { ... }` with `[*] --> initial` emitted after child blocks if `initial` is set |
| `ParallelBlueprint` | `state id { ... }` with children separated by `--` or `||` |
| `ChoiceBlueprint` | `state id <<choice>>` with `[else]` on `defaultTransition` |
| `JunctionBlueprint` | `state id <<junction>>` with outgoing arrows and `[else]` on optional `defaultTransition` |
| `ForkBlueprint` | `state id <<fork>>` with outgoing arrows to each target |
| `JoinBlueprint` | `state id <<join>>` with outgoing arrows and `[else]` on optional `defaultTransition` |
| `entryPoints` / `exitPoints` | `state "port" as alias <<entryPoint>>` and `state "port" as alias <<exitPoint>>` inside the owning state with incoming and outgoing arrows |
| `FinalBlueprint` / `TerminateBlueprint` | `state id <<end>>` |
| `entry` / `doActivity` / `exit` | `id : onEnter: Action()`, `id : do / Activity()`, `id : onExit: Action()` |
| `after` time events | `source --> target : after(5s)` for external timers, or `id : after(5s): [Guard()] / Action()` inside the state body |
| `shallowHistoryDefault` / `deepHistoryDefault` | `[H] --> target` and `[H*] --> target` inside the composite body (with `: / Action()` if an action is set) |
| Internal transition (`target: null`) | `id : event: [Guard()] / Action()` inside the state body |
| `defer` set | `id : defer:\l  event,` inside the state body |
| `HistoryType.shallow` / `HistoryType.deep` | Target suffixed with `[H]` or `[H*]` |
| `guard` / `action` functions | `[Guard()]` and `/ Action()` |

Dart closures do not expose their source code at runtime. Whenever a guard or action exists, the encoder prints `[Guard()]` or `/ Action()`.

State IDs with characters outside bare PlantUML identifiers (such as spaces, hyphens, or enum dots like `TurnstileState.root`) are quoted and mapped to collision-safe aliases, such as `state "parent state" as parent_state { ... }`.

PlantUML rejects arrows that cross `--` or `||` separator lines. Because of this, the encoder omits separators on any `ParallelBlueprint` that holds a `ForkBlueprint`, a `JoinBlueprint`, border points, or any edge crossing its region boundaries. Unrelated `ParallelBlueprint` blocks keep their separators.

## Rendering the output

`plant_uml.dart` produces plain PlantUML text with no network or rendering dependencies. You can paste the output into any PlantUML renderer, pipe it into the PlantUML CLI, or preview it in VS Code with a PlantUML extension.
