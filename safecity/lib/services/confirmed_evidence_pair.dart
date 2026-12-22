import 'dart:async';

/// Combine independent server-confirmed streams. Null means unavailable.
/// Never turn a missing/failed side into an empty list or stale confirmed data.
class ConfirmedEvidencePair {
  ConfirmedEvidencePair._();

  static Stream<R?> combine<A extends Object, B extends Object, R extends Object>(
    Stream<A?> first,
    Stream<B?> second,
    R Function(A, B) join,
  ) {
    A? a;
    B? b;
    StreamSubscription<A?>? left;
    StreamSubscription<B?>? right;
    var cancelled = false;
    var leftDone = false;
    var rightDone = false;
    late final StreamController<R?> output;

    void publish() {
      if (cancelled || output.isClosed) return;
      final x = a;
      final y = b;
      output.add(x == null || y == null ? null : join(x, y));
    }

    void fail(Object error, StackTrace stack, bool isLeft) {
      if (cancelled || output.isClosed) return;
      if (isLeft) {
        a = null;
      } else {
        b = null;
      }
      publish();
      output.addError(error, stack);
    }

    void done(bool isLeft) {
      if (isLeft) {
        leftDone = true;
        a = null;
      } else {
        rightDone = true;
        b = null;
      }
      publish();
      if (leftDone && rightDone && !output.isClosed && !cancelled) {
        unawaited(output.close());
      }
    }

    output = StreamController<R?>(
      onListen: () {
        left = first.listen((value) {
          a = value;
          publish();
        }, onError: (Object error, StackTrace stack) => fail(error, stack, true),
            onDone: () => done(true));
        right = second.listen((value) {
          b = value;
          publish();
        }, onError: (Object error, StackTrace stack) => fail(error, stack, false),
            onDone: () => done(false));
      },
      onCancel: () async {
        cancelled = true;
        await left?.cancel();
        await right?.cancel();
      },
    );
    return output.stream;
  }
}
