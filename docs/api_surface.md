# PUBLIC API FOR `library package:hierarchical_state_machine/hierarchical_state_machine.dart`
## Typedef: `ActionFunction<E, D extends Object?> = void Function(E, D)`
## Typedef: `ActivityFunction = Future<void> Function(CancellationToken)`
## Class: `AfterBlueprint`
### Constructors
```dart
  AfterBlueprint({required Duration duration, S? target, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
  AfterBlueprint.to({required Duration duration, S? target, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  Duration duration;
  bool Function()? guard;
  HistoryType history;
  TransitionKind kind;
  S? target;
```
## Extension: `AfterBlueprintX` on `AfterBlueprint<S, E>`
### Methods
```dart
  AfterBlueprint<S, E> copyWith({Duration? duration, ({S? to})? target, ({bool Function()? to})? guard, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Extension: `AfterDurationExtension` on `Duration`
### Methods
```dart
  AfterBlueprint<S, E> to({S? target, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
```
## Class: `BasicBlueprint`
### Constructors
```dart
  factory BasicBlueprint.choice({required S id, required DefaultTransitionBlueprint<S, E> defaultTransition, List<TransitionBlueprint<S, E>> transitions});
  factory BasicBlueprint.composite({required S id, Map<E, TransitionBlueprint<S, E>>? on, Set<E> defer, List<CompletionBlueprint<S, E>>? completion, List<AfterBlueprint<S, E>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<BasicBlueprint<S, E>> children, S? initial, void Function()? initialAction, HistoryDefaultBlueprint<S, E>? shallowHistoryDefault, HistoryDefaultBlueprint<S, E>? deepHistoryDefault});
  factory BasicBlueprint.finish({required S id});
  factory BasicBlueprint.fork({required S id, required List<ForkTransitionBlueprint<S, E>> transitions});
  factory BasicBlueprint.join({required S id, List<CompletionBlueprint<S, E>> transitions, DefaultCompletionBlueprint<S, E>? defaultTransition});
  factory BasicBlueprint.junction({required S id, List<TransitionBlueprint<S, E>> transitions, DefaultTransitionBlueprint<S, E>? defaultTransition});
  BasicBlueprint({required S id});
  factory BasicBlueprint.parallel({required S id, Map<E, TransitionBlueprint<S, E>>? on, Set<E> defer, List<CompletionBlueprint<S, E>>? completion, List<AfterBlueprint<S, E>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<BasicBlueprint<S, E>> children});
  factory BasicBlueprint.terminate({required S id});
```
### Fields
```dart
  S id;
```
## Extension: `BasicBlueprintHelpers` on `BasicBlueprint<S, E>`
### Fields / Accessors
```dart
  ChoiceBlueprint<S, E> get asChoice;
  CompositeBlueprint<S, E> get asComposite;
  FinalBlueprint<S, E> get asFinal;
  ForkBlueprint<S, E> get asFork;
  JoinBlueprint<S, E> get asJoin;
  JunctionBlueprint<S, E> get asJunction;
  ParallelBlueprint<S, E> get asParallel;
  TerminateBlueprint<S, E> get asTerminate;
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
  BasicBlueprint<S, E>? findState(S id);
  BasicBlueprint<S, E> replaceState(S id, BasicBlueprint<S, E> Function(BasicBlueprint<S, E>) transform);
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
## Class: `ChoiceBlueprint`
### Constructors
```dart
  ChoiceBlueprint({required S id, required DefaultTransitionBlueprint<S, E> defaultTransition, List<TransitionBlueprint<S, E>> transitions});
```
### Fields
```dart
  DefaultTransitionBlueprint<S, E> defaultTransition;
  List<TransitionBlueprint<S, E>> transitions;
```
## Extension: `ChoiceBlueprintX` on `ChoiceBlueprint<S, E>`
### Methods
```dart
  ChoiceBlueprint<S, E> copyWith({S? id, DefaultTransitionBlueprint<S, E>? defaultTransition, List<TransitionBlueprint<S, E>>? transitions});
```
## Class: `CompletionBlueprint`
### Constructors
```dart
  CompletionBlueprint({S? target, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
  CompletionBlueprint.to({S? target, bool Function()? guard, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  bool Function()? guard;
  HistoryType history;
  TransitionKind kind;
  S? target;
```
## Extension: `CompletionBlueprintX` on `CompletionBlueprint<S, E>`
### Methods
```dart
  CompletionBlueprint<S, E> copyWith({({S? to})? target, ({bool Function()? to})? guard, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Class: `CompositeBlueprint`
### Constructors
```dart
  CompositeBlueprint({required S id, Map<E, TransitionBlueprint<S, E>>? on, Set<E> defer, List<CompletionBlueprint<S, E>>? completion, List<AfterBlueprint<S, E>>? after, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, List<BasicBlueprint<S, E>> children, S? initial, void Function()? initialAction, HistoryDefaultBlueprint<S, E>? shallowHistoryDefault, HistoryDefaultBlueprint<S, E>? deepHistoryDefault});
```
### Fields
```dart
  List<AfterBlueprint<S, E>>? after;
  List<BasicBlueprint<S, E>> children;
  List<CompletionBlueprint<S, E>>? completion;
  HistoryDefaultBlueprint<S, E>? deepHistoryDefault;
  Set<E> defer;
  Future<void> Function(CancellationToken)? doActivity;
  void Function()? entry;
  void Function()? exit;
  S? initial;
  void Function()? initialAction;
  Map<E, TransitionBlueprint<S, E>>? on;
  HistoryDefaultBlueprint<S, E>? shallowHistoryDefault;
```
## Extension: `CompositeBlueprintX` on `CompositeBlueprint<S, E>`
### Methods
```dart
  CompositeBlueprint<S, E> copyWith({S? id, Set<E>? defer, List<BasicBlueprint<S, E>>? children, ({S? to})? initial, ({Map<E, TransitionBlueprint<S, E>>? to})? on, ({List<CompletionBlueprint<S, E>>? to})? completion, ({List<AfterBlueprint<S, E>>? to})? after, ({void Function()? to})? entry, ({Future<void> Function(CancellationToken)? to})? doActivity, ({void Function()? to})? exit, ({void Function()? to})? initialAction, ({HistoryDefaultBlueprint<S, E>? to})? shallowHistoryDefault, ({HistoryDefaultBlueprint<S, E>? to})? deepHistoryDefault});
```
## Class: `DefaultCompletionBlueprint`
### Constructors
```dart
  DefaultCompletionBlueprint({required S target, void Function()? action, TransitionKind kind, HistoryType history});
  DefaultCompletionBlueprint.to({required S target, void Function()? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function()? action;
  HistoryType history;
  TransitionKind kind;
  S target;
```
## Extension: `DefaultCompletionBlueprintX` on `DefaultCompletionBlueprint<S, E>`
### Methods
```dart
  DefaultCompletionBlueprint<S, E> copyWith({S? target, ({void Function()? to})? action, TransitionKind? kind, HistoryType? history});
```
## Class: `DefaultTransitionBlueprint`
### Constructors
```dart
  DefaultTransitionBlueprint({required S target, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
  DefaultTransitionBlueprint.to({required S target, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  HistoryType history;
  TransitionKind kind;
  S target;
```
## Extension: `DefaultTransitionBlueprintX` on `DefaultTransitionBlueprint<S, E>`
### Methods
```dart
  DefaultTransitionBlueprint<S, E> copyWith({S? target, ({void Function(E?, Object?)? to})? action, TransitionKind? kind, HistoryType? history});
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
## Class: `FinalBlueprint`
### Constructors
```dart
  FinalBlueprint({required S id});
```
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
## Class: `ForkBlueprint`
### Constructors
```dart
  ForkBlueprint({required S id, required List<ForkTransitionBlueprint<S, E>> transitions});
```
### Fields
```dart
  List<ForkTransitionBlueprint<S, E>> transitions;
```
## Extension: `ForkBlueprintX` on `ForkBlueprint<S, E>`
### Methods
```dart
  ForkBlueprint<S, E> copyWith({S? id, List<ForkTransitionBlueprint<S, E>>? transitions});
```
## Class: `ForkTransitionBlueprint`
### Constructors
```dart
  ForkTransitionBlueprint({required S target, void Function(E?, Object?)? action, HistoryType history});
  ForkTransitionBlueprint.to({required S target, void Function(E?, Object?)? action, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  HistoryType history;
  S target;
```
## Extension: `ForkTransitionBlueprintX` on `ForkTransitionBlueprint<S, E>`
### Methods
```dart
  ForkTransitionBlueprint<S, E> copyWith({S? target, ({void Function(E?, Object?)? to})? action, HistoryType? history});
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
## Class: `HistoryDefaultBlueprint`
### Constructors
```dart
  HistoryDefaultBlueprint({required S target, void Function()? action});
  HistoryDefaultBlueprint.to({required S target, void Function()? action});
```
### Fields
```dart
  void Function()? action;
  S target;
```
## Extension: `HistoryDefaultBlueprintX` on `HistoryDefaultBlueprint<S, E>`
### Methods
```dart
  HistoryDefaultBlueprint<S, E> copyWith({S? target, ({void Function()? to})? action});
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
  S id;
  bool isActive;
  HsmState<S, E>? parent;
  List<HsmState<S, E>> path;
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
  InvalidRegionError(S? childId, S parallelId);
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
## Class: `JoinBlueprint`
### Constructors
```dart
  JoinBlueprint({required S id, List<CompletionBlueprint<S, E>> transitions, DefaultCompletionBlueprint<S, E>? defaultTransition});
```
### Fields
```dart
  DefaultCompletionBlueprint<S, E>? defaultTransition;
  List<CompletionBlueprint<S, E>> transitions;
```
## Extension: `JoinBlueprintX` on `JoinBlueprint<S, E>`
### Methods
```dart
  JoinBlueprint<S, E> copyWith({S? id, List<CompletionBlueprint<S, E>>? transitions, ({DefaultCompletionBlueprint<S, E>? to})? defaultTransition});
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
## Class: `JunctionBlueprint`
### Constructors
```dart
  JunctionBlueprint({required S id, List<TransitionBlueprint<S, E>> transitions, DefaultTransitionBlueprint<S, E>? defaultTransition});
```
### Fields
```dart
  DefaultTransitionBlueprint<S, E>? defaultTransition;
  List<TransitionBlueprint<S, E>> transitions;
```
## Extension: `JunctionBlueprintX` on `JunctionBlueprint<S, E>`
### Methods
```dart
  JunctionBlueprint<S, E> copyWith({S? id, List<TransitionBlueprint<S, E>>? transitions, ({DefaultTransitionBlueprint<S, E>? to})? defaultTransition});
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
## Class: `MachineBlueprint`
### Constructors
```dart
  MachineBlueprint({String? name, required BasicBlueprint<S, E> root});
```
### Fields
```dart
  String? name;
  BasicBlueprint<S, E> root;
```
### Methods
```dart
  (Machine<S, E>?, List<ValidationError>) compile({void Function()? onTerminated, MachineObserver<S, E>? observer});
```
## Extension: `MachineBlueprintX` on `MachineBlueprint<S, E>`
### Methods
```dart
  MachineBlueprint<S, E> copyWith({({String? to})? name, BasicBlueprint<S, E>? root});
  BasicBlueprint<S, E>? findState(S id);
  MachineBlueprint<S, E> replaceState(S id, BasicBlueprint<S, E> Function(BasicBlueprint<S, E>) transform);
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
## Class: `ParallelBlueprint`
### Constructors
```dart
  ParallelBlueprint({required S id, List<BasicBlueprint<S, E>> children, void Function()? entry, Future<void> Function(CancellationToken)? doActivity, void Function()? exit, Map<E, TransitionBlueprint<S, E>>? on, Set<E> defer, List<CompletionBlueprint<S, E>>? completion, List<AfterBlueprint<S, E>>? after});
```
### Fields
```dart
  List<AfterBlueprint<S, E>>? after;
  List<BasicBlueprint<S, E>> children;
  List<CompletionBlueprint<S, E>>? completion;
  Set<E> defer;
  Future<void> Function(CancellationToken)? doActivity;
  void Function()? entry;
  void Function()? exit;
  Map<E, TransitionBlueprint<S, E>>? on;
```
## Extension: `ParallelBlueprintX` on `ParallelBlueprint<S, E>`
### Methods
```dart
  ParallelBlueprint<S, E> copyWith({S? id, Set<E>? defer, List<BasicBlueprint<S, E>>? children, ({Map<E, TransitionBlueprint<S, E>>? to})? on, ({List<CompletionBlueprint<S, E>>? to})? completion, ({List<AfterBlueprint<S, E>>? to})? after, ({void Function()? to})? entry, ({Future<void> Function(CancellationToken)? to})? doActivity, ({void Function()? to})? exit});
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
`composite, parallel, choice, junction, fork, join, finish, terminate`
### Fields
```dart
  List<StateType> values;
```
## Extension: `StateTypeExtension` on `HsmState<S, E>`
### Fields / Accessors
```dart
  StateType get type;
```
## Class: `TerminateBlueprint`
### Constructors
```dart
  TerminateBlueprint({required S id});
```
## Class: `TransitionBlueprint`
### Constructors
```dart
  factory TransitionBlueprint.any(List<TransitionBlueprint<S, E>> targets);
  TransitionBlueprint({S? target, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
  TransitionBlueprint.to({S? target, bool Function(E?, Object?)? guard, void Function(E?, Object?)? action, TransitionKind kind, HistoryType history});
```
### Fields
```dart
  void Function(E?, Object?)? action;
  bool Function(E?, Object?)? guard;
  HistoryType history;
  TransitionKind kind;
  S? target;
  Iterable<TransitionBlueprint<S, E>> transitions;
```
## Extension: `TransitionBlueprintX` on `TransitionBlueprint<S, E>`
### Methods
```dart
  TransitionBlueprint<S, E> copyWith({({S? to})? target, ({bool Function(E?, Object?)? to})? guard, ({void Function(E?, Object?)? to})? action, TransitionKind? kind, HistoryType? history});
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
  String encode(MachineBlueprint<S, E> blueprint);
```
## Extension: `PlantUmlExtension` on `MachineBlueprint<S, E>`
### Methods
```dart
  String toPlantUml({String? direction, List<String> skinparams, ParallelSeparator parallelSeparator});
```
