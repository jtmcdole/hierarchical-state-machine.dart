import 'package:test/test.dart';
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

enum Events { next, stop, leave, resumeShallow, resumeDeep }

enum States { root, s1, f1, s2 }

enum ComplexStates { root, s1, s11, s111, s112, s12, s1final, s2 }

void main() {
  group('FinalState Semantics (Phase 1)', () {
    test(
      'FinalState entry triggers CompletionHandler in Composite State',
      () async {
        final machineDef = MachineBlueprint<States, Events>(
          root: .composite(
            id: States.root,
            initial: States.s1,
            completion: [.to(target: States.s2)],
            children: [
              .composite(
                id: States.s1,
                on: {Events.stop: .to(target: States.f1)},
              ),
              .finish(id: States.f1),
              .composite(id: States.s2),
            ],
          ),
        );

        final (machine, errors) = machineDef.compile();
        expect(errors, isEmpty);
        machine!.start();

        expect(machine.getState(States.s1)!.isActive, isTrue);

        await machine.handle(Events.stop);

        // Should automatically move to s2
        expect(machine.getState(States.s2)!.isActive, isTrue);
      },
    );

    test('CompletionHandler guard blocks transition', () async {
      final machineDef = MachineBlueprint<States, Events>(
        root: .composite(
          id: States.root,
          initial: States.s1,
          completion: [.to(target: States.s2, guard: () => false)],
          children: [
            .composite(
              id: States.s1,
              on: {Events.stop: .to(target: States.f1)},
            ),
            .finish(id: States.f1),
            .composite(id: States.s2),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();
      await machine.handle(Events.stop);

      // Should stay in f1 because completion transition was guarded
      expect(machine.getState(States.f1)!.isActive, isTrue);
    });

    test('Entering FinalState clears parent and descendant history', () async {
      final machineDef = MachineBlueprint<ComplexStates, Events>(
        root: .composite(
          id: .root,
          initial: .s1,
          children: [
            .composite(
              id: .s1,
              initial: .s11,
              completion: [.to(target: .s2)],
              on: {.leave: .to(target: .s2)},
              children: [
                .composite(
                  id: .s11,
                  initial: .s111,
                  children: [
                    .composite(
                      id: .s111,
                      on: {.next: .to(target: .s112)},
                    ),
                    .composite(
                      id: .s112,
                      on: {
                        .next: .to(target: .s12),
                        .stop: .to(target: .s1final),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: .s12,
                  on: {.stop: .to(target: .s1final)},
                ),
                .finish(id: .s1final),
              ],
            ),
            .composite(
              id: .s2,
              on: {
                .resumeShallow: .to(target: .s1, history: .shallow),
                .resumeDeep: .to(target: .s1, history: .deep),
              },
            ),
          ],
        ),
      );

      final (machine, errors) = machineDef.compile();
      expect(errors, isEmpty);
      machine!.start();

      // Advance to s112, leave s1, and verify deep history restores s112.
      await machine.handle(.next);
      expect(machine.getState(.s112)!.isActive, isTrue);

      await machine.handle(.leave);
      expect(machine.getState(.s2)!.isActive, isTrue);

      await machine.handle(.resumeDeep);
      expect(machine.getState(.s112)!.isActive, isTrue);

      // Enter FinalState; completion moves to s2 and clears s1 + s11 history.
      await machine.handle(.stop);
      expect(machine.getState(.s2)!.isActive, isTrue);

      // Deep history now falls back to s1 -> s11 -> s111.
      await machine.handle(.resumeDeep);
      expect(
        machine.stateString,
        equals(
          'State(ComplexStates.root)/State(ComplexStates.s1)/'
          'State(ComplexStates.s11)/State(ComplexStates.s111)',
        ),
      );

      // Visit s12, enter FinalState, and confirm shallow history also resets.
      await machine.handle(.next);
      await machine.handle(.next);
      expect(machine.getState(.s12)!.isActive, isTrue);

      await machine.handle(.stop);
      expect(machine.getState(.s2)!.isActive, isTrue);

      await machine.handle(.resumeShallow);
      expect(
        machine.stateString,
        equals(
          'State(ComplexStates.root)/State(ComplexStates.s1)/'
          'State(ComplexStates.s11)/State(ComplexStates.s111)',
        ),
      );
    });
  });
}
