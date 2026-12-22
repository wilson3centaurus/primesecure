import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:prime_core/prime_core.dart';

void main() {
  test('a request during a run gets one more run after it, never a parallel one', () async {
    final gates = <Completer<void>>[];
    final runs = <bool>[];
    var active = 0, maxActive = 0;
    final runner = SyncRunner((full) async {
      runs.add(full);
      active++;
      maxActive = active > maxActive ? active : maxActive;
      final g = Completer<void>();
      gates.add(g);
      await g.future;
      active--;
    });

    final first = runner();
    final second = runner();
    final third = runner(full: true); // shares the second's extra run, which becomes full
    expect(identical(second, third), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(runs, [false]);

    gates[0].complete();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(runs, [false, true]);
    gates[1].complete();
    await third;
    expect(runs, [false, true]);
    expect(maxActive, 1);
    expect(runner.running, isFalse);
  });
}
