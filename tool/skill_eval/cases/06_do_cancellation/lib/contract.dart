/// States for the cancelable async worker machine.
enum WorkerState { root, idle, running, cancelled, finished }

/// Events for the cancelable async worker machine.
enum WorkerEvent { start, cancel }

/// External callbacks for the worker machine.
abstract interface class WorkerHooks {
  /// Executes one asynchronous step of the job.
  Future<void> runStep(int step);

  /// Called synchronously when `running` is cancelled before completing.
  void onAborted();

  /// Called when all steps complete normally.
  void onFinished();
}
