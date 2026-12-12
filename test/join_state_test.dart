import 'dart:convert';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

void main() {
  group('JoinBlueprint orthogonal synchronization (PSSM §8.5.7.1)', () {
    test('Join 001: basic 2-region join with exit and action order', () async {
      final trace = <String>[];
      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'wait',
          children: [
            .composite(
              id: 'wait',
              on: {'Start': .to(target: 'S1')},
            ),
            .parallel(
              id: 'S1',
              exit: () => trace.add('S1(exit)'),
              children: [
                .composite(
                  id: 'R1',
                  initial: 'S1.1',
                  children: [
                    .composite(
                      id: 'S1.1',
                      exit: () => trace.add('S1.1(exit)'),
                      completion: [
                        .to(
                          target: 'J',
                          action: () => trace.add('T2.3(effect)'),
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 'S2.1',
                  children: [
                    .composite(
                      id: 'S2.1',
                      exit: () => trace.add('S2.1(exit)'),
                      completion: [
                        .to(
                          target: 'J',
                          action: () => trace.add('T2.4(effect)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [
                .to(target: 'done', action: () => trace.add('T3(effect)')),
              ],
            ),
            .composite(id: 'done', entry: () => trace.add('done(entry)')),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      await machine.handle('Start');
      expect(machine.getState('done')!.isActive, isTrue);
      expect(machine.getState('S1')!.isActive, isFalse);
      expect(trace, [
        'S1.1(exit)',
        'T2.3(effect)',
        'S2.1(exit)',
        'S1(exit)',
        'T2.4(effect)',
        'T3(effect)',
        'done(entry)',
      ]);
    });

    test(
      'Join 002: nested composite exits up to owning region on non-final arrival',
      () async {
        final trace = <String>[];
        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'S1',
            children: [
              .parallel(
                id: 'S1',
                exit: () => trace.add('S1(exit)'),
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'S1.1',
                    children: [
                      .composite(
                        id: 'S1.1',
                        initial: 'S1.1.wait',
                        exit: () => trace.add('S1.1(exit)'),
                        children: [
                          .composite(
                            id: 'S1.1.wait',
                            on: {'finishR1': .to(target: 'S1.1.1')},
                          ),
                          .composite(
                            id: 'S1.1.1',
                            exit: () => trace.add('S1.1.1(exit)'),
                            completion: [
                              .to(
                                target: 'J',
                                action: () => trace.add('T1.2(effect)'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'S1.2.wait',
                    children: [
                      .composite(
                        id: 'S1.2.wait',
                        on: {'finishR2': .to(target: 'S1.2.1')},
                      ),
                      .composite(
                        id: 'S1.2.1',
                        exit: () => trace.add('S1.2.1(exit)'),
                        completion: [
                          .to(
                            target: 'J',
                            action: () => trace.add('T2.2(effect)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'J',
                transitions: [
                  .to(target: 'S2', action: () => trace.add('T3(effect)')),
                ],
              ),
              .composite(id: 'S2', entry: () => trace.add('S2(entry)')),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();

        // Region 1 arrives first: exits S1.1.1 and enclosing S1.1 up to R1,
        // while S1 and R2 stay active!
        await machine.handle('finishR1');
        expect(machine.getState('S1')!.isActive, isTrue);
        expect(machine.getState('R1')!.isActive, isTrue);
        expect(machine.getState('S1.1')!.isActive, isFalse);
        expect(machine.getState('S1.1.1')!.isActive, isFalse);
        expect(machine.getState('S1.2.wait')!.isActive, isTrue);
        expect(trace, ['S1.1.1(exit)', 'S1.1(exit)', 'T1.2(effect)']);

        // Region 2 arrives second: exits S1.2.1 and S1, runs T2.2 and T3,
        // enters S2.
        await machine.handle('finishR2');
        expect(machine.getState('S2')!.isActive, isTrue);
        expect(machine.getState('S1')!.isActive, isFalse);
        expect(trace, [
          'S1.1.1(exit)',
          'S1.1(exit)',
          'T1.2(effect)',
          'S1.2.1(exit)',
          'S1(exit)',
          'T2.2(effect)',
          'T3(effect)',
          'S2(entry)',
        ]);
      },
    );

    test('Join 003: failing outgoing guard keeps final region active; external '
        'exit clears arrived set; chained outgoing junction works', () async {
      final trace = <String>[];
      var value = 15;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'wait',
          children: [
            .composite(
              id: 'wait',
              on: {'Start': .to(target: 'S1')},
            ),
            .parallel(
              id: 'S1',
              on: {
                'AnotherSignal': .to(
                  target: 'S3',
                  action: (_, _) => trace.add('T5(effect)'),
                ),
              },
              children: [
                .composite(
                  id: 'R1',
                  initial: 'S1.1',
                  children: [
                    .composite(
                      id: 'S1.1',
                      completion: [
                        .to(
                          target: 'J',
                          action: () => trace.add('T1.2(effect)'),
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 'S1.2',
                  children: [
                    .composite(
                      id: 'S1.2',
                      completion: [
                        .to(
                          target: 'J',
                          action: () => trace.add('T1.4(effect)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [
                .to(
                  target: 'J_out',
                  guard: () => value < 10,
                  action: () => trace.add('T3(effect)'),
                ),
              ],
            ),
            .junction(
              id: 'J_out',
              transitions: [
                .to(
                  target: 'S2',
                  guard: (_, _) => value < 5,
                  action: (_, _) => trace.add('J_out->S2'),
                ),
              ],
            ),
            .composite(id: 'S2'),
            .composite(
              id: 'S3',
              on: {'Restart': .to(target: 'S1')},
            ),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      // 1. value = 15: S1.1 arrives, S1.2 sees guard (15 < 10) false and
      // stays active without firing T1.4.
      await machine.handle('Start');
      expect(machine.getState('S1')!.isActive, isTrue);
      expect(machine.getState('S1.1')!.isActive, isFalse);
      expect(machine.getState('S1.2')!.isActive, isTrue);
      expect(trace, ['T1.2(effect)']);

      // External transition exits S1 and clears J._arrived.
      await machine.handle('AnotherSignal');
      expect(machine.getState('S3')!.isActive, isTrue);
      expect(trace, ['T1.2(effect)', 'T5(effect)']);

      // 2. value = 7: J guard (7 < 10) passes, but chained J_out guard
      // (7 < 5) fails -> still disables final arrival!
      trace.clear();
      value = 7;
      await machine.handle('Restart');
      expect(machine.getState('S1.1')!.isActive, isFalse);
      expect(machine.getState('S1.2')!.isActive, isTrue);
      expect(trace, ['T1.2(effect)']);

      // Exit and re-enter with value = 3 -> both J and J_out pass!
      await machine.handle('AnotherSignal');
      trace.clear();
      value = 3;
      await machine.handle('Restart');
      expect(machine.getState('S2')!.isActive, isTrue);
      expect(trace, [
        'T1.2(effect)',
        'T1.4(effect)',
        'T3(effect)',
        'J_out->S2',
      ]);
    });

    test('Join inside sibling container uses (sourceParallel, outgoingTarget) '
        'exit LCA', () async {
      final log = <String>[];
      var goOutside = false;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'containerA',
          children: [
            .composite(
              id: 'containerA',
              initial: 'P',
              exit: () => log.add('containerA.exit'),
              children: [
                .parallel(
                  id: 'P',
                  exit: () => log.add('P.exit'),
                  children: [
                    .composite(
                      id: 'R1',
                      initial: 'r1a',
                      children: [
                        .composite(
                          id: 'r1a',
                          completion: [.to(target: 'J')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'R2',
                      initial: 'r2a',
                      children: [
                        .composite(
                          id: 'r2a',
                          completion: [.to(target: 'J')],
                        ),
                      ],
                    ),
                  ],
                ),
                .composite(
                  id: 'siblingInA',
                  entry: () => log.add('siblingInA.enter'),
                ),
              ],
            ),
            .composite(
              id: 'containerB',
              children: [
                .join(
                  id: 'J',
                  transitions: [.to(target: 'outside', guard: () => goOutside)],
                  defaultTransition: .to(target: 'siblingInA'),
                ),
              ],
            ),
            .composite(id: 'outside', entry: () => log.add('outside.enter')),
          ],
        ),
      );

      // Case 1: P -> siblingInA (both inside containerA) -> containerA MUST
      // NOT exit even though J resides in containerB!
      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();
      expect(m1.getState('containerA')!.isActive, isTrue);
      expect(m1.getState('siblingInA')!.isActive, isTrue);
      expect(log, ['P.exit', 'siblingInA.enter']);

      // Case 2: P -> outside (LCA is root) -> BOTH P and containerA exit!
      log.clear();
      goOutside = true;
      final (m2, e2) = bp.compile();
      expect(e2, isEmpty);
      m2!.start();
      expect(m2.getState('outside')!.isActive, isTrue);
      expect(m2.getState('containerA')!.isActive, isFalse);
      expect(log, ['P.exit', 'containerA.exit', 'outside.enter']);
    });

    test(
      'supports subset join (2 of 3 regions) and direct-region completion join',
      () async {
        final log = <String>[];
        final bpSubset = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'P',
            children: [
              .parallel(
                id: 'P',
                exit: () => log.add('P.exit'),
                children: [
                  .composite(
                    id: 'R1',
                    exit: () => log.add('R1.exit'),
                    completion: [.to(target: 'J')],
                  ),
                  .composite(
                    id: 'R2',
                    exit: () => log.add('R2.exit'),
                    completion: [.to(target: 'J')],
                  ),
                  .composite(id: 'R3', exit: () => log.add('R3.exit')),
                ],
              ),
              .join(
                id: 'J',
                transitions: [.to(target: 'done')],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = bpSubset.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState('done')!.isActive, isTrue);
        // R1 arrived first (exiting R1), then R2 arrived (exiting R2, R3, P).
        expect(log, ['R1.exit', 'R2.exit', 'R3.exit', 'P.exit']);
      },
    );

    test('validates all UML §14.2.3.7 JoinValidationError compile rules', () {
      // 1. Guarded incoming completion.
      final (m1, e1) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  completion: [.to(target: 'J', guard: () => true)],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      ).compile();
      expect(m1, isNull);
      expect(e1, contains(isA<JoinValidationError<String>>()));

      // 2. Non-completion incoming edges (event, after, initial, choice, fork,
      // junction, history default).
      final (m2, e2) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'J',
          shallowHistoryDefault: .to(target: 'J'),
          children: [
            .composite(
              id: 'a',
              on: {'ev': .to(target: 'J')},
              after: [.to(duration: const Duration(seconds: 1), target: 'J')],
            ),
            .choice(
              id: 'C',
              defaultTransition: .to(target: 'J'),
            ),
            .junction(
              id: 'Jn',
              transitions: [.to(target: 'J')],
            ),
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  completion: [.to(target: 'J')],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'a')],
            ),
          ],
        ),
      ).compile();
      expect(m2, isNull);
      expect(
        e2.whereType<JoinValidationError<String>>().length,
        greaterThanOrEqualTo(6),
      );

      // 3. Fewer than 2 incoming completion transitions.
      final (m3, e3) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  completion: [.to(target: 'J')],
                ),
                .composite(id: 'R2'),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      ).compile();
      expect(m3, isNull);
      expect(e3, contains(isA<JoinValidationError<String>>()));

      // 4. Same orthogonal region (LCA is R1, not ParallelState; and also
      // 3 sources where 2 share R1 and 1 is in R2).
      final (m4, e4) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  children: [
                    .composite(
                      id: 'a',
                      completion: [.to(target: 'J')],
                    ),
                    .composite(
                      id: 'b',
                      completion: [.to(target: 'J')],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      ).compile();
      expect(m4, isNull);
      expect(e4, contains(isA<JoinValidationError<String>>()));

      // 5. Join placed inside its own sourceParallel.
      final (m5, e5) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  children: [
                    .composite(
                      id: 'a',
                      completion: [.to(target: 'J')],
                    ),
                    .join(
                      id: 'J',
                      transitions: [.to(target: 'done')],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      ).compile();
      expect(m5, isNull);
      expect(e5, contains(isA<JoinValidationError<String>>()));

      // 6. Empty outgoing transitions and null target in outgoing.
      final (m6, e6) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  completion: [.to(target: 'J')],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .join(id: 'J'),
          ],
        ),
      ).compile();
      expect(m6, isNull);
      expect(e6, contains(isA<JoinValidationError<String>>()));

      final (m7, e7) = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  completion: [.to(target: 'J')],
                ),
                .composite(
                  id: 'R2',
                  completion: [.to(target: 'J')],
                ),
              ],
            ),
            .join(id: 'J', transitions: [.to()]),
          ],
        ),
      ).compile();
      expect(m7, isNull);
      expect(e7, contains(isA<JoinValidationError<String>>()));
    });

    test('Serializer round-trips partially arrived join and rejects corrupt '
        'arrived snapshots', () async {
      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              children: [
                .composite(
                  id: 'R1',
                  initial: 's11',
                  children: [
                    .composite(
                      id: 's11',
                      completion: [.to(target: 'J')],
                    ),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 's21',
                  children: [
                    .composite(
                      id: 's21',
                      on: {'go': .to(target: 's22')},
                    ),
                    .composite(
                      id: 's22',
                      completion: [.to(target: 'J')],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (m1, e1) = bp.compile();
      expect(e1, isEmpty);
      m1!.start();

      // s11 already arrived and exited; R2 is still waiting in s21.
      expect(m1.getState('P')!.isActive, isTrue);
      expect(m1.getState('R1')!.isActive, isTrue);
      expect(m1.getState('s11')!.isActive, isFalse);
      expect(m1.getState('s21')!.isActive, isTrue);

      final snapshot = await m1.serializer.encode(m1);
      final decodedJson = json.decode(snapshot) as Map<String, Object?>;
      final statesList = (decodedJson['states'] as List)
          .cast<Map<String, Object?>>();
      final joinEntry = statesList.firstWhere((e) => e['id'] == 'J');
      expect(joinEntry['arrived'], ['s11']);
      m1.stop();

      // Decode into fresh machine: s11 remains inactive and arrived!
      final (m2, e2) = bp.compile();
      expect(e2, isEmpty);
      await m2!.serializer.decode(
        m2,
        snapshot,
        stateFactory: (id) => id as String,
        eventFactory: (e) => e as String,
        dataFactory: (d) => d,
      );
      expect(m2.getState('P')!.isActive, isTrue);
      expect(m2.getState('R1')!.isActive, isTrue);
      expect(m2.getState('s11')!.isActive, isFalse);
      expect(m2.getState('s21')!.isActive, isTrue);

      // Advancing R2 to s22 immediately completes the restored join!
      await m2.handle('go');
      expect(m2.getState('done')!.isActive, isTrue);

      // Corrupt snapshot 1: arrived source not in incomingSources.
      final badSourceJson = json.decode(snapshot) as Map<String, Object?>;
      final badStates1 = (badSourceJson['states'] as List)
          .cast<Map<String, Object?>>();
      badStates1.firstWhere((e) => e['id'] == 'J')['arrived'] = ['done'];
      final (mBad1, _) = bp.compile();
      await expectLater(
        mBad1!.serializer.decode(
          mBad1,
          json.encode(badSourceJson),
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsFormatException,
      );

      // Corrupt snapshot 2: all incoming sources marked arrived.
      final allArrivedJson = json.decode(snapshot) as Map<String, Object?>;
      final badStates2 = (allArrivedJson['states'] as List)
          .cast<Map<String, Object?>>();
      badStates2.firstWhere((e) => e['id'] == 'J')['arrived'] = ['s11', 's22'];
      final (mBad2, _) = bp.compile();
      await expectLater(
        mBad2!.serializer.decode(
          mBad2,
          json.encode(allArrivedJson),
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsFormatException,
      );

      // Corrupt snapshot 3: arrived branches while sourceParallel is inactive.
      final inactiveParJson = json.decode(snapshot) as Map<String, Object?>;
      final badStates3 = (inactiveParJson['states'] as List)
          .cast<Map<String, Object?>>();
      for (final entry in badStates3) {
        final id = entry['id'];
        if (id == 'P' || id == 'R1' || id == 'R2' || id == 's21') {
          entry.remove('active');
          entry.remove('activeId');
        } else if (id == 'root') {
          entry['activeId'] = 'done';
        } else if (id == 'done') {
          entry['active'] = true;
        }
      }
      final (mBad3, _) = bp.compile();
      await expectLater(
        mBad3!.serializer.decode(
          mBad3,
          json.encode(inactiveParJson),
          stateFactory: (id) => id as String,
          eventFactory: (e) => e as String,
          dataFactory: (d) => d,
        ),
        throwsFormatException,
      );
    });

    test(
      'supports helpers, copyWith, and PlantUmlEncoder <<join>> rendering',
      () {
        final BasicBlueprint<String, String> joinNode = .join(
          id: 'J',
          transitions: [.to(target: 'done', guard: () => true, action: () {})],
          defaultTransition: .to(target: 'fallback'),
        );
        expect(joinNode.isJoin, isTrue);
        final updated = joinNode.asJoin.copyWith(
          id: 'J2',
          defaultTransition: (to: null),
        );
        expect(updated.id, 'J2');
        expect(updated.defaultTransition, isNull);

        // DefaultCompletionBlueprintX.copyWith updates, preserves, and clears.
        void act() {}
        const baseDefault = DefaultCompletionBlueprint<String, String>.to(
          target: 'fallback',
        );
        final editedDefault = baseDefault.copyWith(
          target: 'done',
          action: (to: act),
          kind: .external,
          history: .deep,
        );
        expect(editedDefault.target, 'done');
        expect(editedDefault.action, same(act));
        expect(editedDefault.kind, TransitionKind.external);
        expect(editedDefault.history, HistoryType.deep);

        final preservedDefault = editedDefault.copyWith();
        expect(preservedDefault.target, editedDefault.target);
        expect(preservedDefault.action, same(editedDefault.action));
        expect(preservedDefault.kind, editedDefault.kind);
        expect(preservedDefault.history, editedDefault.history);

        expect(editedDefault.copyWith(action: (to: null)).action, isNull);

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'P',
            children: [
              .parallel(
                id: 'P',
                children: [
                  .composite(
                    id: 'R1',
                    completion: [.to(target: 'J')],
                  ),
                  .composite(
                    id: 'R2',
                    completion: [.to(target: 'J')],
                  ),
                ],
              ),
              joinNode,
              .composite(id: 'done'),
              .composite(id: 'fallback'),
            ],
          ),
        );

        final uml = bp.toPlantUml();
        expect(uml, contains('state J <<join>>'));
        expect(uml, contains('J --> done : [Guard()] / Action()'));
        expect(uml, contains('J --> fallback : [else]'));
        // Parallel region separator omitted for cross-region join compatibility.
        expect(uml, isNot(contains('    --')));
      },
    );

    test('exited direct-leaf region after non-final join arrival ignores '
        'subsequent events and deferrals', () async {
      var r1Handled = false;
      var r2Handled = false;

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              children: [
                // Direct leaf region R1 arrives immediately and exits.
                .composite(
                  id: 'R1',
                  defer: {'ping'},
                  on: {'act': .to(action: (_, _) => r1Handled = true)},
                  completion: [.to(target: 'J')],
                ),
                .composite(
                  id: 'R2',
                  initial: 'r2Wait',
                  children: [
                    .composite(
                      id: 'r2Wait',
                      on: {
                        'ping': .to(action: (_, _) => r2Handled = true),
                        'act': .to(target: 'r2Done'),
                      },
                    ),
                    .composite(
                      id: 'r2Done',
                      completion: [.to(target: 'J')],
                    ),
                  ],
                ),
              ],
            ),
            .join(
              id: 'J',
              transitions: [.to(target: 'done')],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();
      expect(machine.getState('R1')!.isActive, isFalse);
      expect(machine.getState('r2Wait')!.isActive, isTrue);

      // Exited R1 must NOT defer 'ping' (blocking R2) or handle 'act'.
      expect(await machine.handle('ping'), isTrue);
      expect(r2Handled, isTrue);

      expect(await machine.handle('act'), isTrue);
      expect(r1Handled, isFalse);
      expect(machine.getState('done')!.isActive, isTrue);
    });

    test('non-final join arrival from nested ParallelState region exits all '
        'sub-regions even when Join resides deeper than region', () async {
      final log = <String>[];

      final bp = MachineBlueprint<String, String>(
        root: .composite(
          id: 'root',
          initial: 'P',
          children: [
            .parallel(
              id: 'P',
              children: [
                // Region 1 is a nested ParallelState (path len 3).
                .parallel(
                  id: 'R1_par',
                  children: [
                    .composite(
                      id: 'subA',
                      exit: () => log.add('subA.exit'),
                      completion: [.to(target: 'J_deep')],
                    ),
                    .composite(id: 'subB', exit: () => log.add('subB.exit')),
                  ],
                ),
                .composite(
                  id: 'R2',
                  initial: 'r2Wait',
                  children: [
                    .composite(
                      id: 'r2Wait',
                      on: {'go': .to(target: 'r2Done')},
                    ),
                    .composite(
                      id: 'r2Done',
                      completion: [.to(target: 'J_deep')],
                    ),
                  ],
                ),
              ],
            ),
            // Nested deeper than R1_par so J_deep.path.length (4) > R1_par.path.length (3).
            .composite(
              id: 'holder1',
              children: [
                .composite(
                  id: 'holder2',
                  children: [
                    .join(
                      id: 'J_deep',
                      transitions: [.to(target: 'done')],
                    ),
                  ],
                ),
              ],
            ),
            .composite(id: 'done'),
          ],
        ),
      );

      final (machine, errors) = bp.compile();
      expect(errors, isEmpty);
      machine!.start();

      // subA arrived non-finally: BOTH subA and sibling subB inside R1_par
      // must have exited cleanly while R2 stays active.
      expect(machine.getState('subA')!.isActive, isFalse);
      expect(machine.getState('subB')!.isActive, isFalse);
      expect(machine.getState('r2Wait')!.isActive, isTrue);
      expect(log, ['subA.exit', 'subB.exit']);

      await machine.handle('go');
      expect(machine.getState('done')!.isActive, isTrue);
    });

    test(
      'join looping back to descendant of sourceParallel exits sourceParallel '
      'and final region before re-entering',
      () async {
        final log = <String>[];
        var loops = 0;

        final bp = MachineBlueprint<String, String>(
          root: .composite(
            id: 'root',
            initial: 'P',
            children: [
              .parallel(
                id: 'P',
                entry: () => log.add('P.enter'),
                exit: () => log.add('P.exit'),
                children: [
                  .composite(
                    id: 'R1',
                    initial: 'r1a',
                    exit: () => log.add('R1.exit'),
                    children: [
                      .composite(
                        id: 'r1a',
                        entry: () => log.add('r1a.enter'),
                        on: {'next1': .to(target: 'r1b')},
                      ),
                      .composite(
                        id: 'r1b',
                        entry: () => log.add('r1b.enter'),
                        exit: () => log.add('r1b.exit'),
                        completion: [.to(target: 'J')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'R2',
                    initial: 'r2a',
                    exit: () => log.add('R2.exit'),
                    children: [
                      .composite(
                        id: 'r2a',
                        entry: () => log.add('r2a.enter'),
                        on: {'next2': .to(target: 'r2b')},
                      ),
                      .composite(
                        id: 'r2b',
                        exit: () => log.add('r2b.exit'),
                        completion: [.to(target: 'J')],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'J',
                transitions: [
                  .to(
                    target: 'r1a',
                    guard: () => loops == 0,
                    action: () {
                      loops++;
                      log.add('J.loop');
                    },
                  ),
                  .to(target: 'done'),
                ],
              ),
              .composite(id: 'done'),
            ],
          ),
        );

        final (machine, errors) = bp.compile();
        expect(errors, isEmpty);
        machine!.start();
        await machine.handle('next1');
        log.clear();

        // Final arrival triggers J -> r1a (descendant of P): P and R2/r2b must
        // exit completely before re-entering P[r1a, r2a].
        await machine.handle('next2');
        expect(machine.getState('r1a')!.isActive, isTrue);
        expect(machine.getState('r2a')!.isActive, isTrue);
        expect(machine.getState('r2b')!.isActive, isFalse);
        expect(log, [
          'R1.exit',
          'r2b.exit',
          'R2.exit',
          'P.exit',
          'J.loop',
          'P.enter',
          'r1a.enter',
          'r2a.enter',
        ]);

        // Second pass exits cleanly to done (arrived set was cleared).
        await machine.handle('next1');
        await machine.handle('next2');
        expect(machine.getState('done')!.isActive, isTrue);
      },
    );
  });
}
