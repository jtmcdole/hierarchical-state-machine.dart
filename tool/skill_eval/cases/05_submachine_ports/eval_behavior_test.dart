import 'package:test/test.dart';

import 'package:hsm_eval_sandbox/contract.dart';
import 'package:hsm_eval_sandbox/solution.dart';

final class _FakeCheckoutHooks implements CheckoutHooks {
  var expressEntries = 0;
  var paymentFailures = 0;

  @override
  void onExpressEntry() => expressEntries++;

  @override
  void onPaymentFailed() => paymentFailures++;
}

void main() {
  test('blueprint compiles with zero validation errors', () {
    final (machine, errors) = buildCheckoutBlueprint(
      _FakeCheckoutHooks(),
    ).compile();
    expect(errors, isEmpty);
    expect(machine, isNotNull);
  });

  test('standard entry runs verifying -> charging -> exit paid', () async {
    final hooks = _FakeCheckoutHooks();
    final (machine, errors) = buildCheckoutBlueprint(hooks).compile();
    expect(errors, isEmpty);
    machine!.start();

    expect(await machine.handle(.standardPay), isTrue);
    expect(machine.getState(.verifying)!.isActive, isTrue);
    expect(hooks.expressEntries, 0);

    expect(await machine.handle(.verified), isTrue);
    expect(machine.getState(.charging)!.isActive, isTrue);

    expect(await machine.handle(.charged), isTrue);
    expect(machine.getState(.confirmed)!.isActive, isTrue);
    expect(hooks.paymentFailures, 0);

    expect(await machine.handle(.back), isTrue);
    expect(machine.getState(.browsing)!.isActive, isTrue);
  });

  test(
    'express entry skips verifying and reject routes through exit failed',
    () async {
      final hooks = _FakeCheckoutHooks();
      final (machine, errors) = buildCheckoutBlueprint(hooks).compile();
      expect(errors, isEmpty);
      machine!.start();

      expect(await machine.handle(.quickPay), isTrue);
      expect(machine.getState(.charging)!.isActive, isTrue);
      expect(machine.getState(.verifying)!.isActive, isFalse);
      expect(hooks.expressEntries, 1);

      expect(await machine.handle(.reject), isTrue);
      expect(machine.getState(.declined)!.isActive, isTrue);
      expect(hooks.paymentFailures, 1);

      expect(await machine.handle(.back), isTrue);
      expect(machine.getState(.browsing)!.isActive, isTrue);
    },
  );
}
