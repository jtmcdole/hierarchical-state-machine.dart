# PUBLIC API FOR `library package:hierarchical_state_machine/hierarchical_state_machine.dart`
## Typedef: `ActionFunction<E, D extends Object?> = void Function(E, D)`
## Typedef: `ActivityFunction = Future<void> Function(CancellationToken)`
## Typedef: `AfterBlueprint<S> = PortAfterBlueprint<S, Enum, Enum>`
## Extension: `AfterBlueprintX` on `PortAfterBlueprint<S, Ent, Ext>`
### Methods
```dart
  PortAfterBlueprint<S, Ent, Ext> copyWith({Duration? duration, ({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({bool Function()? to})? guard, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Typedef: `BasicBlueprint<S, E> = PortBasicBlueprint<S, E, Enum, Enum>`
## Extension: `BasicBlueprintHelpers` on `PortBasicBlueprint<S, E, Ent, Ext>`
### Fields / Accessors
```dart
  PortChoiceBlueprint<S, E, Ent, Ext> get asChoice;
  PortCompositeBlueprint<S, E, Ent, Ext> get asComposite;
  PortFinalBlueprint<S, E, Ent, Ext> get asFinal;
  PortForkBlueprint<S, E, Ent, Ext> get asFork;
  PortJoinBlueprint<S, E, Ent, Ext> get asJoin;
  PortJunctionBlueprint<S, E, Ent, Ext> get asJunction;
  PortParallelBlueprint<S, E, Ent, Ext> get asParallel;
  PortTerminateBlueprint<S, E, Ent, Ext> get asTerminate;
  bool get isChoice;
  bool get isComposite;
  bool get isFinal;
  bool get isFork;
  bool get isJoin;
  bool get isJunction;
  bool get isParallel;
  bool get isTerminate;
```
### Methods
```dart
  PortBasicBlueprint<S, E, Ent, Ext>? findState(S id);
  PortBasicBlueprint<S, E, Ent, Ext> replaceState(S id, PortBasicBlueprint<S, E, Ent, Ext> Function(PortBasicBlueprint<S, E, Ent, Ext>) transform);
```
## Class: `BorderPointValidationError`
### Constructors
```dart
  BorderPointValidationError(S ownerId, Enum? port, String details);
```
### Fields
```dart
  String details;
  S ownerId;
  Enum? port;
