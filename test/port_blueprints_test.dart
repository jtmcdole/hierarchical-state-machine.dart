import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hierarchical_state_machine/plant_uml.dart';
import 'package:test/test.dart';

enum _State { root, idle, comp, sub, done }

enum _Event { go }

enum _EntryPort { warm, cold }

enum _ExitPort { ok, abort }

void main() {
  group('Port* blueprints and typedef compatibility', () {
    test('PortMachineBlueprint enables enum dot-shorthand and subtypes '
        'MachineBlueprint<S, E>', () async {
      const bp = PortMachineBlueprint<_State, _Event, _EntryPort, _ExitPort>(
        name: 'Typed',
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {.go: .to(target: .comp)},
            ),
            .composite(
              id: .comp,
              initial: .sub,
              entryPoints: {
                .warm: .to(target: .sub),
                .cold: .defaultEntry(),
              },
              exitPoints: {.ok: .to(target: .done)},
              children: [.composite(id: .sub)],
            ),
            .composite(id: .done),
          ],
        ),
      );

      // Subtype compatibility with standard 2-arg APIs.
      const MachineBlueprint<_State, _Event> widened = bp;
      expect(widened.toPlantUml(), contains('@startuml'));

      // replaceState + copyWith preserve typed port generics.
      final updated = bp.replaceState(
        .comp,
        (found) => found.asComposite.copyWith(
          entryPoints: {.warm: .to(target: .sub)},
          exitPoints: {.abort: .to(target: .done)},
        ),
      );
      expect(updated.findState(.comp)!.asComposite.exitPoints.keys, [
        _ExitPort.abort,
      ]);

      final (machine, errors) = updated.compile();
      expect(errors, isEmpty);
      machine!.start();
      expect(await machine.handle(.go), isTrue);
      expect(machine.getState(.sub)!.isActive, isTrue);
    });

    test(
      'BorderTransitionBlueprint constructors and copyWith behave as expected',
      () {
        const single = BorderTransitionBlueprint<_State, _Event>.to(
          target: .sub,
          kind: .external,
          history: .deep,
        );
        final copied = single.copyWith(
          target: (to: .done),
          kind: (to: null),
          history: .shallow,
        );
        expect(copied.target, _State.done);
        expect(copied.kind, isNull);
        expect(copied.history, HistoryType.shallow);
        expect(copied.isDefaultEntry, isFalse);

        final multi = BorderTransitionBlueprint<_State, _Event>.any([
          .to(target: .sub),
          .to(target: .done),
        ]);
        expect(multi.branches, hasLength(2));
        expect(() => multi.copyWith(), throwsUnsupportedError);

        // Input list mutations and cycles cannot alter the blueprint (H7).
        final mutable = <BorderTransitionBlueprint<_State, _Event>>[
          .to(target: .sub),
        ];
        final immutable = BorderTransitionBlueprint<_State, _Event>.any(
          mutable,
        );
        mutable.add(.to(target: .done));
        mutable.add(immutable);
        expect([for (final b in immutable.branches) b.target], [_State.sub]);

        const defEntry =
            BorderTransitionBlueprint<_State, _Event>.defaultEntry();
        expect(defEntry.isDefaultEntry, isTrue);
        expect(defEntry.branches, isEmpty);
        expect(() => defEntry.copyWith(), throwsUnsupportedError);
      },
    );

    test('DefaultTransitionBlueprint and DefaultCompletionBlueprint support '
        'nullable target and owner fields', () {
      const dt = DefaultTransitionBlueprint<_State, _Event>.to(
        exit: _ExitPort.abort,
        owner: _State.comp,
      );
      expect(dt.target, isNull);
      expect(dt.exit, _ExitPort.abort);
      expect(dt.owner, _State.comp);
      expect(
        dt.copyWith(target: (to: .done), exit: (to: null)).target,
        _State.done,
      );

      const dc = DefaultCompletionBlueprint<_State>.to(
        exit: _ExitPort.ok,
        owner: _State.comp,
      );
      expect(dc.target, isNull);
      expect(dc.exit, _ExitPort.ok);
      expect(dc.owner, _State.comp);
      expect(
        dc.copyWith(target: (to: .done), exit: (to: null)).target,
        _State.done,
      );
    });
  });
}
