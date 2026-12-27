import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the checkout blueprint using typed `EntryPoint` and `ExitPoint`
/// border pseudostates.
PortMachineBlueprint<CheckoutState, CheckoutEvent, CheckoutEntry, CheckoutExit>
buildCheckoutBlueprint(CheckoutHooks hooks) =>
    PortMachineBlueprint<
      CheckoutState,
      CheckoutEvent,
      CheckoutEntry,
      CheckoutExit
    >(
      name: 'Checkout',
      root: .composite(
        id: .root,
        initial: .browsing,
        children: [
          .composite(
            id: .browsing,
            on: {
              .standardPay: .to(target: .payment),
              .quickPay: .to(target: .payment, entry: .express),
            },
          ),
          .composite(
            id: .payment,
            initial: .verifying,
            entryPoints: {
              .express: .to(
                target: .charging,
                action: (_, _) => hooks.onExpressEntry(),
              ),
            },
            exitPoints: {
              .paid: .to(target: .confirmed),
              .failed: .to(
                target: .declined,
                action: (_, _) => hooks.onPaymentFailed(),
              ),
            },
            children: [
              .composite(
                id: .verifying,
                on: {.verified: .to(target: .charging)},
              ),
              .composite(
                id: .charging,
                on: {
                  .charged: .to(exit: .paid),
                  .reject: .to(exit: .failed),
                },
              ),
            ],
          ),
          .composite(
            id: .confirmed,
            on: {.back: .to(target: .browsing)},
          ),
          .composite(
            id: .declined,
            on: {.back: .to(target: .browsing)},
          ),
        ],
      ),
    );
