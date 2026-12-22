import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/confirmed_evidence_pair.dart';

void main() {
  test('both confirmed sources are required; a legitimate empty live side works',
      () async {
    final live = StreamController<List<String>?>();
    final sample = StreamController<List<String>?>();
    final iterator = StreamIterator(ConfirmedEvidencePair.combine<
        List<String>, List<String>, List<String>>(
      live.stream, sample.stream, (a, b) => [...a, ...b],
    ));
    Future<List<String>?> event(StreamController<List<String>?> source,
        List<String>? value) async {
      final next = iterator.moveNext();
      source.add(value);
      expect(await next, isTrue);
      return iterator.current;
    }
    expect(await event(live, []), isNull);
    expect(await event(sample, ['sample']), ['sample']);
    expect(await event(live, ['real']), ['real', 'sample']);
    expect(await event(sample, null), isNull);
    expect(await event(live, ['new real']), isNull);
    expect(await event(sample, ['fresh sample']), ['new real', 'fresh sample']);
    await iterator.cancel();
    await live.close();
    await sample.close();
  });

  test('a failed source invalidates its previous value until reconfirmed', () async {
    final live = StreamController<int?>();
    final sample = StreamController<int?>();
    final values = <int?>[];
    final errors = <Object>[];
    final sub = ConfirmedEvidencePair.combine<int, int, int>(
      live.stream, sample.stream, (a, b) => a + b,
    ).listen(values.add, onError: (Object error) => errors.add(error));
    Future<void> settle() => Future<void>.delayed(Duration.zero);
    live.add(2);
    await settle();
    sample.add(3);
    await settle();
    expect(values.last, 5);
    sample.addError(StateError('sample permission denied'));
    await settle();
    expect(values.last, isNull);
    expect(errors, hasLength(1));
    live.add(7);
    await settle();
    expect(values.last, isNull);
    sample.add(4);
    await settle();
    expect(values.last, 11);
    await sub.cancel();
    await live.close();
    await sample.close();
  });
}