```
## Typedef: `BorderTransitionBlueprint<S, E> = PortBorderTransitionBlueprint<S, E, Enum, Enum>`
## Extension: `BorderTransitionBlueprintX` on `PortBorderTransitionBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortBorderTransitionBlueprint<S, E, Ent, Ext> copyWith({({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({bool Function(E?, Object?)? to})? guard, ({void Function(E?, Object?)? to})? action, ({TransitionKind? to})? kind, HistoryType? history});
```
## Class: `CancellationToken`
### Fields
```dart
  Future<void> cancelled;
  bool isCancelled;
```
### Methods
```dart
  void whenCancelled(void Function() callback);
```
## Typedef: `ChoiceBlueprint<S, E> = PortChoiceBlueprint<S, E, Enum, Enum>`
## Extension: `ChoiceBlueprintX` on `PortChoiceBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortChoiceBlueprint<S, E, Ent, Ext> copyWith({S? id, PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition, List<PortTransitionBlueprint<S, E, Ent, Ext>>? transitions});
```
## Typedef: `CompletionBlueprint<S> = PortCompletionBlueprint<S, Enum, Enum>`
## Extension: `CompletionBlueprintX` on `PortCompletionBlueprint<S, Ent, Ext>`
### Methods
```dart
  PortCompletionBlueprint<S, Ent, Ext> copyWith({({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({bool Function()? to})? guard, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Typedef: `CompositeBlueprint<S, E> = PortCompositeBlueprint<S, E, Enum, Enum>`
## Extension: `CompositeBlueprintX` on `PortCompositeBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortCompositeBlueprint<S, E, Ent, Ext> copyWith({S? id, Set<E>? defer, List<PortBasicBlueprint<S, E, Ent, Ext>>? children, ({S? to})? initial, ({Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? to})? on, ({List<PortCompletionBlueprint<S, Ent, Ext>>? to})? completion, ({List<PortAfterBlueprint<S, Ent, Ext>>? to})? after, ({void Function()? to})? entry, ({Future<void> Function(CancellationToken)? to})? doActivity, ({void Function()? to})? exit, ({void Function()? to})? initialAction, ({PortHistoryDefaultBlueprint<S, Ent>? to})? shallowHistoryDefault, ({PortHistoryDefaultBlueprint<S, Ent>? to})? deepHistoryDefault, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? exitPoints});
```
## Typedef: `DefaultCompletionBlueprint<S> = PortDefaultCompletionBlueprint<S, Enum, Enum>`
## Extension: `DefaultCompletionBlueprintX` on `PortDefaultCompletionBlueprint<S, Ent, Ext>`
### Methods
```dart
  PortDefaultCompletionBlueprint<S, Ent, Ext> copyWith({({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Typedef: `DefaultTransitionBlueprint<S, E> = PortDefaultTransitionBlueprint<S, E, Enum, Enum>`
## Extension: `DefaultTransitionBlueprintX` on `PortDefaultTransitionBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortDefaultTransitionBlueprint<S, E, Ent, Ext> copyWith({({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({void Function(E?, Object?)? to})? action, TransitionKind? kind, HistoryType? history});
```
## Class: `DuplicateStateIdError`
### Constructors
```dart
  DuplicateStateIdError(S id);
```
### Fields
```dart
  S id;
```
## Typedef: `FinalBlueprint<S, E> = PortFinalBlueprint<S, E, Enum, Enum>`
## Class: `FingerprintException`
### Constructors
```dart
  FingerprintException(String stored, String calculated);
```
### Fields
```dart
  String calculated;
  String stored;
```
### Methods
```dart
  String toString();
```
## Typedef: `ForkBlueprint<S, E> = PortForkBlueprint<S, E, Enum, Enum>`
## Extension: `ForkBlueprintX` on `PortForkBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortForkBlueprint<S, E, Ent, Ext> copyWith({S? id, List<PortForkTransitionBlueprint<S, E, Ent>>? transitions});
```
## Typedef: `ForkTransitionBlueprint<S, E> = PortForkTransitionBlueprint<S, E, Enum>`
## Extension: `ForkTransitionBlueprintX` on `PortForkTransitionBlueprint<S, E, Ent>`
### Methods
```dart
  PortForkTransitionBlueprint<S, E, Ent> copyWith({S? target, ({Ent? to})? entry, ({void Function(E?, Object?)? to})? action, HistoryType? history});
```
## Class: `ForkValidationError`
### Constructors
```dart
  ForkValidationError(S forkId, String details);
```
### Fields
```dart
  String details;
  S forkId;
```
## Typedef: `GuardFunction<E, D extends Object?> = bool Function(E, D)`
## Typedef: `HistoryDefaultBlueprint<S> = PortHistoryDefaultBlueprint<S, Enum>`
## Extension: `HistoryDefaultBlueprintX` on `PortHistoryDefaultBlueprint<S, Ent>`
### Methods
```dart
  PortHistoryDefaultBlueprint<S, Ent> copyWith({S? target, ({Ent? to})? entry, ({void Function()? to})? action});
```
## Enum: `HistoryType`
### Values
`none, shallow, deep`
### Fields
```dart
  List<HistoryType> values;
```
## Class: `HsmState`
### Fields
```dart
  String? debugLabel;
  S id;
  bool isActive;
  HsmState<S, E>? parent;
  List<HsmState<S, E>> path;
  Enum? port;
```
## Class: `InvalidInitialStateError`
### Constructors
```dart
  InvalidInitialStateError(S initialStateId, S parentId);
```
### Fields
```dart
  S initialStateId;
  S parentId;
```
## Class: `InvalidRegionError`
### Constructors
```dart
  InvalidRegionError(S? childId, S parallelId, [String? message]);
```
### Fields
```dart
  S? childId;
  S parallelId;
```
## Class: `InvalidRootError`
### Constructors
```dart
  InvalidRootError();
```
## Typedef: `JoinBlueprint<S, E> = PortJoinBlueprint<S, E, Enum, Enum>`
## Extension: `JoinBlueprintX` on `PortJoinBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortJoinBlueprint<S, E, Ent, Ext> copyWith({S? id, List<PortCompletionBlueprint<S, Ent, Ext>>? transitions, ({PortDefaultCompletionBlueprint<S, Ent, Ext>? to})? defaultTransition});
```
## Class: `JoinValidationError`
### Constructors
```dart
  JoinValidationError(S joinId, String details);
```
### Fields
```dart
  String details;
  S joinId;
```
## Typedef: `JunctionBlueprint<S, E> = PortJunctionBlueprint<S, E, Enum, Enum>`
## Extension: `JunctionBlueprintX` on `PortJunctionBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortJunctionBlueprint<S, E, Ent, Ext> copyWith({S? id, List<PortTransitionBlueprint<S, E, Ent, Ext>>? transitions, ({PortDefaultTransitionBlueprint<S, E, Ent, Ext>? to})? defaultTransition});
```
## Class: `Machine`
### Fields
```dart
  bool isHandlingEvent;
  bool isRunning;
  String name;
  MachineObserver<S, E> observer;
  Stream<Machine<S, E>> onSettled;
  void Function()? onTerminated;
  HsmState<S, E> root;
  Serializer<S, E> serializer;
  Future<void> settled;
  String stateString;
```
### Methods
```dart
  HsmState<S, E>? getState(S id);
  Future<bool> handle(E event, [Object? data]);
  bool start();
  bool stop();
  String toString();
```
## Typedef: `MachineBlueprint<S, E> = PortMachineBlueprint<S, E, Enum, Enum>`
## Extension: `MachineBlueprintX` on `PortMachineBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortMachineBlueprint<S, E, Ent, Ext> copyWith({({String? to})? name, PortBasicBlueprint<S, E, Ent, Ext>? root});
  PortBasicBlueprint<S, E, Ent, Ext>? findState(S id);
  PortMachineBlueprint<S, E, Ent, Ext> replaceState(S id, PortBasicBlueprint<S, E, Ent, Ext> Function(PortBasicBlueprint<S, E, Ent, Ext>) transform);
```
## Class: `MachineObserver`
### Constructors
```dart
  MachineObserver();
```
### Methods
```dart
  void onAsyncError(HsmState<S, E> state, Object error, StackTrace stackTrace);
  void onEventDeferred(HsmState<S, E> state, E event, Object? data);
  void onEventError(Machine<S, E> machine, E event, Object? data, Object error, StackTrace stackTrace);
  void onEventHandled(HsmState<S, E> state, E event, Object? data);
  void onEventHandling(Machine<S, E> machine, E event, Object? data);
  void onEventQueued(Machine<S, E> machine, E event, Object? data);
  void onEventUnhandled(HsmState<S, E> state, E event, Object? data);
  void onInternalTransition(HsmState<S, E> state, E? event, Object? data);
  void onMachineStarted(Machine<S, E> machine);
  void onMachineStarting(Machine<S, E> machine);
  void onMachineStopped(Machine<S, E> machine);
  void onMachineTerminated(Machine<S, E> machine);
  void onStateEnter(HsmState<S, E> state);
  void onStateExit(HsmState<S, E> state);
  void onTransition(HsmState<S, E> source, HsmState<S, E> target, E? event, Object? data, TransitionKind kind);
  void onTransitionConflict(HsmState<S, E> parallelState, HsmState<S, E> suppressedSource, E? event, Object? data);
```
## Class: `MissingStateError`
### Constructors
```dart
  MissingStateError(S id, S sourceId, String context);
```
### Fields
```dart
  String context;
  S id;
  S sourceId;
```
## Typedef: `ParallelBlueprint<S, E> = PortParallelBlueprint<S, E, Enum, Enum>`
## Extension: `ParallelBlueprintX` on `PortParallelBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortParallelBlueprint<S, E, Ent, Ext> copyWith({S? id, Set<E>? defer, List<PortBasicBlueprint<S, E, Ent, Ext>>? children, ({Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? to})? on, ({List<PortCompletionBlueprint<S, Ent, Ext>>? to})? completion, ({List<PortAfterBlueprint<S, Ent, Ext>>? to})? after, ({void Function()? to})? entry, ({Future<void> Function(CancellationToken)? to})? doActivity, ({void Function()? to})? exit, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>>? exitPoints});
```
## Class: `PortAfterBlueprint`
### Constructors
```dart
  PortAfterBlueprint({required Duration duration, S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
  PortAfterBlueprint.to({required Duration duration, S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  Duration duration;
  Ent? entry;
  Ext? exit;
  bool Function()? guard;
  HistoryType history;
  TransitionKind kind;
  S? owner;
  S? target;
```
## Class: `PortBasicBlueprint`
### Constructors
```dart
  factory PortBasicBlueprint.choice({required S id, required PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions});
  factory PortBasicBlueprint.composite({required S id, Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer, List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<PortBasicBlueprint<S, E, Ent, Ext>> children, S? initial, void Function()? initialAction, PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault, PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints});
  factory PortBasicBlueprint.finish({required S id});
  factory PortBasicBlueprint.fork({required S id, required List<PortForkTransitionBlueprint<S, E, Ent>> transitions});
  factory PortBasicBlueprint.join({required S id, List<PortCompletionBlueprint<S, Ent, Ext>> transitions, PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition});
  factory PortBasicBlueprint.junction({required S id, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions, PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition});
  PortBasicBlueprint({required S id});
  factory PortBasicBlueprint.parallel({required S id, Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer, List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<PortBasicBlueprint<S, E, Ent, Ext>> children, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints});
  factory PortBasicBlueprint.terminate({required S id});
```
### Fields
```dart
  S id;
```
## Class: `PortBorderTransitionBlueprint`
### Constructors
```dart
  factory PortBorderTransitionBlueprint.any(List<PortBorderTransitionBlueprint<S, E, Ent, Ext>> branches);
  PortBorderTransitionBlueprint.defaultEntry();
  PortBorderTransitionBlueprint({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind? kind, HistoryType history});
  PortBorderTransitionBlueprint.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind? kind, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  Iterable<PortBorderTransitionBlueprint<S, E, Ent, Ext>> branches;
  Ent? entry;
  Ext? exit;
  bool Function(E?, Object?)? guard;
  HistoryType history;
  bool isDefaultEntry;
  TransitionKind? kind;
  S? owner;
  S? target;
```
## Class: `PortChoiceBlueprint`
### Constructors
```dart
  PortChoiceBlueprint({required S id, required PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions});
```
### Fields
```dart
  PortDefaultTransitionBlueprint<S, E, Ent, Ext> defaultTransition;
  List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions;
```
## Class: `PortCompletionBlueprint`
### Constructors
```dart
  PortCompletionBlueprint({S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
  PortCompletionBlueprint.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  Ent? entry;
  Ext? exit;
  bool Function()? guard;
  HistoryType history;
  TransitionKind kind;
  S? owner;
  S? target;
```
## Class: `PortCompositeBlueprint`
### Constructors
```dart
  PortCompositeBlueprint({required S id, Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer, List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<PortBasicBlueprint<S, E, Ent, Ext>> children, S? initial, void Function()? initialAction, PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault, PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints});
```
### Fields
```dart
  List<PortAfterBlueprint<S, Ent, Ext>>? after;
  List<PortBasicBlueprint<S, E, Ent, Ext>> children;
  List<PortCompletionBlueprint<S, Ent, Ext>>? completion;
  PortHistoryDefaultBlueprint<S, Ent>? deepHistoryDefault;
  Set<E> defer;
  Future<void> Function(CancellationToken)? doActivity;
  void Function()? entry;
  Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints;
  void Function()? exit;
  Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints;
  S? initial;
  void Function()? initialAction;
  Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on;
  PortHistoryDefaultBlueprint<S, Ent>? shallowHistoryDefault;
```
## Class: `PortDefaultCompletionBlueprint`
### Constructors
```dart
  PortDefaultCompletionBlueprint({S? target, Ent? entry, Ext? exit, S? owner, void Function()? action, TransitionKind kind, HistoryType history});
  PortDefaultCompletionBlueprint.to({S? target, Ent? entry, Ext? exit, S? owner, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  Ent? entry;
  Ext? exit;
  HistoryType history;
  TransitionKind kind;
  S? owner;
  S? target;
```
## Class: `PortDefaultTransitionBlueprint`
### Constructors
```dart
  PortDefaultTransitionBlueprint({S? target, Ent? entry, Ext? exit, S? owner, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
  PortDefaultTransitionBlueprint.to({S? target, Ent? entry, Ext? exit, S? owner, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  Ent? entry;
  Ext? exit;
  HistoryType history;
  TransitionKind kind;
  S? owner;
  S? target;
```
## Class: `PortFinalBlueprint`
### Constructors
```dart
  PortFinalBlueprint({required S id});
```
## Class: `PortForkBlueprint`
### Constructors
```dart
  PortForkBlueprint({required S id, required List<PortForkTransitionBlueprint<S, E, Ent>> transitions});
```
### Fields
```dart
  List<PortForkTransitionBlueprint<S, E, Ent>> transitions;
```
## Class: `PortForkTransitionBlueprint`
### Constructors
```dart
  PortForkTransitionBlueprint({required S target, Ent? entry, void Function(E?, Object?)? action, HistoryType history});
  PortForkTransitionBlueprint.to({required S target, Ent? entry, void Function(E?, Object?)? action, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  Ent? entry;
  HistoryType history;
  S target;
```
## Class: `PortHistoryDefaultBlueprint`
### Constructors
```dart
  PortHistoryDefaultBlueprint({required S target, Ent? entry, void Function()? action});
  PortHistoryDefaultBlueprint.to({required S target, Ent? entry, void Function()? action});
```
### Fields
```dart
  void Function()? action;
  Ent? entry;
  S target;
```
## Class: `PortJoinBlueprint`
### Constructors
```dart
  PortJoinBlueprint({required S id, List<PortCompletionBlueprint<S, Ent, Ext>> transitions, PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition});
```
### Fields
```dart
  PortDefaultCompletionBlueprint<S, Ent, Ext>? defaultTransition;
  List<PortCompletionBlueprint<S, Ent, Ext>> transitions;
```
## Class: `PortJunctionBlueprint`
### Constructors
```dart
  PortJunctionBlueprint({required S id, List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions, PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition});
```
### Fields
```dart
  PortDefaultTransitionBlueprint<S, E, Ent, Ext>? defaultTransition;
  List<PortTransitionBlueprint<S, E, Ent, Ext>> transitions;
```
## Class: `PortMachineBlueprint`
### Constructors
```dart
  PortMachineBlueprint({String? name, required PortBasicBlueprint<S, E, Ent, Ext> root});
```
### Fields
```dart
  String? name;
  PortBasicBlueprint<S, E, Ent, Ext> root;
```
### Methods
```dart
  (Machine<S, E>?, List<ValidationError>) compile({void Function()? onTerminated, MachineObserver<S, E>? observer});
```
## Class: `PortParallelBlueprint`
### Constructors
```dart
  PortParallelBlueprint({required S id, List<PortBasicBlueprint<S, E, Ent, Ext>> children, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on, Set<E> defer, List<PortCompletionBlueprint<S, Ent, Ext>>? completion, List<PortAfterBlueprint<S, Ent, Ext>>? after, Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints, Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints});
```
### Fields
```dart
  List<PortAfterBlueprint<S, Ent, Ext>>? after;
  List<PortBasicBlueprint<S, E, Ent, Ext>> children;
  List<PortCompletionBlueprint<S, Ent, Ext>>? completion;
  Set<E> defer;
  Future<void> Function(CancellationToken)? doActivity;
  void Function()? entry;
  Map<Ent, PortBorderTransitionBlueprint<S, E, Ent, Ext>> entryPoints;
  void Function()? exit;
  Map<Ext, PortBorderTransitionBlueprint<S, E, Ent, Ext>> exitPoints;
  Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on;
```
## Class: `PortTerminateBlueprint`
### Constructors
```dart
  PortTerminateBlueprint({required S id});
```
## Class: `PortTransitionBlueprint`
### Constructors
```dart
  factory PortTransitionBlueprint.any(List<PortTransitionBlueprint<S, E, Ent, Ext>> targets);
  PortTransitionBlueprint({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
  PortTransitionBlueprint.to({S? target, Ent? entry, Ext? exit, S? owner, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  Ent? entry;
  Ext? exit;
  bool Function(E?, Object?)? guard;
  HistoryType history;
  TransitionKind kind;
  S? owner;
  S? target;
  Iterable<PortTransitionBlueprint<S, E, Ent, Ext>> transitions;
```
## Class: `PrintObserver`
### Constructors
```dart
  PrintObserver({String Function(String) formatter});
```
### Fields
```dart
  String Function(String) formatter;
```
### Methods
```dart
  void onAsyncError(HsmState<S, E> state, Object error, StackTrace stackTrace);
  void onEventDeferred(HsmState<S, E> state, E event, Object? data);
  void onEventError(Machine<S, E> machine, E event, Object? data, Object error, StackTrace stackTrace);
  void onEventHandled(HsmState<S, E> state, E event, Object? data);
  void onEventHandling(Machine<S, E> machine, E event, Object? data);
  void onEventQueued(Machine<S, E> machine, E event, Object? data);
  void onEventUnhandled(HsmState<S, E> state, E event, Object? data);
  void onInternalTransition(HsmState<S, E> state, E? event, Object? data);
  void onMachineStarted(Machine<S, E> machine);
  void onMachineStarting(Machine<S, E> machine);
  void onMachineStopped(Machine<S, E> machine);
  void onMachineTerminated(Machine<S, E> machine);
  void onStateEnter(HsmState<S, E> state);
  void onStateExit(HsmState<S, E> state);
  void onTransition(HsmState<S, E> source, HsmState<S, E> target, E? event, Object? data, TransitionKind kind);
  void onTransitionConflict(HsmState<S, E> parallelState, HsmState<S, E> suppressedSource, E? event, Object? data);
```
## Class: `Serializer`
### Constructors
```dart
  Serializer();
```
### Methods
```dart
  Future<void> decode(Machine<S, E> hsm, String source, {bool ignoreFingerPrint, required S Function(Object) stateFactory, required E Function(Object) eventFactory, required Object? Function(Object) dataFactory});
  Future<String> encode(Machine<S, E> hsm);
```
## Typedef: `StateFunction = void Function()`
## Enum: `StateType`
### Values
`composite, parallel, choice, junction, fork, join, entryPoint, exitPoint, finish, terminate`
### Fields
```dart
  List<StateType> values;
```
## Extension: `StateTypeExtension` on `HsmState<S, E>`
### Fields / Accessors
```dart
  StateType get type;
```
## Typedef: `TerminateBlueprint<S, E> = PortTerminateBlueprint<S, E, Enum, Enum>`
## Typedef: `TransitionBlueprint<S, E> = PortTransitionBlueprint<S, E, Enum, Enum>`
## Extension: `TransitionBlueprintX` on `PortTransitionBlueprint<S, E, Ent, Ext>`
### Methods
```dart
  PortTransitionBlueprint<S, E, Ent, Ext> copyWith({({S? to})? target, ({Ent? to})? entry, ({Ext? to})? exit, ({S? to})? owner, ({bool Function(E?, Object?)? to})? guard, ({void Function(E?, Object?)? to})? action, TransitionKind? kind, HistoryType? history});
```
## Class: `TransitionError`
### Constructors
```dart
  TransitionError(S baseId, S? targetId, String details);
```
### Fields
```dart
  S baseId;
  String details;
  S? targetId;
```
## Enum: `TransitionKind`
### Values
`external, local`
### Fields
```dart
  List<TransitionKind> values;
```
## Class: `ValidationError`
### Constructors
```dart
  ValidationError(String message);
```
### Fields
```dart
  String message;
```
### Methods
```dart
  String toString();
```
# PUBLIC API FOR `library package:hierarchical_state_machine/plant_uml.dart`
## Enum: `ParallelSeparator`
### Values
`horizontal, vertical`
### Fields
```dart
  String value;
  List<ParallelSeparator> values;
```
## Class: `PlantUmlEncoder`
### Constructors
```dart
  PlantUmlEncoder({String? direction, List<String> skinparams, ParallelSeparator parallelSeparator});
```
### Fields
```dart
  String? direction;
  ParallelSeparator parallelSeparator;
  List<String> skinparams;
```
### Methods
```dart
  String encode(PortMachineBlueprint<S, E, Enum, Enum> blueprint);
```
## Extension: `PlantUmlExtension` on `PortMachineBlueprint<S, E, Enum, Enum>`
### Methods
```dart
  String toPlantUml({String? direction, List<String> skinparams, ParallelSeparator parallelSeparator});
```
