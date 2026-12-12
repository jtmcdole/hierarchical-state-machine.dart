import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:test/test.dart';

import 'test_observer.dart';

enum Event { one, two, three }

enum States { root, on, off, test, alt }

void main() {
  group('flat TransitionBlueprint.any', () {
    late Machine<States, Event> hsm;
    late MachineBlueprint<States, Event> blueprint;

    setUp(() {
      blueprint = .new(
        root: .composite(
          id: .root,
          initial: .on,
          children: [
            .composite(
              id: .on,
              on: {
                .one: .any([
                  .to(target: .off, guard: (_, data) => data == 1),
                  .to(target: .test, guard: (_, data) => data == -1),
                ]),
              },
            ),
            .composite(id: .off),
            .composite(id: .test),
          ],
        ),
      );
      final (machine, errors) = blueprint.compile(
        observer: const TestPrintObserver(),
      );
      expect(errors, isEmpty, reason: 'machine is valid');
      hsm = machine!;
      hsm.start();
    });

    test('transitions to "off" for 1', () async {
      expect(hsm.getState(.off)!.isActive, isFalse);
      expect(await hsm.handle(.one, 1), isTrue);
      expect(hsm.getState(.off)!.isActive, isTrue);
    });
    test('transitions to "test" for -1', () async {
      expect(hsm.getState(.off)!.isActive, isFalse);
      expect(await hsm.handle(.one, -1), isTrue);
      expect(hsm.getState(.test)!.isActive, isTrue);
    });
    test('transitions nowhere for failing guards', () async {
      expect(hsm.getState(.off)!.isActive, isFalse);
      expect(await hsm.handle(.one, 42), isFalse);
      expect(hsm.getState(.test)!.isActive, isFalse);
      expect(hsm.getState(.off)!.isActive, isFalse);
      expect(hsm.getState(.on)!.isActive, isTrue);
    });
  });

  group('nested TransitionBlueprint.any', () {
    Machine<States, Event> compileAndStart(
      TransitionBlueprint<States, Event> onOne, {
      Map<Event, TransitionBlueprint<States, Event>>? rootOn,
    }) {
      final blueprint = MachineBlueprint<States, Event>(
        root: .composite(
          id: .root,
          initial: .on,
          on: rootOn,
          children: [
            .composite(id: .on, on: {.one: onOne}),
            .composite(id: .off),
            .composite(id: .test),
            .composite(id: .alt),
          ],
        ),
      );
      final (machine, errors) = blueprint.compile();
      expect(errors, isEmpty, reason: 'machine is valid');
      return machine!..start();
    }

    test('2-level nested .any routes guarded branches and leaves failing '
        'guards unhandled', () async {
      final transition = TransitionBlueprint<States, Event>.any([
        .any([
          .to(target: .off, guard: (_, data) => data == 1),
          .to(target: .test, guard: (_, data) => data == 2),
        ]),
        .to(target: .alt, guard: (_, data) => data == 3),
      ]);

      final hsm1 = compileAndStart(transition);
      expect(await hsm1.handle(.one, 1), isTrue);
      expect(hsm1.getState(.off)!.isActive, isTrue);

      final hsm2 = compileAndStart(transition);
      expect(await hsm2.handle(.one, 2), isTrue);
      expect(hsm2.getState(.test)!.isActive, isTrue);

      final hsm3 = compileAndStart(transition);
      expect(await hsm3.handle(.one, 3), isTrue);
      expect(hsm3.getState(.alt)!.isActive, isTrue);

      final hsmUnhandled = compileAndStart(transition);
      expect(await hsmUnhandled.handle(.one, 99), isFalse);
      expect(hsmUnhandled.getState(.on)!.isActive, isTrue);
    });

    test('3-level nested .any routes guarded branches and leaves failing '
        'guards unhandled', () async {
      final transition = TransitionBlueprint<States, Event>.any([
        .any([
          .any([.to(target: .off, guard: (_, data) => data == 1)]),
          .to(target: .test, guard: (_, data) => data == 2),
        ]),
        .to(target: .alt, guard: (_, data) => data == 3),
      ]);

      final hsm1 = compileAndStart(transition);
      expect(await hsm1.handle(.one, 1), isTrue);
      expect(hsm1.getState(.off)!.isActive, isTrue);

      final hsm2 = compileAndStart(transition);
      expect(await hsm2.handle(.one, 2), isTrue);
      expect(hsm2.getState(.test)!.isActive, isTrue);

      final hsm3 = compileAndStart(transition);
      expect(await hsm3.handle(.one, 3), isTrue);
      expect(hsm3.getState(.alt)!.isActive, isTrue);

      final hsmUnhandled = compileAndStart(transition);
      expect(await hsmUnhandled.handle(.one, 99), isFalse);
      expect(hsmUnhandled.getState(.on)!.isActive, isTrue);
    });

    test(
      'nested .any evaluates overlapping passing guards in declaration order',
      () async {
        final transition = TransitionBlueprint<States, Event>.any([
          .any([
            .to(target: .off, guard: (_, data) => (data as int) >= 30),
            .to(target: .test, guard: (_, data) => (data as int) >= 20),
          ]),
          .to(target: .alt, guard: (_, data) => (data as int) >= 10),
        ]);

        final hsmHigh = compileAndStart(transition);
        expect(await hsmHigh.handle(.one, 35), isTrue);
        expect(hsmHigh.getState(.off)!.isActive, isTrue);

        final hsmMid = compileAndStart(transition);
        expect(await hsmMid.handle(.one, 25), isTrue);
        expect(hsmMid.getState(.test)!.isActive, isTrue);

        final hsmLow = compileAndStart(transition);
        expect(await hsmLow.handle(.one, 15), isTrue);
        expect(hsmLow.getState(.alt)!.isActive, isTrue);
      },
    );

    test(
      'empty TransitionBlueprint.any([]) does not install a no-op handler',
      () async {
        final hsm = compileAndStart(.any([]));
        expect(await hsm.handle(.one), isFalse);
        expect(hsm.getState(.on)!.isActive, isTrue);

        final hsmNestedEmpty = compileAndStart(.any([.any([])]));
        expect(await hsmNestedEmpty.handle(.one), isFalse);
        expect(hsmNestedEmpty.getState(.on)!.isActive, isTrue);

        final hsmBubbles = compileAndStart(
          .any([]),
          rootOn: {.one: .to(target: .off)},
        );
        expect(await hsmBubbles.handle(.one), isTrue);
        expect(hsmBubbles.getState(.off)!.isActive, isTrue);
      },
    );

    test(
      'TransitionBlueprint.any copies input list so caller mutations and cycles cannot alter it',
      () {
        final branches = <TransitionBlueprint<States, Event>>[
          .to(target: .off),
        ];
        final multi = TransitionBlueprint<States, Event>.any(branches);

        branches.add(.to(target: .test));
        branches.add(multi);

        final flattened = [...multi.transitions];
        expect(flattened, hasLength(1));
        expect(flattened.single.target, States.off);
      },
    );
  });
}
