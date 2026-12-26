part of 'machine.dart';

/// Serializes a hierarchical state machine for storage.
final class Serializer<S, E> {
  /// Creates a [Serializer] for encoding and decoding [Machine] snapshots.
  const Serializer();

  /// Serializes [hsm] to a string for offline storage.
  ///
  /// Throws a [StateError] if [hsm] is not currently running (either before or
  /// after waiting for [Machine.settled]).
  ///
  /// State IDs ([S]), events ([E]), and event payload data are not known to
  /// this library and require "toJson()" functions to serialize.
  Future<String> encode(Machine<S, E> hsm) async {
    if (!hsm.isRunning) {
      throw StateError(
        hsm._lifecycle == .unstarted
            ? 'Cannot encode machine "${hsm.name}" before start() or '
                  'Serializer.decode() has been called.'
            : 'Cannot encode machine "${hsm.name}" after it has stopped or '
                  'terminated.',
      );
    }
    // Wait for queued events and transitions to finish so the snapshot
    // captures a consistent resting state.
    await hsm.settled;
    if (!hsm.isRunning) {
      throw StateError(
        'Cannot encode machine "${hsm.name}" because it stopped or terminated '
        'while waiting to settle.',
      );
    }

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

    if (state is JoinState<S, E>) {
      _encodeJoinArrivals(state, map);
      return map;
    }

    if (state is! State<S, E>) return map;

    _encodeStateDeferrals(state, eventPool, map);

    if (state._regionCompleted && state._active is! FinalState<S, E>) {
      map['completed'] = true;
    }

    if (state is ParallelState<S, E>) {
      _encodeExitPointArrivals(state, map);
    } else {
      if (state._active case BaseState<S, E> active) {
        map['activeId'] = active.id;
      }

      if (state._history case BaseState<S, E> history) {
        map['historyId'] = history.id;
      }
    }

    return map;
  }

  void _encodeExitPointArrivals(
    ParallelState<S, E> state,
    Map<String, Object?> map,
  ) {
    Map<String, List<S>>? arrivals;
    for (final exitPoint in state._exitPoints.values) {
      if (!exitPoint.isSynchronizing || exitPoint._arrivedRegions.isEmpty) {
        continue;
      }
      final arrivedIds = [for (final r in exitPoint._arrivedRegions) r.id]
        ..sort((a, b) => '$a'.compareTo('$b'));
      (arrivals ??= {})[exitPoint.storageKey] = arrivedIds;
    }
    if (arrivals != null) {
      map['exitPointArrivals'] = arrivals;
    }
  }

  void _encodeJoinArrivals(JoinState<S, E> state, Map<String, Object?> map) {
    if (state._arrived.isEmpty) return;
    final arrivedIds = [for (final s in state._arrived) s.id]
      ..sort((a, b) => '$a'.compareTo('$b'));
    map['arrived'] = arrivedIds;
  }

  void _encodeStateDeferrals(
    State<S, E> state,
    Map<int, EventData<E>> eventPool,
    Map<String, Object?> map,
  ) {
    if (state.deferredQueue.isEmpty) return;
    final deferrals = <int>[];
    for (final deferral in state.deferredQueue) {
      deferrals.add(deferral.id);
      eventPool[deferral.id] ??= deferral;
    }
    map['deferrals'] = deferrals;
  }

  // Computes a deterministic SHA-1 digest over the machine name, sorted state
  // IDs, parent IDs, types, and each state's sorted deferred event set,
  // separated by NUL bytes and terminated per state with 0x01 so structural
  // changes (including reparenting) are caught during decode.
  String _calculateFingerprint(Machine<S, E> hsm) =>
      _computeFingerprint(hsm, includeStructure: true);

  // Reproduces the legacy v2.4.0 SHA-1 digest (omitting parent IDs and the
  // 0x01 per-state terminator) so snapshots created before 3.0.0 still decode
  // with ignoreFingerPrint: false.
  String _calculateLegacyFingerprint(Machine<S, E> hsm) =>
      _computeFingerprint(hsm, includeStructure: false);

