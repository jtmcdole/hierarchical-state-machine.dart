import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

/// Helpers for resolving futures deterministically inside [FakeAsync].
extension FakeAsyncResolve on FakeAsync {
  /// Flushes pending microtasks and returns the completed value of [future].
  ///
  /// Rethrows synchronously if [future] completed with an error, or fails the
  /// test if [future] does not complete after flushing microtasks.
  T resolve<T>(Future<T> future) {
    var completed = false;
    late T value;
    Object? error;
    StackTrace? stackTrace;

    unawaited(
      future.then(
        (result) {
          completed = true;
          value = result;
        },
        onError: (Object err, StackTrace st) {
          completed = true;
          error = err;
          stackTrace = st;
        },
      ),
    );

    flushMicrotasks();

    if (!completed) {
      fail('Expected Future<$T> to complete after flushing microtasks');
    }
    if (error != null) {
      Error.throwWithStackTrace(error!, stackTrace!);
    }
    return value;
  }
}
