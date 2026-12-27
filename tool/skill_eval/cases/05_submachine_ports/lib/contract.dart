/// States for the checkout workflow.
enum CheckoutState {
  root,
  browsing,
  payment,
  verifying,
  charging,
  confirmed,
  declined,
}

/// Events for the checkout workflow.
enum CheckoutEvent { quickPay, standardPay, verified, charged, reject, back }

/// Typed EntryPoint ports on the `payment` submachine.
enum CheckoutEntry { express }

/// Typed ExitPoint ports on the `payment` submachine.
enum CheckoutExit { paid, failed }

/// External callbacks invoked by the checkout machine.
abstract interface class CheckoutHooks {
  /// Called when entering `payment` via `CheckoutEntry.express`.
  void onExpressEntry();

  /// Called when exiting `payment` via `CheckoutExit.failed`.
  void onPaymentFailed();
}
