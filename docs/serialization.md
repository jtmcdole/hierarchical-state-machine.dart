# Serialization

You can save a running machine to a JSON string and restore it later into a new `Machine` instance. Serialization preserves active states, composite history pointers, deferred events, region completion flags, partially arrived join branches, partially arrived orthogonal exit-point regions, and event ID counters.

## How serialization works

Every compiled machine exposes a `serializer` getter (`Serializer<S, E>`). You call `encode()` to capture a snapshot and `decode()` to hydrate a freshly compiled, unstarted machine.

```mermaid
flowchart LR
    Running["Running Machine"] --> Wait["encode() awaits settled"]
    Wait --> Snapshot["JSON string + SHA-1 fingerprint"]
    Snapshot --> Storage["Disk / DB / Network"]
    Storage --> NewMachine["New compiled Machine (unstarted)"]
    NewMachine --> Decode["decode() checks fingerprint"]
    Decode --> Awaken["Hydrate states & call entry() top-down"]
    Awaken --> Restored["Running Machine"]
```

## Encoding a machine

Call `machine.serializer.encode(machine)` to produce a JSON string.

```dart
final snapshot = await machine.serializer.encode(machine);
```

Before writing JSON, `encode()` verifies that the machine is running and throws `StateError` if it is unstarted, stopped, or terminated. It then awaits `machine.settled` so snapshots never capture a half-finished transition.

### Preparing custom types

Because `S` (state IDs), `E` (events), and event `data` are generic types, `dart:convert` calls `toJson()` on any non-primitive value. Add a `toJson()` method to your enums and payload classes:

```dart
enum StateId {
  root,
  idle,
  working;

  String toJson() => name;
}

enum EventId {
  start,
  pause;

  String toJson() => name;
}

class JobPayload {
  final String jobId;
  JobPayload(this.jobId);

  Map<String, Object?> toJson() => {'jobId': jobId};
}
```

## Decoding a machine

To restore a snapshot, compile a new `Machine` from the same blueprint. Do not call `start()` on it first: `decode()` throws a `StateError` if the machine is already running or has been stopped or terminated.

Pass three factory callbacks so `decode()` can turn JSON values back into your Dart types:

```dart
final (restored, errors) = blueprint.compile(observer: myObserver);
assert(errors.isEmpty);

await restored!.serializer.decode(
  restored,
  snapshot,
  stateFactory: (raw) => StateId.values.byName(raw as String),
  eventFactory: (raw) => EventId.values.byName(raw as String),
  dataFactory: (raw) => switch (raw) {
    {'jobId': String id} => JobPayload(id),
    _ => raw,
  },
);
```

### What decode() does on wake-up

A normal `start()` call enters the root state and walks `initial` transitions. Calling `start()` during restoration would overwrite the saved states.

Instead, `decode()` restores active flags, history pointers, completion flags, partial join arrivals, partial exit-point arrivals, and deferred queues. It validates active-tree consistency (throwing `FormatException` on corrupt snapshots) and marks the machine as running. Next, it invokes `observer.onStateEnter(state)` and `state.onEnter` top-down in breadth-first declaration order, restarting each active state's `doActivity` and full `after` timer durations. Finally, it invokes `observer.onMachineStarted(machine)`.

This wake-up step restarts ongoing activities and full relative timers automatically without running `initial` transitions or resurrecting exited regions.

## Snapshot JSON format

The encoder writes a deterministic JSON object with five top-level keys:

```json
{
  "name": "JobRunner",
  "nextEventId": 2,
  "states": [
    {
      "id": "idle"
    },
    {
      "id": "root",
      "active": true,
      "activeId": "working",
      "historyId": "working"
    },
    {
      "id": "working",
      "active": true,
      "deferrals": [1]
    }
  ],
  "deferred": [
    {
      "id": 1,
      "event": "pause",
      "data": { "jobId": "job-42" },
      "handled": false
    }
  ],
  "fingerprint": "f1fa375d273890af8d26f7ebe70ac56b1adba13e"
}
```

Each field has a specific role:

- `states` lists every state sorted by ID. Composite entries store `active`, `activeId`, `historyId`, `deferrals`, and `completed` (when a region completed via an upward local transition without an active `FinalState`). `ParallelState` entries store `active`, `deferrals`, `completed`, and `exitPointArrivals` (when one or more regions are parked at a synchronizing `ExitPoint`) without `activeId` or `historyId`. `exitPointArrivals` maps `"<EnumType>.<portName>"` to a sorted list of arrived region IDs; colliding keys on the same state are rejected during `compile()`. `JoinState` entries include `arrived` when one or more branches have arrived without triggering the join yet.
- `deferred` is a shared event pool. Storing IDs in `deferrals` keeps a single shared `EventData` object when multiple regions of a parallel state defer the same event.
- `nextEventId` preserves the per-machine event counter so new events never collide with restored deferred IDs.
- `fingerprint` is a SHA-1 hash of the machine name, state IDs, parent IDs, state types, `defer` sets, and synchronizing `ExitPoint` barriers. Machines without synchronizing exit points keep their exact 3.0.0 fingerprints. Because exit-point keys use `port.runtimeType`, keep synchronizing port enum names stable across builds. Do not obfuscate or minify persisted port enums in JS or Wasm builds.

## Handling blueprint changes with fingerprints

During `decode()`, the serializer recomputes the SHA-1 fingerprint of the target machine and compares it against the stored `fingerprint`.

If the blueprint changed (for example, you renamed or reparented a state, changed a state type, or modified a `defer` set), `decode()` throws a `FingerprintException`.

For backwards compatibility, `decode()` also accepts legacy `v2.4.0` fingerprints (which did not include parent IDs) when the state IDs, types, and `defer` sets match. Existing 2.x snapshots migrate with fingerprint verification intact, and the next `encode()` call upgrades them to the stronger parent-aware 3.0.0 fingerprint.

If you added new states and know the old snapshot is still safe to load, you can bypass the check:

```dart
await restored.serializer.decode(
  restored,
  snapshot,
  ignoreFingerPrint: true,
  stateFactory: (raw) => StateId.values.byName(raw as String),
  eventFactory: (raw) => EventId.values.byName(raw as String),
  dataFactory: (raw) => raw,
);
```

Even with `ignoreFingerPrint: true`, `decode()` still throws a `MissingStateError` if the snapshot references a state ID that no longer exists in the blueprint.

## Futures and observers across restarts

The `Future<bool>` returned by `machine.handle()` lives only in memory and cannot be serialized. After you restore a machine, do not rely on an earlier `handle()` future. Use `MachineObserver` or `machine.onSettled` to update your UI instead.
