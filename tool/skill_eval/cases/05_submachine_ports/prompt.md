# Case 05: Encapsulated Submachine Wired via `entryPoints` and `exitPoints`

Implement `buildCheckoutBlueprint` in `lib/solution.dart` matching
`lib/contract.dart` (do not modify `lib/contract.dart`).

## Requirements

- Return a typed
  `PortMachineBlueprint<CheckoutState, CheckoutEvent, CheckoutEntry, CheckoutExit>`.
- Root composite state `CheckoutState.root` starts in `CheckoutState.browsing`.
- `browsing`:
  - `CheckoutEvent.standardPay` transitions to `payment` (default initial
    entry).
  - `CheckoutEvent.quickPay` transitions to `payment` via entry port
    `entry: .express`.
- `payment` is an encapsulated composite state with `initial: .verifying`:
  - `entryPoints:` declares `.express` routing to `.charging` with action
    calling `hooks.onExpressEntry()`.
  - `exitPoints:` declares:
    - `.paid` routing to `.confirmed`.
    - `.failed` routing to `.declined` with action calling
      `hooks.onPaymentFailed()`.
  - Children:
    - `verifying`: `CheckoutEvent.verified` transitions to `charging`.
    - `charging`: `CheckoutEvent.charged` exits via `exit: .paid`;
      `CheckoutEvent.reject` exits via `exit: .failed` (note: a non-orthogonal
      composite `ExitPoint` accepts at most one incoming transition).
- `confirmed` and `declined` both transition back to `browsing` on
  `CheckoutEvent.back`.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthand syntax.
