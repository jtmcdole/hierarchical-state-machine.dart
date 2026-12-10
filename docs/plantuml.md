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
state TurnstileState.root {
  [*] --> TurnstileState.locked
  state TurnstileState.locked {
  }
  state TurnstileState.unlocked {
  }
}
TurnstileState.locked --> TurnstileState.unlocked : TurnstileEvent.coin [Guard()]
TurnstileState.unlocked --> TurnstileState.locked : TurnstileEvent.push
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

The encoder walks the blueprint tree in two passes: first it declares the state hierarchy, and then it emits transition arrows.

```mermaid
flowchart LR
    BP["MachineBlueprint"] --> Scan["Scan for ForkBlueprint"]
    Scan --> States["Pass 1: Declare states, initials, entry/exit, deferrals"]
    States --> Transitions["Pass 2: Emit arrows for events, choices, and forks"]
    Transitions --> Output["PlantUML text (@startuml ... @enduml)"]
```

The table below shows how each blueprint element appears in the output:

| Blueprint element | PlantUML output |
| --- | --- |
| `CompositeBlueprint` | `state id { ... }` with `[*] --> initial` if `initial` is set |
| `ParallelBlueprint` | `state id { ... }` with children separated by `--` or `||` |
| `ChoiceBlueprint` | `state id <<choice>>` with `[else]` on `defaultTransition` |
| `ForkBlueprint` | `state id <<fork>>` with outgoing arrows to each target |
| `FinalBlueprint` / `TerminateBlueprint` | `state id <<end>>` |
| `entry` / `exit` callbacks | `id : onEnter: Action()` / `id : onExit: Action()` |
| Internal transition (`target: null`) | `id : event: [Guard()] / Action()` inside the state body |
| `defer` set | `id : defer:\l  event,` inside the state body |
| `HistoryType.shallow` / `HistoryType.deep` | Target suffixed with `[H]` or `[H*]` |
| `guard` / `action` functions | `[Guard()]` and `/ Action()` |

Dart closures do not expose their source code at runtime. Whenever a guard or action exists, the encoder prints `[Guard()]` or `/ Action()`.

If a blueprint contains a `ForkBlueprint`, the encoder omits `--` and `||` separators inside parallel states. PlantUML rejects fork arrows that cross separator lines.

## Rendering the output

`plant_uml.dart` produces plain PlantUML text with no network or rendering dependencies. You can paste the output into any PlantUML renderer, pipe it into the PlantUML CLI, or preview it in VS Code with a PlantUML extension.