  String _computeFingerprint(
    Machine<S, E> hsm, {
    required bool includeStructure,
  }) {
    final output = AccumulatorSink<Digest>();
    final fingerprint = sha1.startChunkedConversion(output);

    fingerprint.add(utf8.encode(hsm.name));
    fingerprint.add(const [0x0]);

    for (final child in _sortedStates(hsm)) {
      fingerprint.add(utf8.encode('${child.id}'));
      fingerprint.add(const [0x0]);
      if (includeStructure) {
        fingerprint.add(utf8.encode('${child.parent?.id ?? ''}'));
        fingerprint.add(const [0x0]);
      }
      fingerprint.add(utf8.encode('${child.type}'));
      fingerprint.add(const [0x0]);
      if (child case State<S, E> composite) {
        _hashDeferredEvents(composite, fingerprint);
        if (includeStructure && composite is ParallelState<S, E>) {
          _hashSynchronizingExitPoints(composite, fingerprint);
        }
      }
      if (includeStructure) {
        fingerprint.add(const [0x1]);
      }
    }

    fingerprint.close();
    return '${output.events.first}';
  }

  void _hashSynchronizingExitPoints(
    ParallelState<S, E> parallel,
    ByteConversionSink fingerprint,
  ) {
    final syncExits = [
      for (final exitPoint in parallel._exitPoints.values)
        if (exitPoint.isSynchronizing) exitPoint,
    ]..sort((a, b) => a.storageKey.compareTo(b.storageKey));
    if (syncExits.isEmpty) return;
    fingerprint.add(const [0x2]);
    for (final exitPoint in syncExits) {
      fingerprint.add(utf8.encode(exitPoint.storageKey));
      fingerprint.add(const [0x0]);
      final regionIds = [for (final r in exitPoint.requiredRegions) '${r.id}']
        ..sort();
      for (final id in regionIds) {
        fingerprint.add(utf8.encode(id));
        fingerprint.add(const [0x0]);
      }
      fingerprint.add(const [0x3]);
    }
  }

  void _hashDeferredEvents(State<S, E> state, ByteConversionSink fingerprint) {
    final deferredSet = [for (final event in state.deferEvents) '$event']
      ..sort();
    // Include deferred events because changing deferrals can leave serialized
    // events stuck in queues.
    for (final event in deferredSet) {
      fingerprint.add(utf8.encode(event));
      fingerprint.add(const [0x0]);
    }
  }

  /// Hydrates [source] into an unstarted [hsm] and starts it running.
  ///
  /// Throws a [StateError] if [hsm] is already running or has been stopped or
  /// terminated. Stopped machines cannot be rehydrated; compile a new [Machine]
  /// from the blueprint instead.
  ///
  /// Validates the definitions have not changed for the machine or throws a
  /// [FingerprintException]. Set [ignoreFingerPrint] to `true` to skip this
  /// check when adding compatible states.
  ///
  /// Throws a [FormatException] if the snapshot structure, event counter,
  /// deferral IDs, or parent-child state links are invalid.
  ///
  /// Provide [stateFactory], [eventFactory], and [dataFactory] to convert JSON
  /// values back into [S], [E], and event data types.
  Future<void> decode(
    Machine<S, E> hsm,
    String source, {
    bool ignoreFingerPrint = false,
    required S Function(Object) stateFactory,
    required E Function(Object) eventFactory,
    required Object? Function(Object) dataFactory,
  }) async {
    // Decoding requires an unstarted machine; running or stopped machines
    // cannot be rehydrated in place.
    if (hsm._lifecycle != .unstarted) {
      throw StateError(
        hsm.isRunning
            ? 'Cannot decode into a running machine "${hsm.name}"; compile a '
                  'fresh, unstarted Machine from the blueprint to restore a '
                  'snapshot.'
            : 'Cannot decode into a stopped machine "${hsm.name}"; compile a '
                  'fresh Machine from the blueprint to restore a snapshot.',
      );
    }

    final decoded = json.decode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Snapshot root must be a JSON object');
    }
    final snapshot = decoded;

    // 1. Verify the blueprint fingerprint synchronously before mutating state
    // so concurrent decode() or stop() calls cannot interleave across an await.
    if (!ignoreFingerPrint) {
      final currentFingerprint = _calculateFingerprint(hsm);
      final storedFingerprint = snapshot['fingerprint'];
      if (storedFingerprint is! String ||
          (storedFingerprint != currentFingerprint &&
              storedFingerprint != _calculateLegacyFingerprint(hsm))) {
        throw FingerprintException('$storedFingerprint', currentFingerprint);
      }
    }

