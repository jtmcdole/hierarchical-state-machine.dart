/// States for the fetch-with-retry workflow.
enum FetchState { root, idle, fetching, evaluate, succeeded, retrying, failed }

/// Events for the fetch-with-retry workflow.
enum FetchEvent { start, response, reset }

/// External hooks for the fetch machine.
abstract interface class FetchHooks {
  /// Whether the latest response succeeded.
  bool get isResponseOk;

  /// Whether another retry attempt is allowed.
  bool get canRetry;

  /// Called when entering `fetching`.
  void onAttemptStarted();

  /// Called when the 5-second fetch timeout fires.
  void onTimedOut();
}
