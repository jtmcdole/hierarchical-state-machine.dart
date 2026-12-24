import 'dart:convert';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

enum _PortA { done }

enum _PortB { done, abort, fail }

void main() {
  group('Serializer orthogonal ExitPoint support', () {
    test('round-trips partial orthogonal ExitPoint arrivals without emitting '
        'border pseudostates in states JSON', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'SyncSerialize',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortB.abort: .to(target: 'idle')},
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'doneA': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'doneB': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'idle'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      expect(await m1.handle('doneA'), isTrue);

      final raw = await m1.serializer.encode(m1);
      final decoded = json.decode(raw) as Map<String, Object?>;
      final stateIds = [
        for (final s in decoded['states']! as List<Object?>)
          (s! as Map<String, Object?>)['id'],
      ];
      expect(stateIds, isNot(contains('p::exit(abort)')));

      final (m2, e2) = bp.compile();
      expect(e2, isEmpty);
      await m2!.serializer.decode(
        m2,
        raw,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(m2.getState('p')!.isActive, isTrue);
      expect(m2.getState('a1')!.isActive, isFalse);
      expect(m2.getState('b1')!.isActive, isTrue);

      expect(await m2.handle('doneB'), isTrue);
      expect(m2.getState('idle')!.isActive, isTrue);
    });

    test('distinguishes two enum types sharing the same value name on one '
        'ParallelState using runtimeType.name keys', () async {
      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                _PortA.done: .to(target: 'doneA'),
                _PortB.done: .to(target: 'doneB'),
              },
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {
                        'e1': .to(exit: _PortA.done),
                        'e2': .to(exit: _PortB.done),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {
                        'f1': .to(exit: _PortA.done),
                        'f2': .to(exit: _PortB.done),
                      },
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'doneA'),
            .composite(id: 'doneB'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      await m1.handle('e2');

      final encoded = await m1.serializer.encode(m1);
      final decodedMap = json.decode(encoded) as Map<String, Object?>;
      final pJson = (decodedMap['states']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((s) => s['id'] == 'p');
      final arrivals = pJson['exitPointArrivals']! as Map<String, Object?>;
      expect(arrivals.keys.single, contains('_PortB.done'));

      final (m2, _) = bp.compile();
      await m2!.serializer.decode(
        m2,
        encoded,
        stateFactory: (s) => '$s',
        eventFactory: (e) => '$e',
        dataFactory: (d) => d,
      );
      // Firing _PortA.done from r2 must NOT complete _PortB.done.
      await m2.handle('f1');
      expect(m2.getState('doneA')!.isActive, isFalse);
      expect(m2.getState('doneB')!.isActive, isFalse);
    });

    test(
      'preserves borderless fingerprints and detects synchronizing ExitPoint '
      'renames via FingerprintException',
      () async {
        MachineBlueprint<String, String> buildSync(_PortB port) =>
            MachineBlueprint<String, String>(
              name: 'SyncFP',
              root: .composite(
                id: 'root',
                initial: 'p',
                children: [
                  .parallel(
                    id: 'p',
                    exitPoints: {port: .to(target: 'done')},
                    children: [
                      .composite(
                        id: 'r1',
                        initial: 'a1',
                        children: [
                          .composite(
                            id: 'a1',
                            on: {'dA': .to(exit: port)},
                          ),
                        ],
                      ),
                      .composite(
                        id: 'r2',
                        initial: 'b1',
                        children: [
                          .composite(
                            id: 'b1',
                            on: {'dB': .to(exit: port)},
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(id: 'done'),
                ],
              ),
            );

        final (mAbort, _) = buildSync(_PortB.abort).compile();
        mAbort!.start();
        await mAbort.handle('dA');
        final snap = await mAbort.serializer.encode(mAbort);

        final (mFail, _) = buildSync(_PortB.fail).compile();
        await expectLater(
          mFail!.serializer.decode(
            mFail,
            snap,
            stateFactory: (s) => '$s',
            eventFactory: (e) => '$e',
            dataFactory: (d) => d,
          ),
          throwsA(isA<FingerprintException>()),
        );
      },
    );

    test('rejects malformed exitPointArrivals snapshots', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'BadArrivals',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortB.abort: .to(target: 'idle')},
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'doneA': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'doneB': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'idle'),
          ],
        ),
      );

      final (m1, _) = bp.compile();
      m1!.start();
      await m1.handle('doneA');
      final validJson =
          json.decode(await m1.serializer.encode(m1)) as Map<String, Object?>;

      Future<void> expectBadDecode(Map<String, Object?> mutated) async {
        final (m, _) = bp.compile();
        await expectLater(
          m!.serializer.decode(
            m,
            json.encode(mutated),
            ignoreFingerPrint: true,
            stateFactory: (v) => v as String,
            eventFactory: (v) => v as String,
            dataFactory: (v) => v,
          ),
          throwsA(isA<FormatException>()),
        );
      }

      // Unknown exitPoint name.
      final badPort =
          json.decode(json.encode(validJson)) as Map<String, Object?>;
      for (final s in badPort['states']! as List<Object?>) {
        final map = s! as Map<String, Object?>;
        if (map['id'] == 'p') {
          map['exitPointArrivals'] = {
            '_PortB.unknown': ['rA'],
          };
        }
      }
      await expectBadDecode(badPort);

      // Non-map exitPointArrivals.
      final badType =
          json.decode(json.encode(validJson)) as Map<String, Object?>;
      for (final s in badType['states']! as List<Object?>) {
        final map = s! as Map<String, Object?>;
        if (map['id'] == 'p') {
          map['exitPointArrivals'] = 'invalid';
        }
      }
      await expectBadDecode(badType);

      // exitPointArrivals on non-parallel state.
      final badNonParallel =
          json.decode(json.encode(validJson)) as Map<String, Object?>;
      for (final s in badNonParallel['states']! as List<Object?>) {
        final map = s! as Map<String, Object?>;
        if (map['id'] == 'idle') {
          map['exitPointArrivals'] = <String, Object?>{};
        }
      }
      await expectBadDecode(badNonParallel);
    });

    test('rejects active simple leaf region in exitPointArrivals', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'LeafRegionBarrier',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortB.abort: .to(target: 'idle')},
              children: [
                .composite(
                  id: 'rA',
                  on: {'doneA': .to(exit: _PortB.abort)},
                ),
                .composite(
                  id: 'rB',
                  on: {'doneB': .to(exit: _PortB.abort)},
                ),
              ],
            ),
            .composite(id: 'idle'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      await m1.handle('doneA');
      expect(m1.getState('rA')!.isActive, isFalse);

      final validRaw = await m1.serializer.encode(m1);

      // Valid snapshot round-trips cleanly.
      final (mValid, _) = bp.compile();
      await mValid!.serializer.decode(
        mValid,
        validRaw,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      await mValid.handle('doneB');
      expect(mValid.getState('idle')!.isActive, isTrue);

      // Corrupt snapshot marking arrived leaf region rA active must fail.
      final mutated = json.decode(validRaw) as Map<String, Object?>;
      for (final s in mutated['states']! as List<Object?>) {
        final map = s! as Map<String, Object?>;
        if (map['id'] == 'rA') {
          map['active'] = true;
        }
      }
      final (mBad, _) = bp.compile();
      await expectLater(
        mBad!.serializer.decode(
          mBad,
          json.encode(mutated),
          ignoreFingerPrint: true,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects exitPointArrivals on pseudostates', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'PseudoArrivals',
        root: .composite(
          id: 'root',
          initial: 's1',
          children: [
            .composite(
              id: 's1',
              on: {'go': .to(target: 'c')},
            ),
            .choice(
              id: 'c',
              defaultTransition: .to(target: 's2'),
            ),
            .composite(id: 's2'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      final decoded =
          json.decode(await m1.serializer.encode(m1)) as Map<String, Object?>;
      for (final s in decoded['states']! as List<Object?>) {
        final map = s! as Map<String, Object?>;
        if (map['id'] == 'c') {
          map['exitPointArrivals'] = <String, Object?>{};
        }
      }

      final (m2, _) = bp.compile();
      await expectLater(
        m2!.serializer.decode(
          m2,
          json.encode(decoded),
          ignoreFingerPrint: true,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('separates synchronizing ExitPoints in fingerprint with a terminator '
        'byte so distinct barrier topologies cannot collide', () async {
      // Region IDs are chosen so that without a per-exit-point terminator byte:
      // 1 barrier  (_PortA.done -> [A1, A2, _PortB.done, b1, b2]) and
      // 2 barriers (_PortA.done -> [A1, A2], _PortB.done -> [b1, b2])
      // would feed identical NUL-separated bytes into SHA-1.
      final singleBarrier = MachineBlueprint<String, String>(
        name: 'BarrierCollision',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                _PortA.done: .to(target: 'done'),
                _PortB.done: .to(target: 'done'),
              },
              children: [
                .composite(
                  id: 'A1',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'A2',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: '_PortB.done',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'b1',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'b2',
                  on: {'go': .to(exit: _PortA.done)},
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final twoBarriers = MachineBlueprint<String, String>(
        name: 'BarrierCollision',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                _PortA.done: .to(target: 'done'),
                _PortB.done: .to(target: 'done'),
              },
              children: [
                .composite(
                  id: 'A1',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'A2',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(id: '_PortB.done'),
                .composite(
                  id: 'b1',
                  on: {'go': .to(exit: _PortB.done)},
                ),
                .composite(
                  id: 'b2',
                  on: {'go': .to(exit: _PortB.done)},
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m1, e1) = singleBarrier.compile();
      final (m2, e2) = twoBarriers.compile();
      expect(e1, isEmpty);
      expect(e2, isEmpty);
      m1!.start();
      final snap = await m1.serializer.encode(m1);

      await expectLater(
        m2!.serializer.decode(
          m2,
          snap,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('rejects every corrupt exitPointArrivals invariant and round-trips '
        'nested ParallelState barriers (M9)', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'AllExitGuards',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                _PortA.done: .to(target: 'idle'),
                _PortB.abort: .to(target: 'idle'),
                _PortB.fail: .to(target: 'idle'),
              },
              on: {'leave': .to(target: 'idle')},
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {
                        'parkA': .to(exit: _PortA.done),
                        'abortA': .to(exit: _PortB.abort),
                        'failA': .to(exit: _PortB.fail),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {
                        'parkB': .to(exit: _PortA.done),
                        'abortB': .to(exit: _PortB.abort),
                      },
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'idle'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      await m1.handle('abortA');
      final parkedRaw = await m1.serializer.encode(m1);

      Map<String, Object?> cloneParked() =>
          json.decode(parkedRaw) as Map<String, Object?>;

      Map<String, Object?> stateEntry(Map<String, Object?> doc, String id) =>
          (doc['states']! as List<Object?>)
              .cast<Map<String, Object?>>()
              .firstWhere((s) => s['id'] == id);

      Future<void> expectCorrupt(
        Map<String, Object?> doc,
        String expectedMessage,
      ) async {
        final (m, _) = bp.compile();
        await expectLater(
          m!.serializer.decode(
            m,
            json.encode(doc),
            ignoreFingerPrint: true,
            stateFactory: (v) => '$v',
            eventFactory: (v) => '$v',
            dataFactory: (v) => v,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(expectedMessage),
            ),
          ),
        );
      }

      // 1. Non-list arrived region value.
      final nonList = cloneParked();
      stateEntry(nonList, 'p')['exitPointArrivals'] = {'_PortB.abort': 'rA'};
      await expectCorrupt(nonList, 'Invalid arrived region list');

      // 2. Null region id in arrived list.
      final nullId = cloneParked();
      stateEntry(nullId, 'p')['exitPointArrivals'] = {
        '_PortB.abort': [null],
      };
      await expectCorrupt(nullId, 'Null arrived region id');

      // 3. Non-required region id.
      final badRegion = cloneParked();
      stateEntry(badRegion, 'p')['exitPointArrivals'] = {
        '_PortB.abort': ['idle'],
      };
      await expectCorrupt(badRegion, 'is not a required region');

      // 4. Duplicate region id.
      final dupRegion = cloneParked();
      stateEntry(dupRegion, 'p')['exitPointArrivals'] = {
        '_PortB.abort': ['rA', 'rA'],
      };
      await expectCorrupt(dupRegion, 'Duplicate arrived region');

      // 5. All required regions serialized as arrived (with rB child cleared
      //    so line 585 is not masked by the active-child check; M4).
      final allArrived = cloneParked();
      stateEntry(allArrived, 'rB').remove('activeId');
      stateEntry(allArrived, 'b1')['active'] = false;
      stateEntry(allArrived, 'p')['exitPointArrivals'] = {
        '_PortB.abort': ['rA', 'rB'],
      };
      await expectCorrupt(
        allArrived,
        'cannot serialize all required regions as arrived',
      );

      // 5b. Non-synchronizing exit point key in exitPointArrivals (kills :541).
      final nonSyncKey = cloneParked();
      stateEntry(nonSyncKey, 'p')['exitPointArrivals'] = {
        '_PortB.fail': <Object?>[],
      };
      await expectCorrupt(nonSyncKey, 'Unknown exitPoint "_PortB.fail"');

      // 6. Region arrived at multiple barriers simultaneously.
      final multiBarrier = cloneParked();
      stateEntry(multiBarrier, 'p')['exitPointArrivals'] = {
        '_PortA.done': ['rA'],
        '_PortB.abort': ['rA'],
      };
      await expectCorrupt(multiBarrier, 'cannot be arrived at multiple');

      // 7. Arrived region marked completed.
      final regionDone = cloneParked();
      stateEntry(regionDone, 'rA')['completed'] = true;
      await expectCorrupt(regionDone, 'cannot be marked completed');

      // 8. Arrived composite region still has active child (kills :781).
      final activeChild = cloneParked();
      stateEntry(activeChild, 'rA')['activeId'] = 'a1';
      stateEntry(activeChild, 'a1')['active'] = true;
      await expectCorrupt(activeChild, 'cannot have active children');

      // 9. Top-level parallel state marked completed while holding arrivals.
      final parDone = cloneParked();
      stateEntry(parDone, 'p')['completed'] = true;
      await expectCorrupt(parDone, 'cannot be marked completed');

      // 10. Inactive parallel state holding arrived regions.
      await m1.handle('leave');
      final inactiveDoc =
          json.decode(await m1.serializer.encode(m1)) as Map<String, Object?>;
      stateEntry(inactiveDoc, 'p')['exitPointArrivals'] = {
        '_PortB.abort': ['rA'],
      };
      await expectCorrupt(inactiveDoc, 'while "p" is inactive');

      // 11. Nested ParallelState round-trip AND corrupt inner barrier while
      //     enclosing outer barrier has parked innerP's region (kills :881).
      final nestedBp = MachineBlueprint<String, String>(
        name: 'NestedExitBarriers',
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {_PortB.abort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'outerR1',
                  initial: 'innerP',
                  children: [
                    .parallel(
                      id: 'innerP',
                      exitPoints: {_PortA.done: .to(exit: _PortB.abort)},
                      children: [
                        .composite(
                          id: 'ia',
                          initial: 'ia1',
                          children: [
                            .composite(
                              id: 'ia1',
                              on: {'iaPark': .to(exit: _PortA.done)},
                            ),
                          ],
                        ),
                        .composite(
                          id: 'ib',
                          initial: 'ib1',
                          children: [
                            .composite(
                              id: 'ib1',
                              on: {'ibPark': .to(exit: _PortA.done)},
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'r2Park': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (mn1, en1) = nestedBp.compile();
      expect(en1, isEmpty);
      mn1!.start();
      await mn1.handle('iaPark');
      await mn1.handle('r2Park');
      final validNestedRaw = await mn1.serializer.encode(mn1);

      // Valid nested round-trip resumes and completes both barriers cleanly.
      final (mn2, _) = nestedBp.compile();
      await mn2!.serializer.decode(
        mn2,
        validNestedRaw,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(await mn2.handle('ibPark'), isTrue);
      expect(mn2.getState('done')!.isActive, isTrue);

      // Valid direct-nested descendant park + corrupt dual-inner-barrier
      // snapshot (kills lib/src/serializer.dart:881 in both directions).
      final directNestedBp = MachineBlueprint<String, String>(
        name: 'DirectNestedDualInnerExit',
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              exitPoints: {_PortB.abort: .to(target: 'done')},
              children: [
                .parallel(
                  id: 'innerP',
                  exitPoints: {
                    _PortA.done: .to(target: 'done'),
                    _PortB.fail: .to(target: 'done'),
                  },
                  children: [
                    .composite(
                      id: 'ia',
                      initial: 'ia1',
                      children: [
                        .composite(
                          id: 'ia1',
                          on: {
                            'iaOuter': .to(exit: _PortB.abort, owner: 'outerP'),
                            'iaDone': .to(exit: _PortA.done),
                            'iaFail': .to(exit: _PortB.fail),
                          },
                        ),
                      ],
                    ),
                    .composite(
                      id: 'ib',
                      initial: 'ib1',
                      children: [
                        .composite(
                          id: 'ib1',
                          on: {
                            'ibDone': .to(exit: _PortA.done),
                            'ibFail': .to(exit: _PortB.fail),
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'r2a',
                  children: [
                    .composite(
                      id: 'r2a',
                      on: {'r2Park': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (mn3, en3) = directNestedBp.compile();
      expect(en3, isEmpty);
      mn3!.start();
      // Direct descendant ia1 parks at outerP::abort, leaving innerP active
      // with inactive children ia and ib (no inner exitPointArrivals).
      await mn3.handle('iaOuter');
      final validDirectRaw = await mn3.serializer.encode(mn3);

      // 1. Valid snapshot must decode cleanly (fails if :881 returns false).
      final (mnValid, _) = directNestedBp.compile();
      await mnValid!.serializer.decode(
        mnValid,
        validDirectRaw,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(await mnValid.handle('r2Park'), isTrue);
      expect(mnValid.getState('done')!.isActive, isTrue);

      // 2. Corrupt snapshot: every inner region (ia, ib) is claimed by an inner
      //    barrier while innerP is also parked at outerP::abort. Only :881 ->
      //    line 741 ('enclosing barrier') rejects this.
      final corruptDirect = json.decode(validDirectRaw) as Map<String, Object?>;
      stateEntry(corruptDirect, 'innerP')['exitPointArrivals'] = {
        '_PortA.done': ['ia'],
        '_PortB.fail': ['ib'],
      };

      final (mnBad, _) = directNestedBp.compile();
      await expectLater(
        mnBad!.serializer.decode(
          mnBad,
          json.encode(corruptDirect),
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('enclosing barrier'),
          ),
        ),
      );
    });

    test('preserves exact 3.0.0 SHA-1 fingerprint parity between borderless '
        'and non-synchronizing ExitPoint parallel machines (M4)', () async {
      final borderlessBp = MachineBlueprint<String, String>(
        name: 'FingerprintParity',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [.composite(id: 'a1')],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final nonSyncExitBp = MachineBlueprint<String, String>(
        name: 'FingerprintParity',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortA.done: .to(target: 'done')},
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'leave': .to(exit: _PortA.done)},
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [.composite(id: 'b1')],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (mBorderless, e1) = borderlessBp.compile();
      final (mNonSync, e2) = nonSyncExitBp.compile();
      expect(e1, isEmpty);
      expect(e2, isEmpty);
      mBorderless!.start();
      mNonSync!.start();

      final snapshot = await mBorderless.serializer.encode(mBorderless);
      final nonSyncSnapshot = await mNonSync.serializer.encode(mNonSync);
      final fpBorderless =
          (json.decode(snapshot) as Map<String, Object?>)['fingerprint'];
      final fpNonSync =
          (json.decode(nonSyncSnapshot) as Map<String, Object?>)['fingerprint'];
      expect(fpNonSync, fpBorderless);

      final (mRestored, _) = nonSyncExitBp.compile();
      await mRestored!.serializer.decode(
        mRestored,
        snapshot,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(mRestored.getState('a1')!.isActive, isTrue);
      expect(mRestored.getState('b1')!.isActive, isTrue);
    });

    test('rejects completed direct-nested ParallelState with partial '
        'exitPointArrivals (M4, kills serializer.dart:741)', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'CompletedNestedParallelArrivals',
        root: .composite(
          id: 'root',
          initial: 'outerP',
          children: [
            .parallel(
              id: 'outerP',
              children: [
                .parallel(
                  id: 'innerP',
                  exitPoints: {_PortA.done: .to(target: 'done')},
                  children: [
                    .composite(
                      id: 'ia',
                      initial: 'ia1',
                      children: [
                        .composite(
                          id: 'ia1',
                          on: {'iaPark': .to(exit: _PortA.done)},
                        ),
                      ],
                    ),
                    .composite(
                      id: 'ib',
                      initial: 'ib1',
                      children: [
                        .composite(
                          id: 'ib1',
                          on: {'ibPark': .to(exit: _PortA.done)},
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'outerR2',
                  initial: 'r2a',
                  children: [.composite(id: 'r2a')],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      final doc =
          json.decode(await m1.serializer.encode(m1)) as Map<String, Object?>;
      Map<String, Object?> entry(String id) => (doc['states']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((s) => s['id'] == id);

      entry('innerP')['completed'] = true;
      entry('innerP')['exitPointArrivals'] = {
        '_PortA.done': ['ia'],
      };
      entry('ia')['active'] = false;
      entry('ia').remove('activeId');
      entry('ia1')['active'] = false;
      entry('ib')['active'] = false;
      entry('ib').remove('activeId');
      entry('ib1')['active'] = false;

      final (m2, _) = bp.compile();
      await expectLater(
        m2!.serializer.decode(
          m2,
          json.encode(doc),
          ignoreFingerPrint: true,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('is completed or arrived at an enclosing barrier'),
          ),
        ),
      );
    });

    test('fingerprint changes when synchronizing ExitPoint requiredRegions '
        'change or across the 0x2 defer/barrier delimiter (M5)', () async {
      // 1. Changing requiredRegions on the same port ({rA, rB} -> {rA, rB, rC})
      //    kills lib/src/serializer.dart:196.
      MachineBlueprint<String, String> buildQuorumBp({
        required bool includeRC,
      }) => MachineBlueprint<String, String>(
        name: 'QuorumChange',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortA.done: .to(target: 'done')},
              children: [
                .composite(
                  id: 'rA',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'rB',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'rC',
                  on: includeRC ? {'go': .to(exit: _PortA.done)} : const {},
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (mq1, eq1) = buildQuorumBp(includeRC: false).compile();
      final (mq2, eq2) = buildQuorumBp(includeRC: true).compile();
      expect(eq1, isEmpty);
      expect(eq2, isEmpty);
      mq1!.start();
      final quorumSnap = await mq1.serializer.encode(mq1);
      await expectLater(
        mq2!.serializer.decode(
          mq2,
          quorumSnap,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FingerprintException>()),
      );

      // 2. Defer vs synchronizing exit section delimiter 0x2 (kills :190):
      //    Without 0x2, defer {'_PortA.done'} + syncExit _PortB.done {r1, r2}
      //    emits the exact same bytes as defer {} + syncExit _PortA.done
      //    {'_PortB.done', r1, r2}.
      final deferPlusSync = MachineBlueprint<String, String>(
        name: 'DeferBarrierBoundary',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              defer: {'_PortA.done'},
              exitPoints: {
                _PortA.done: .to(target: 'done'),
                _PortB.done: .to(target: 'done'),
              },
              children: [
                .composite(id: '_PortB.done'),
                .composite(
                  id: 'r1',
                  on: {'go': .to(exit: _PortB.done)},
                ),
                .composite(
                  id: 'r2',
                  on: {'go': .to(exit: _PortB.done)},
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final syncOnly = MachineBlueprint<String, String>(
        name: 'DeferBarrierBoundary',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {
                _PortA.done: .to(target: 'done'),
                _PortB.done: .to(target: 'done'),
              },
              children: [
                .composite(
                  id: '_PortB.done',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'r1',
                  on: {'go': .to(exit: _PortA.done)},
                ),
                .composite(
                  id: 'r2',
                  on: {'go': .to(exit: _PortA.done)},
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (md1, ed1) = deferPlusSync.compile();
      final (md2, ed2) = syncOnly.compile();
      expect(ed1, isEmpty);
      expect(ed2, isEmpty);
      md1!.start();
      final boundarySnap = await md1.serializer.encode(md1);
      await expectLater(
        md2!.serializer.decode(
          md2,
          boundarySnap,
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FingerprintException>()),
      );
    });

    test('failed decode rollback clears ExitPoint barriers before retry decode '
        'on the same Machine (M6, kills machine.dart:276)', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'RollbackBarrierRetry',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortB.abort: .to(target: 'z_idle')},
              children: [
                .composite(
                  id: 'rA',
                  initial: 'a1',
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'parkA': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'rB',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'parkB': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'z_idle'),
          ],
        ),
      );

      final (src, err) = bp.compile();
      expect(err, isEmpty);
      src!.start();
      final cleanRaw = await src.serializer.encode(src);
      expect(await src.handle('parkA'), isTrue);
      final corruptDoc =
          json.decode(await src.serializer.encode(src)) as Map<String, Object?>;
      final zIdle = (corruptDoc['states']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((s) => s['id'] == 'z_idle');
      zIdle['completed'] = true;

      // Corrupt decode hydrates p's exitPointArrivals, then fails on z_idle.
      final (target, err2) = bp.compile();
      expect(err2, isEmpty);
      await expectLater(
        target!.serializer.decode(
          target,
          json.encode(corruptDoc),
          stateFactory: (v) => '$v',
          eventFactory: (v) => '$v',
          dataFactory: (v) => v,
        ),
        throwsA(isA<FormatException>()),
      );

      // Retrying decode on the same Machine must succeed cleanly without stale
      // rA barrier state poisoning active child validation.
      await target.serializer.decode(
        target,
        cleanRaw,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(target.isRunning, isTrue);
      expect(target.getState('a1')!.isActive, isTrue);
      expect(target.getState('b1')!.isActive, isTrue);
    });

    test('round-trips simultaneous local reopen and sibling barrier arrival '
        'resting state cleanly (H4)', () async {
      final bp = MachineBlueprint<String, String>(
        name: 'SimultaneousReopenRoundTrip',
        root: .composite(
          id: 'root',
          initial: 'p',
          children: [
            .parallel(
              id: 'p',
              exitPoints: {_PortB.abort: .to(target: 'done')},
              children: [
                .composite(
                  id: 'r1',
                  initial: 'a1',
                  on: {'swap': .to(target: 'a1', kind: .local)},
                  children: [
                    .composite(
                      id: 'a1',
                      on: {'parkR1': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
                .composite(
                  id: 'r2',
                  initial: 'b1',
                  children: [
                    .composite(
                      id: 'b1',
                      on: {'swap': .to(exit: _PortB.abort)},
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );
      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      expect(await m1.handle('parkR1'), isTrue);
      expect(await m1.handle('swap'), isTrue);
      expect(m1.getState('a1')!.isActive, isTrue);
      expect(m1.getState('b1')!.isActive, isFalse);

      final snap = await m1.serializer.encode(m1);
      final (m2, e2) = bp.compile();
      expect(e2, isEmpty);
      await m2!.serializer.decode(
        m2,
        snap,
        stateFactory: (v) => '$v',
        eventFactory: (v) => '$v',
        dataFactory: (v) => v,
      );
      expect(m2.getState('a1')!.isActive, isTrue);
      expect(m2.getState('b1')!.isActive, isFalse);
      expect(await m2.handle('parkR1'), isTrue);
      expect(m2.getState('done')!.isActive, isTrue);
    });
  });
}
