part of 'machine.dart';

/// Serialize a hierarchical state machine for storage.
class Serializer<S, E> {
  /// Serializes [hsm] to a string for offline storage.
  ///
  /// This call waits for the machine to be settled.
  ///
  /// State IDs ([S]), events ([E]), and event payload data are not known to
  /// this library and require "toJson()" functions to serialize.
  Future<String> encode(Machine<S, E> hsm) async {
    // Ensure we're settled
    await hsm.settled;

    final eventPool = <int, EventData<E>>{};
    final states = [
      for (final child in _sortedStates(hsm))
        _encoderVisitState(child, eventPool),
    ];

    final snapshot = <String, Object?>{
      'name': hsm.name,
      'nextEventId': hsm._nextEventDataId,
      'states': states,
      'deferred': [
        for (final e in eventPool.values)
          {'id': e.id, 'event': e.event, 'data': e.data, 'handled': e.handled},
      ],
      'fingerprint': _calculateFingerprint(hsm),
    };

    return json.encode(snapshot);
  }

  List<BaseState<S, E>> _sortedStates(Machine<S, E> hsm) =>
      [...hsm._states.values]..sort((a, b) => '${a.id}'.compareTo('${b.id}'));

  Map<String, Object?> _encoderVisitState(
    BaseState<S, E> state,
    Map<int, EventData<E>> eventPool,
  ) {
    final map = <String, Object?>{
      'id': state.id,
      if (state.isActive) 'active': true,
    };

    if (state is! State<S, E>) return map;

    if (state.deferredQueue.isNotEmpty) {
      final deferrals = <int>[];
      for (final deferral in state.deferredQueue) {
        deferrals.add(deferral.id);
        eventPool[deferral.id] ??= deferral;
      }
      map['deferrals'] = deferrals;
    }

    if (state._active case BaseState<S, E> active) {
      map['activeId'] = active.id;
    }

    if (state._history case BaseState<S, E> history) {
      map['historyId'] = history.id;
    }

    return map;
  }

  String _calculateFingerprint(Machine<S, E> hsm) {
    final output = AccumulatorSink<Digest>();
    final fingerprint = sha1.startChunkedConversion(output);

    fingerprint.add(utf8.encode(hsm.name));
    fingerprint.add(const [0x0]);

    for (final child in _sortedStates(hsm)) {
      fingerprint.add(utf8.encode('${child.id}'));
      fingerprint.add(const [0x0]);
      fingerprint.add(utf8.encode('${child.type}'));
      fingerprint.add(const [0x0]);
      if (child case State<S, E> composite) {
        final deferredSet = [
          for (final event in composite.deferEvents) '$event',
        ]..sort();
        // Include deferred events because changing deferrals can leave
        // serialized events stuck in queues.
        for (final event in deferredSet) {
          fingerprint.add(utf8.encode(event));
          fingerprint.add(const [0x0]);
        }
      }
    }

    fingerprint.close();
    return '${output.events.first}';
  }

  /// Hydrates [source] into the non-running [hsm] and sets it running.
  ///
  /// Validates the definitions haven't changed for the machine or throws a
  /// [FingerprintException]. This could be harmless in the case you have added
  /// new states. To bypass this, set [ignoreFingerPrint] to true.
  ///
  /// State IDs ([S]), events ([E]), and event payload data are not known to
  /// this library and require providing [stateFactory], [eventFactory], and
  /// [dataFactory] to rehydrate them.
  Future<void> decode(
    Machine<S, E> hsm,
    String source, {
    bool ignoreFingerPrint = false,
    required S Function(Object) stateFactory,
    required E Function(Object) eventFactory,
    required Object? Function(Object) dataFactory,
  }) async {
    if (hsm.isRunning) throw StateError('The machine is currently running');

    final snapshot = json.decode(source) as Map<String, Object?>;

    if (!ignoreFingerPrint) {
      _verifyFingerprint(hsm, snapshot);
    }

    final eventPool = _hydrateEventPool(
      snapshot['deferred'],
      eventFactory,
      dataFactory,
    );

    hsm._nextEventDataId = snapshot['nextEventId'] as int;

    _restoreStates(hsm, snapshot['states'], eventPool, stateFactory);

    _awaken(hsm);
  }

