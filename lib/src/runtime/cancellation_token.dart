part of '../machine.dart';

/// Cooperative cancellation token passed to a state's `doActivity`.
///
/// The token is cancelled synchronously right before the state runs its `exit`
/// behavior, or immediately when the machine stops or terminates. Once
/// cancelled, the machine ignores any late return value or error from the
/// activity, so check the token to stop background work and release resources:
///
/// - **Loops and `await` checkpoints:** poll [isCancelled] before continuing.
/// - **Racing an async call:** `await Future.any([work, token.cancelled])`,
///   then check [isCancelled].
/// - **Immediate resource cleanup:** register teardown hooks with
///   [whenCancelled] (for example, aborting an HTTP client or cancelling a
///   `StreamSubscription`).
///
/// ```dart
/// doActivity: (token) async {
///   final sub = stream.listen(onData);
///   token.whenCancelled(sub.cancel);
///
///   while (!token.isCancelled) {
///     await Future.any([pollOnce(), token.cancelled]);
///   }
/// }
/// ```
final class CancellationToken {
  bool _isCancelled = false;
  Completer<void>? _completer;
  List<void Function()>? _callbacks;

  CancellationToken._();

  /// Whether this activity has been cancelled.
  bool get isCancelled => _isCancelled;

  /// A future that completes once this token is cancelled.
  ///
  /// Returns an already-completed future if [isCancelled] is already `true`.
  Future<void> get cancelled {
    if (_isCancelled) return Future.value();
    return (_completer ??= Completer<void>()).future;
  }

  /// Registers [callback] to run synchronously when this token is cancelled.
  ///
  /// If [isCancelled] is already `true`, [callback] is invoked immediately.
  void whenCancelled(void Function() callback) {
    if (_isCancelled) {
      callback();
      return;
    }
    (_callbacks ??= []).add(callback);
  }

  void _cancel({void Function(Object error, StackTrace stackTrace)? onError}) {
    if (_isCancelled) return;
    _isCancelled = true;

    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }

    final callbacks = _callbacks;
    _callbacks = null;
    if (callbacks == null) return;

    Object? firstError;
    StackTrace? firstStackTrace;
    for (final callback in callbacks) {
      final failure = _invokeCallback(callback, onError);
      if (failure != null && firstError == null) {
        (firstError, firstStackTrace) = failure;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  static (Object, StackTrace)? _invokeCallback(
    void Function() callback,
    void Function(Object error, StackTrace stackTrace)? onError,
  ) {
    try {
      callback();
    } catch (error, stackTrace) {
      try {
        onError?.call(error, stackTrace);
      } catch (observerError, observerStack) {
        return (observerError, observerStack);
      }
    }
    return null;
  }
}