    // 2. Hydrate the shared deferred event pool and validate the event counter
    // before restoring per-state references.
    final eventPool = _hydrateEventPool(
      snapshot['deferred'],
      eventFactory,
      dataFactory,
    );
    final nextEventId = _validateNextEventId(
      snapshot['nextEventId'],
      eventPool,
    );

    // 3. Restore active flags, child/history pointers, and deferred queues,
    // backfill v2.x ParallelState flags, and validate active-tree consistency.
    // Roll back partial mutations if restoration fails so the unstarted
    // machine stays clean for fallback start().
    try {
      hsm._nextEventDataId = nextEventId;
      final explicitInactive = _restoreStates(
        hsm,
        snapshot['states'],
        eventPool,
        stateFactory,
      );
      _backfillParallelActiveFlags(hsm, explicitInactive);
      _validateRestoredTree(hsm);
    } catch (_) {
      hsm._nextEventDataId = 0;
      hsm._clearRuntimeState();
      rethrow;
    }

    // 4. Mark running and fire onEnter callbacks top-down without running
    // initial transitions.
    _awaken(hsm);
  }

  int _validateNextEventId(
    Object? rawNextEventId,
    Map<int, EventData<E>> eventPool,
  ) {
    if (rawNextEventId is! int || rawNextEventId < 0) {
      throw const FormatException(
        'Snapshot "nextEventId" must be a non-negative int',
      );
    }
    for (final eventId in eventPool.keys) {
      if (eventId >= rawNextEventId) {
        throw FormatException(
          'Deferred event id "$eventId" must be less than nextEventId '
          '"$rawNextEventId"',
        );
      }
    }
    return rawNextEventId;
  }

  Map<int, EventData<E>> _hydrateEventPool(
    Object? deferred,
    E Function(Object) eventFactory,
    Object? Function(Object) dataFactory,
  ) {
    final eventPool = <int, EventData<E>>{};
    if (deferred == null) return eventPool;
    if (deferred is! List<Object?>) {
      throw const FormatException('Snapshot "deferred" must be a List');
    }

    for (final entry in deferred) {
      _hydrateDeferredEntry(entry, eventPool, eventFactory, dataFactory);
    }

    return eventPool;
  }

  void _hydrateDeferredEntry(
    Object? entry,
    Map<int, EventData<E>> eventPool,
    E Function(Object) eventFactory,
    Object? Function(Object) dataFactory,
  ) {
    if (entry case {
      'id': final int id,
      'event': final Object rawEvent,
      'data': final Object? data,
      'handled': final bool handled,
    }) {
      if (id < 0) {
        throw FormatException('Deferred event id "$id" cannot be negative');
      }
      if (eventPool.containsKey(id)) {
        throw FormatException('Duplicate deferred event id "$id"');
      }
      final hydrated = EventData<E>(
        eventFactory(rawEvent),
        data != null ? dataFactory(data) : null,
        id,
      ).._handled = handled;
      eventPool[id] = hydrated;
      return;
    }
    throw const FormatException('Malformed deferred event entry');
  }

  Set<State<S, E>> _restoreStates(
    Machine<S, E> hsm,
    Object? states,
    Map<int, EventData<E>> eventPool,
    S Function(Object) stateFactory,
  ) {
    if (states is! List<Object?>) {
      throw const FormatException('Snapshot "states" must be a List');
    }

    final seenStateIds = <S>{};
    final explicitInactive = <State<S, E>>{};
    for (final entry in states) {
      if (entry is! Map<String, Object?>) {
        throw const FormatException('Snapshot state entry must be an object');
      }
      _restoreState(
        hsm,
        entry,
        eventPool,
        stateFactory,
        seenStateIds,
        explicitInactive,
      );
    }
    return explicitInactive;
  }

  void _restoreState(
    Machine<S, E> hsm,
    Map<String, Object?> stateData,
    Map<int, EventData<E>> eventPool,
    S Function(Object) stateFactory,
    Set<S> seenStateIds,
    Set<State<S, E>> explicitInactive,
  ) {
    final rawId = stateData['id'];
    if (rawId == null) {
      throw const FormatException('Snapshot state entry is missing "id"');
    }
    final id = stateFactory(rawId);
    if (!seenStateIds.add(id)) {
      throw FormatException('Duplicate state entry for "$id"');
    }
    final state = hsm._states[id];
    if (state == null) {
      // This should never happen if the fingerprints matched.
      throw MissingStateError(id, id, 'unable to hydrate missing state');
    }
    if (state is! State<S, E>) {
      _restorePseudostate(hsm, state, stateData, stateFactory);
      return;
    }

    if (stateData['arrived'] != null) {
      throw FormatException(
        'Non-join state "${state.id}" cannot define arrived branches',
      );
    }

    _restoreStateFlags(state, stateData, explicitInactive);
    _restoreStateDeferrals(state, stateData, eventPool);

    // Ignore legacy activeId/historyId on ParallelState when decoding v2.x
    // snapshots so inactive ParallelStates cannot retain stale child links.
    if (state is ParallelState<S, E>) {
      _restoreExitPointArrivals(
        hsm,
        state,
        stateData['exitPointArrivals'],
        stateFactory,
      );
      return;
    }

    if (stateData['exitPointArrivals'] != null) {
      throw FormatException(
        'Non-parallel state "${state.id}" cannot define exitPointArrivals',
      );
    }

    _restoreChildLinks(hsm, state, stateData, stateFactory);
  }

  void _restorePseudostate(
    Machine<S, E> hsm,
    BaseState<S, E> state,
    Map<String, Object?> stateData,
    S Function(Object) stateFactory,
  ) {
    final rawActive = stateData['active'];
    if (rawActive != null && rawActive != false) {
      throw FormatException('Pseudostate "${state.id}" cannot be active');
    }
    final rawCompleted = stateData['completed'];
    if (rawCompleted != null && rawCompleted != false) {
      throw FormatException(
        'Pseudostate "${state.id}" cannot be marked completed',
      );
    }
    if (stateData['activeId'] != null ||
        stateData['historyId'] != null ||
        stateData['deferrals'] != null ||
        stateData['exitPointArrivals'] != null) {
      throw FormatException(
        'Pseudostate "${state.id}" cannot define child links, deferrals, '
        'or exitPointArrivals',
      );
    }
    if (state is JoinState<S, E>) {
      _restoreJoinArrivals(hsm, state, stateData['arrived'], stateFactory);
    } else if (stateData['arrived'] != null) {
      throw FormatException(
        'Non-join state "${state.id}" cannot define arrived branches',
      );
    }
  }

  void _restoreStateFlags(
    State<S, E> state,
    Map<String, Object?> stateData,
    Set<State<S, E>> explicitInactive,
  ) {
    final rawActive = stateData['active'];
    if (rawActive != null && rawActive is! bool) {
      throw FormatException('Invalid "active" flag for ${state.id}');
    }
    if (rawActive == false) {
      explicitInactive.add(state);
    }
    state.isActive = rawActive == true;

    final rawCompleted = stateData['completed'];
    if (rawCompleted != null && rawCompleted is! bool) {
      throw FormatException('Invalid "completed" flag for ${state.id}');
    }
    state._regionCompleted = rawCompleted == true;
  }

  void _restoreStateDeferrals(
    State<S, E> state,
    Map<String, Object?> stateData,
    Map<int, EventData<E>> eventPool,
  ) {
    if (state is FinalState<S, E>) {
      if (stateData['deferrals'] != null) {
        throw FormatException(
          'Final state "${state.id}" cannot have deferred events',
        );
      }
      return;
    }
    _restoreDeferrals(state, stateData['deferrals'], eventPool);
  }

  void _restoreExitPointArrivals(
    Machine<S, E> hsm,
    ParallelState<S, E> parallel,
    Object? rawArrivals,
    S Function(Object) stateFactory,
  ) {
    if (rawArrivals == null) return;
    if (rawArrivals is! Map<String, Object?>) {
      throw FormatException(
        'Invalid "exitPointArrivals" map for parallel state "${parallel.id}"',
      );
    }
    final byKey = <String, ExitPointState<S, E>>{
      for (final exitPoint in parallel._exitPoints.values)
        if (exitPoint.isSynchronizing) exitPoint.storageKey: exitPoint,
    };
    for (final MapEntry(key: portKey, value: rawIds) in rawArrivals.entries) {
      final exitPoint = byKey[portKey];
      if (exitPoint == null) {
        throw FormatException(
          'Unknown exitPoint "$portKey" in exitPointArrivals of '
          '"${parallel.id}"',
        );
      }
      _restoreExitPointRegions(hsm, exitPoint, rawIds, stateFactory);
    }
  }

  void _restoreExitPointRegions(
    Machine<S, E> hsm,
    ExitPointState<S, E> exitPoint,
    Object? rawArrived,
    S Function(Object) stateFactory,
  ) {
    if (rawArrived is! List<Object?>) {
      throw FormatException(
        'Invalid arrived region list for exitPoint "$exitPoint"',
      );
    }
    for (final rawId in rawArrived) {
      if (rawId == null) {
        throw FormatException('Null arrived region id for "$exitPoint"');
      }
      final regionId = stateFactory(rawId);
      final region = hsm._states[regionId];
      if (region is! State<S, E> ||
          !exitPoint.requiredRegions.contains(region)) {
        throw FormatException(
          'Arrived region "$regionId" is not a required region of "$exitPoint"',
        );
      }
      if (!exitPoint._arrivedRegions.add(region)) {
        throw FormatException(
          'Duplicate arrived region "$regionId" for "$exitPoint"',
        );
      }
    }
    if (exitPoint._arrivedRegions.length >= exitPoint.requiredRegions.length) {
      throw FormatException(
        'ExitPoint "$exitPoint" cannot serialize all required regions as '
        'arrived',
      );
    }
  }

  void _restoreChildLinks(
    Machine<S, E> hsm,
    State<S, E> state,
    Map<String, Object?> stateData,
    S Function(Object) stateFactory,
  ) {
    if (stateData['activeId'] case final Object rawActiveId) {
      state._active = _resolveDirectChild(
        hsm,
        state,
        stateFactory(rawActiveId),
        'activeId',
      );
    }

    if (stateData['historyId'] case final Object rawHistoryId) {
      final historyState = _resolveDirectChild(
        hsm,
        state,
        stateFactory(rawHistoryId),
        'historyId',
      );
      if (historyState is FinalState<S, E>) {
        throw FormatException(
          'Invalid historyId "${historyState.id}" for ${state.id}: '
          'FinalState cannot be recorded as history',
        );
      }
      state._history = historyState;
    }
  }

  void _restoreJoinArrivals(
    Machine<S, E> hsm,
    JoinState<S, E> join,
    Object? rawArrived,
    S Function(Object) stateFactory,
  ) {
    if (rawArrived == null) return;
    if (rawArrived is! List<Object?>) {
      throw FormatException('Invalid "arrived" list for join "${join.id}"');
    }
    for (final rawSourceId in rawArrived) {
      if (rawSourceId == null) {
        throw FormatException('Null arrived source id for join "${join.id}"');
      }
      final sourceId = stateFactory(rawSourceId);
      final source = hsm._states[sourceId];
      if (source == null || !join.incomingSources.contains(source)) {
        throw FormatException(
          'Arrived source "$sourceId" is not an incoming source of join '
          '"${join.id}"',
        );
      }
      if (!join._arrived.add(source)) {
        throw FormatException(
          'Duplicate arrived source "$sourceId" for join "${join.id}"',
        );
      }
    }
    if (join._arrived.length >= join.incomingSources.length) {
      throw FormatException(
        'Join "${join.id}" cannot serialize all incoming branches as arrived',
      );
    }
  }

  void _restoreDeferrals(
    State<S, E> state,
    Object? rawDeferrals,
    Map<int, EventData<E>> eventPool,
  ) {
    if (rawDeferrals == null) return;
    if (rawDeferrals is! List<Object?>) {
      throw FormatException('Invalid "deferrals" list for ${state.id}');
    }
    state.deferredQueue.clear();
    for (final rawEventId in rawDeferrals) {
      if (rawEventId is! int) {
        throw FormatException(
          'Invalid deferral id "$rawEventId" for ${state.id}',
        );
      }
      final event = eventPool[rawEventId];
      if (event == null) {
        throw FormatException(
          'Missing deferred event "$rawEventId" for ${state.id}',
        );
      }
      state.deferredQueue.add(event);
    }
  }

  void _backfillParallelActiveFlags(
    Machine<S, E> hsm,
    Set<State<S, E>> explicitInactive,
  ) {
    // Backwards compatibility: v2.x ParallelState._enter did not set isActive,
    // so snapshots saved inside a ParallelState may omit "active": true on it.
    // Only backfill omitted flags; never overwrite explicit "active": false.
    for (final state in hsm._states.values) {
      if (!state.isActive) continue;
      if (state is State<S, E> &&
          state._active is ParallelState<S, E> &&
          !explicitInactive.contains(state._active)) {
        state._active!.isActive = true;
      }
      for (var p = state.parent; p != null; p = p.parent) {
        if (p is ParallelState<S, E> && !explicitInactive.contains(p)) {
          p.isActive = true;
        }
      }
    }
  }

  void _validateRestoredTree(Machine<S, E> hsm) {
    if (!hsm._root.isActive) {
      throw FormatException(
        'Snapshot root state "${hsm._root.id}" must be active',
      );
    }
    final arrivedRegionsByParallel =
        <ParallelState<S, E>, Map<State<S, E>, BaseState<S, E>>>{};
    for (final state in hsm._states.values) {
      if (state is State<S, E>) {
        _validateRestoredState(state);
        if (state is ParallelState<S, E>) {
          _validateRestoredExitPoints(state, arrivedRegionsByParallel);
        }
      } else if (state is JoinState<S, E>) {
        _validateRestoredJoin(state, arrivedRegionsByParallel);
      }
    }
  }

  void _validateRestoredExitPoints(
    ParallelState<S, E> parallel,
    Map<ParallelState<S, E>, Map<State<S, E>, BaseState<S, E>>>
    arrivedRegionsByParallel,
  ) {
    for (final exitPoint in parallel._exitPoints.values) {
      if (exitPoint._arrivedRegions.isEmpty) continue;
      if (!parallel.isActive) {
        throw FormatException(
          'ExitPoint "$exitPoint" has arrived regions while "${parallel.id}" '
          'is inactive',
        );
      }
      if (parallel._regionCompleted || _hasEnclosingJoinArrival(parallel)) {
        throw FormatException(
          'ExitPoint "$exitPoint" cannot have arrived regions while '
          '"${parallel.id}" is completed or arrived at an enclosing barrier',
        );
      }
      final arrivedRegions = arrivedRegionsByParallel.putIfAbsent(
        parallel,
        () => {},
      );
      for (final region in exitPoint._arrivedRegions) {
        _validateExitPointArrivedRegion(exitPoint, region, arrivedRegions);
      }
    }
  }

  void _validateExitPointArrivedRegion(
    ExitPointState<S, E> exitPoint,
    State<S, E> region,
    Map<State<S, E>, BaseState<S, E>> arrivedRegions,
  ) {
    final existing = arrivedRegions[region];
    if (existing != null) {
      throw FormatException(
        'Region "${region.id}" cannot be arrived at multiple barriers '
        '("$existing" and "$exitPoint")',
      );
    }
    arrivedRegions[region] = exitPoint;
    if (region._regionCompleted) {
      throw FormatException(
        'Arrived region "${region.id}" of "$exitPoint" cannot be marked '
        'completed',
      );
    }
    if (region.isSimple && region.isActive) {
      throw FormatException(
        'Arrived leaf region "${region.id}" of "$exitPoint" cannot be active',
      );
    }
    if (region._active != null || region._children.any((c) => c.isActive)) {
      throw FormatException(
        'Arrived region "${region.id}" of "$exitPoint" cannot have active '
        'children',
      );
    }
  }

  void _validateRestoredState(State<S, E> state) {
    if (!state.isActive) {
      _validateInactiveState(state);
    } else if (state.parent != null && !state.parent!.isActive) {
      throw FormatException(
        'Active state "${state.id}" has inactive parent "${state.parent!.id}"',
      );
    }
    if (state is ParallelState<S, E>) {
      _validateRestoredParallel(state);
      return;
    }
    if (state._regionCompleted &&
        (state is FinalState<S, E> ||
            (state.isSimple && state.parent is! ParallelState<S, E>))) {
      throw FormatException(
        'Simple state "${state.id}" cannot be marked completed',
      );
    }

    final activeChild = _findSoleActiveChild(state);
    if (!identical(state._active, activeChild)) {
      throw FormatException(
        'State "${state.id}" has inconsistent activeId "${state._active?.id}"',
      );
    }
    if (state.isActive &&
        state._regionCompleted &&
        activeChild != null &&
        activeChild is! FinalState<S, E>) {
      throw FormatException(
        'Active composite state "${state.id}" cannot be completed while '
        'non-final child "${activeChild.id}" is active',
      );
    }
  }

  void _validateInactiveState(State<S, E> state) {
    if (state._regionCompleted) {
      throw FormatException(
        'Inactive state "${state.id}" cannot be marked completed',
      );
    }
    if (state.deferredQueue.isNotEmpty) {
      throw FormatException(
        'Inactive state "${state.id}" cannot have deferred events',
      );
    }
  }

  void _validateRestoredParallel(ParallelState<S, E> state) {
    if (!state.isActive) return;
    if (state._regionCompleted) {
      if (state.parent is! ParallelState<S, E> ||
          state._children.any((child) => child.isActive)) {
        throw FormatException(
          'Parallel state "${state.id}" cannot be marked completed unless it '
          'is a completed region of an enclosing parallel state with inactive '
          'children',
        );
      }
      return;
    }
    if (_hasEnclosingJoinArrival(state)) {
      if (state._children.any((child) => child.isActive)) {
        throw FormatException(
          'Parallel state "${state.id}" cannot have active children while a '
          'descendant is arrived at an enclosing join',
        );
      }
      return;
    }
    for (final child in state._children) {
      if (!child.isActive && !state._isArrivedAtBarrier(child)) {
        throw FormatException(
          'Active parallel state "${state.id}" has inactive region '
          '"${child.id}" without a join arrival',
        );
      }
    }
  }

  bool _hasEnclosingJoinArrival(ParallelState<S, E> state) {
    for (var anc = state.parent; anc != null; anc = anc.parent) {
      if (anc is ParallelState<S, E>) {
        if (anc._joins.any(
          (join) => join._arrived.any((source) => source.isDescendantOf(state)),
        )) {
          return true;
        }
        final region = state.path[anc.path.length] as State<S, E>;
        if (anc._exitPoints.values.any(
          (exitPoint) => exitPoint._arrivedRegions.contains(region),
        )) {
          return true;
        }
      }
    }
    return false;
  }

  State<S, E>? _findSoleActiveChild(State<S, E> state) {
    State<S, E>? activeChild;
    for (final child in state._children) {
      if (!child.isActive) continue;
      if (activeChild != null) {
        throw FormatException(
          'Composite state "${state.id}" has multiple active children',
        );
      }
      activeChild = child;
    }
    return activeChild;
  }

  void _validateRestoredJoin(
    JoinState<S, E> join,
    Map<ParallelState<S, E>, Map<State<S, E>, BaseState<S, E>>>
    arrivedRegionsByParallel,
  ) {
    if (join._arrived.isEmpty) return;
    final sourceParallel = join.sourceParallel;
    if (!sourceParallel.isActive) {
      throw FormatException(
        'Join "${join.id}" has arrived branches while source parallel '
        '"${sourceParallel.id}" is inactive',
      );
    }
    if (sourceParallel._regionCompleted ||
        _hasEnclosingJoinArrival(sourceParallel)) {
      throw FormatException(
        'Join "${join.id}" cannot have arrived branches while source parallel '
        '"${sourceParallel.id}" is completed or arrived at an enclosing join',
      );
    }
    final arrivedRegions = arrivedRegionsByParallel.putIfAbsent(
      sourceParallel,
      () => {},
    );
    final regionIndex = sourceParallel.path.length;
    for (final source in join._arrived) {
      _validateJoinArrival(join, source, regionIndex, arrivedRegions);
    }
  }

  void _validateJoinArrival(
    JoinState<S, E> join,
    BaseState<S, E> source,
    int regionIndex,
    Map<State<S, E>, BaseState<S, E>> arrivedRegions,
  ) {
    if (source.isActive) {
      throw FormatException(
        'Arrived source "${source.id}" of join "${join.id}" cannot be active',
      );
    }
    final region = source.path[regionIndex] as State<S, E>;
    final existingJoin = arrivedRegions[region];
    if (existingJoin != null) {
      throw FormatException(
        'Region "${region.id}" cannot be arrived at multiple joins '
        '("${existingJoin.id}" and "${join.id}")',
      );
    }
    arrivedRegions[region] = join;
    if (region._regionCompleted) {
      throw FormatException(
        'Arrived region "${region.id}" of join "${join.id}" cannot be marked '
        'completed',
      );
    }
    if (identical(source, region)) return;
    if (!region.isActive ||
        region._active != null ||
        region._children.any((child) => child.isActive)) {
      throw FormatException(
        'Region "${region.id}" for arrived source "${source.id}" of join '
        '"${join.id}" cannot have active children',
      );
    }
  }

  List<State<S, E>> _collectActiveStatesBfs(Machine<S, E> hsm) {
    final activeStates = <State<S, E>>[];
    if (!hsm._root.isActive) return activeStates;

    final queue = Queue<State<S, E>>()..add(hsm._root);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      activeStates.add(current);
      for (final child in current._children) {
        if (child.isActive) {
          queue.add(child);
        }
      }
    }
    return activeStates;
  }

  State<S, E> _resolveDirectChild(
    Machine<S, E> hsm,
    State<S, E> parent,
    S childId,
    String field,
  ) {
    final child = hsm._states[childId];
    if (child is! State<S, E> || !identical(child.parent, parent)) {
      throw FormatException('Invalid $field "$childId" for ${parent.id}');
    }
    return child;
  }

  void _awaken(Machine<S, E> hsm) {
    // Mark the machine running without calling _enter(), which would trigger
    // initial transitions and overwrite the restored active tree.
    hsm._lifecycle = .running;

    // Collect active states top-down in BFS declaration order so onEnter runs
    // parent-before-child and preserves parallel region declaration order.
    final activeStates = _collectActiveStatesBfs(hsm);

    // Snapshot and clear active markers before running callbacks so stop()
    // inside a parent's onEnter only exits states whose onEnter actually ran.
    final activeChildren = {
      for (final state in activeStates) state: state._active,
    };
    for (final state in activeStates) {
      state.isActive = false;
      state._active = null;
    }

    // Hold the event lock during awakening so re-entrant handle() calls from
    // onEnter wait until all restored states finish awakening, then drain FIFO.
    hsm._runWithEventLock(() {
      for (final state in activeStates) {
        // Stop awakening deeper states if an onEnter callback called stop().
        if (!hsm.isRunning) break;
        _awakenState(hsm, state, activeChildren);
      }

      if (hsm.isRunning) {
        hsm.observer.onMachineStarted(hsm);
      }
    });
  }

  void _awakenState(
    Machine<S, E> hsm,
    State<S, E> state,
    Map<State<S, E>, State<S, E>?> activeChildren,
  ) {
    state.isActive = true;
    state._stateGeneration++;
    state._activityCompleted = state.onActivity == null;
    if (state.parent case final State<S, E> parent
        when activeChildren[parent] == state) {
      parent._active = state;
    }
    hsm._notifyStateEnter(state);
    state.onEnter?.call();
    if (state.isActive && hsm.isRunning) {
      state._startActivity();
    }
    if (state.isActive && hsm.isRunning) {
      state._startTimers();
    }
  }
}

/// Thrown when fingerprints of serialized machines and new blueprints do
/// not match.
final class FingerprintException implements Exception {
  /// The fingerprint at rest.
  final String stored;

  /// The fingerprint of the machine.
  final String calculated;

  /// Thrown when fingerprints of serialized machines and new blueprints do
  /// not match.
  const FingerprintException(this.stored, this.calculated);

  @override
  String toString() =>
      'FingerprintException: stored fingerprint ($stored) does not match '
      'machine fingerprint ($calculated). The blueprint structure (name, '
      'states, parents, types, or deferrals) changed since encoding; pass '
      'ignoreFingerPrint: true to migrate if compatible.';
}