  void _verifyFingerprint(Machine<S, E> hsm, Map<String, Object?> snapshot) {
    final current = _calculateFingerprint(hsm);
    final stored = snapshot['fingerprint'];
    if (stored is! String || stored != current) {
      throw FingerprintException('$stored', current);
    }
  }

  Map<int, EventData<E>> _hydrateEventPool(
    Object? deferred,
    E Function(Object) eventFactory,
    Object? Function(Object) dataFactory,
  ) {
    final eventPool = <int, EventData<E>>{};
    if (deferred is! List<Object?>) return eventPool;

    for (final entry in deferred) {
      if (entry case {
        'id': int id,
        'event': Object event,
        'data': Object? data,
        'handled': bool handled,
      }) {
        final hydrated = EventData<E>(
          eventFactory(event),
          data != null ? dataFactory(data) : null,
          id,
        ).._handled = handled;
        eventPool[id] = hydrated;
      }
    }

    return eventPool;
  }

  void _restoreStates(
    Machine<S, E> hsm,
    Object? states,
    Map<int, EventData<E>> eventPool,
    S Function(Object) stateFactory,
  ) {
    if (states is! List<Object?>) return;

    for (final entry in states) {
      if (entry case Map<String, Object?> stateData) {
        _restoreState(hsm, stateData, eventPool, stateFactory);
      }
    }
  }

  void _restoreState(
    Machine<S, E> hsm,
    Map<String, Object?> stateData,
    Map<int, EventData<E>> eventPool,
    S Function(Object) stateFactory,
  ) {
    final id = stateFactory(stateData['id'] as Object);
    final state = hsm._states[id];
    if (state == null) {
      // This should never happen if the fingerprints matched.
      throw MissingStateError(id, id, 'unable to hydrate missing state');
    }

    if (state is! State<S, E>) return;

    state.isActive = stateData['active'] == true;

    if (stateData['deferrals'] case final List<Object?> ids) {
      state.deferredQueue.clear();
      for (final rawId in ids) {
        if (rawId is int) {
          if (eventPool[rawId] case final event?) {
            state.deferredQueue.add(event);
          }
        }
      }
    }

    if (stateData['activeId'] case final Object activeRaw) {
      final activeId = stateFactory(activeRaw);
      state._active = hsm._states[activeId] as State<S, E>?;
    }

    if (stateData['historyId'] case final Object historyRaw) {
      final historyId = stateFactory(historyRaw);
      state._history = hsm._states[historyId] as State<S, E>?;
    }
  }

  void _awaken(Machine<S, E> hsm) {
    // We're starting the machine through a special path - calling "enter()"
    // would just corrupt the tree and trigger transitions.
    hsm._running = true;

    // Identify all active states and sort them by depth
    final activeStates = [
      for (final state in hsm._states.values)
        if (state.isActive && state is State<S, E>) state,
    ]..sort((a, b) => a.path.length.compareTo(b.path.length));

    hsm._runWithEventLock(() {
      // Trigger onEnter side-effects in top-down order
      // This handles both simple composite paths and parallel regions naturally
      for (final state in activeStates) {
        // call the observer.
        hsm.observer.onStateEnter(state);
        // call developer to handle any state initialization.
        state.onEnter?.call();
      }

      // we're now started.
      hsm.observer.onMachineStarted(hsm);
    });
  }
}

/// Thrown when fingerprints of serialized machines and new blueprints do
/// not match.
class FingerprintException implements Exception {
  /// The fingerprint at rest.
  String stored;

  /// The fingerprint of the machine.
  String calculated;

  /// Thrown when fingerprints of serialized machines and new blueprints do
  /// not match.
  FingerprintException(this.stored, this.calculated);

  @override
  String toString() =>
      'Fingerprint Exception: the stored fingerprint($stored) does not match the machine fingerprint($calculated)';
}
