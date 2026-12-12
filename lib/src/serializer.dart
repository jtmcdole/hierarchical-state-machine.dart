part of 'machine.dart';

/// Serializes a hierarchical state machine for storage.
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

    final output = AccumulatorSink<Digest>();
    final fingerprint = sha1.startChunkedConversion(output);

    final eventPool = <int, EventData<E>>{};

    fingerprint.add(utf8.encode(hsm.name));
    fingerprint.add([0x0]);

    final snapshot = <String, Object?>{
      'name': hsm.name,
      'nextEventId': hsm._nextEventDataId,
    };

    final children = [...hsm._states.values]
      ..sort((a, b) => a.id.toString().compareTo(b.id.toString()));

    snapshot['states'] = [
      for (var child in children)
        _encoderVisitState(child, eventPool, fingerprint),
    ];

    snapshot['deferred'] = [
      for (final e in eventPool.values)
        {'id': e.id, 'event': e.event, 'data': e.data, 'handled': e.handled},
    ];

    fingerprint.close();
    snapshot['fingerprint'] = output.events.first.toString();

    return json.encode(snapshot);
  }

  Map<String, Object?> _encoderVisitState(
    BaseState<S, E> state,
    Map<int, EventData<E>> eventPool,
    ByteConversionSink fingerprint,
  ) {
    fingerprint.add(utf8.encode('${state.id}'));
    fingerprint.add([0x0]);
    fingerprint.add(utf8.encode('${state.type}'));
    fingerprint.add([0x0]);
    final map = <String, Object?>{
      'id': state.id,
      if (state.isActive) 'active': true,
    };

    if (state case State<S, E> composite) {
      final deferredSet = [for (final event in composite.deferEvents) '$event']
        ..sort();
      // I'm adding the deferred events set because changing the deferred queue
      // could cause serious issues with stuck events if an event removed.
      for (final event in deferredSet) {
        fingerprint.add(utf8.encode(event));
        fingerprint.add([0x0]);
      }

      if (composite.deferredQueue.isNotEmpty) {
        final deferrals = <int>[];
        for (var deferral in composite.deferredQueue) {
          deferrals.add(deferral.id);
          eventPool[deferral.id] ??= deferral;
        }
        map['deferrals'] = deferrals;
      }

      if (composite._active case BaseState<S, E> active) {
        map['activeId'] = active.id;
      }

      if (composite._history case BaseState<S, E> history) {
        map['historyId'] = history.id;
      }
    }

    return map;
  }

  Future<String> _calculateFingerprint(Machine<S, E> hsm) async {
    final output = AccumulatorSink<Digest>();
    final fingerprint = sha1.startChunkedConversion(output);

    // Replicate the exact preamble from encode
    fingerprint.add(utf8.encode(hsm.name));
    fingerprint.add([0x0]);

    // Sort and visit states exactly as encode does
    final children = [...hsm._states.values]
      ..sort((a, b) => a.id.toString().compareTo(b.id.toString()));

    for (var child in children) {
      fingerprint.add(utf8.encode('${child.id}'));
      fingerprint.add([0x0]);
      fingerprint.add(utf8.encode('${child.type}'));
      fingerprint.add([0x0]);
      if (child case State<S, E> composite) {
        final deferredSet = [
          for (final event in composite.deferEvents) '$event',
        ]..sort();
        // I'm adding the deferred events set because changing the deferred queue
        // could cause serious issues with stuck events if an event removed.
        for (final event in deferredSet) {
          fingerprint.add(utf8.encode(event));
          fingerprint.add([0x0]);
        }
      }
    }

    fingerprint.close();
    return output.events.first.toString();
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
            ? 'The machine is currently running'
            : 'The machine has been stopped; compile a new Machine to decode',
      );
    }

    final snapshot = json.decode(source) as Map<String, Object?>;

    // 1. Integrity Check
    final currentFingerprint = await _calculateFingerprint(hsm);
    if (!ignoreFingerPrint) {
      if (snapshot['fingerprint'] case String storedFingerprint) {
        if (storedFingerprint != currentFingerprint) {
          throw FingerprintException(storedFingerprint, currentFingerprint);
        }
      } else {
        throw FingerprintException(
          '${snapshot['fingerprint']}',
          currentFingerprint,
        );
      }
    }

    // 2. Hydrate Event Pool
    final eventPool = <int, EventData<E>>{};
    if (snapshot['deferred'] case final List<Object?> differed) {
      for (var event in differed) {
        if (event case {
          'id': int id,
          'event': Object event,
          'data': Object? data,
          'handled': bool handled,
        }) {
          final hydrated = EventData<E>(
            eventFactory(event),
            data != null ? dataFactory(data) : data,
            id,
          ).._handled = handled;
          eventPool[id] = hydrated;
        }
      }
    }

    hsm._nextEventDataId = snapshot['nextEventId'] as int;

    // 3. Restore State Data
    if (snapshot['states'] case final List<Object?> states) {
      for (final entry in states) {
        if (entry is! Map<String, Object?>) continue;
        final stateData = entry.cast<String, Object?>();

        final id = stateFactory(stateData['id'] as Object);
        final state = hsm._states[id];
        if (state == null) {
          // This should never happy if the fingerprints matched...
          throw MissingStateError(id, id, 'unable to hydrate missing state');
        }

        if (state case State<S, E> composite) {
          composite.isActive = stateData['active'] == true;
          // Restore Deferred Queue
          if (stateData['deferrals'] case final List<Object?> ids) {
            state.deferredQueue.clear();
            for (final rawId in ids) {
              if (rawId is int) {
                if (eventPool[rawId] case var event?) {
                  state.deferredQueue.add(event);
                }
              }
            }
          }

          // Restore Pointers
          if (stateData['activeId'] != null) {
            final activeId = stateFactory(stateData['activeId'] as Object);
            state._active = hsm._states[activeId] as State<S, E>?;
          }
          if (stateData['historyId'] != null) {
            final historyId = stateFactory(stateData['historyId'] as Object);
            state._history = hsm._states[historyId] as State<S, E>?;
          }
        }
      }
    }

    _awaken(hsm);
  }

  void _awaken(Machine<S, E> hsm) {
    // Mark the machine running without calling _enter(), which would trigger
    // initial transitions and overwrite the restored active tree.
    hsm._lifecycle = .running;

    // Backwards compatibility: v2.x ParallelState._enter did not set isActive,
    // so snapshots saved inside a ParallelState may omit "active": true on it.
    for (final state in hsm._states.values) {
      if (state is State<S, E> && state._active is ParallelState<S, E>) {
        state._active!.isActive = true;
      }
      if (!state.isActive) continue;
      for (var p = state.parent; p != null; p = p.parent) {
        if (p is ParallelState<S, E>) p.isActive = true;
      }
    }

    // Sort active states shallowest-first so onEnter runs top-down across both
    // composite paths and parallel regions.
    final activeStates = [
      for (final state in hsm._states.values)
        if (state.isActive && state is State<S, E>) state,
    ]..sort((a, b) => a.path.length.compareTo(b.path.length));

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
        state.isActive = true;
        if (state.parent case final State<S, E> parent
            when activeChildren[parent] == state) {
          parent._active = state;
        }
        hsm.observer.onStateEnter(state);
        state.onEnter?.call();
      }

      if (hsm.isRunning) {
        hsm.observer.onMachineStarted(hsm);
      }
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
