import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prime_core/prime_core.dart';

class MemoryKeyStore implements VaultKeyStore {
  List<int>? key;
  @override
  Future<List<int>?> read() async => key;
  @override
  Future<void> write(List<int> k) async => key = k;
  @override
  Future<void> delete() async => key = null;
}

void main() {
  group('Vault', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('vault_test'));
    tearDown(() async => dir.delete(recursive: true));

    test('round-trips an encrypted document and the file is not plain text', () async {
      final keys = MemoryKeyStore();
      final vault = Vault(name: 'find', keyStore: keys, directory: dir);
      expect(await vault.read(), isNull);
      await vault.write({'student': 'Tendai Moyo', 'n': 3});
      expect(await vault.read(), {'student': 'Tendai Moyo', 'n': 3});
      final raw = await File('${dir.path}${Platform.pathSeparator}find.vault').readAsBytes();
      expect(String.fromCharCodes(raw).contains('Tendai'), isFalse);
    });

    test('a lost key reads as empty instead of crashing', () async {
      final keys = MemoryKeyStore();
      final vault = Vault(name: 'find', keyStore: keys, directory: dir);
      await vault.write({'a': 1});
      keys.key = null;
      expect(await vault.read(), isNull);
    });

    test('simultaneous writes run in order and the last one wins', () async {
      final vault = Vault(name: 'find', keyStore: MemoryKeyStore(), directory: dir);
      await Future.wait([for (var i = 0; i < 20; i++) vault.write({'n': i})]);
      expect(await vault.read(), {'n': 19});
    });

    test('wipe removes the copy and the key', () async {
      final keys = MemoryKeyStore();
      final vault = Vault(name: 'find', keyStore: keys, directory: dir);
      await vault.write({'a': 1});
      await vault.wipe();
      expect(keys.key, isNull);
      expect(await vault.read(), isNull);
    });
  });

  group('Outbox', () {
    test('sends in order; a network error stops the run and keeps entries queued', () async {
      final box = Outbox()
        ..add(OutboxEntry.create('a', {}))
        ..add(OutboxEntry.create('b', {}))
        ..add(OutboxEntry.create('c', {}));
      final sent = <String>[];
      await box.drain((e) async {
        if (e.kind == 'b') throw const SocketException('offline');
        sent.add(e.kind);
        return {'ok': true};
      });
      expect(sent, ['a']);
      expect(box.entries.map((e) => e.state), [OutboxState.done, OutboxState.queued, OutboxState.queued]);
      await box.drain((e) async => null);
      expect(box.pending, isEmpty);
    });

    test('a permanent failure marks only that entry failed', () async {
      final box = Outbox()
        ..add(OutboxEntry.create('a', {}))
        ..add(OutboxEntry.create('b', {}));
      await box.drain((e) async {
        if (e.kind == 'a') throw PermanentFailure('no permission');
        return null;
      });
      expect(box.entries[0].state, OutboxState.failed);
      expect(box.entries[0].error, 'no permission');
      expect(box.entries[1].state, OutboxState.done);
    });

    test('an entry saved mid-send is queued again after a restart', () {
      final e = OutboxEntry.create('a', {'x': 1})..state = OutboxState.sending;
      final back = Outbox.fromJson([e.toJson()]);
      expect(back.entries.single.state, OutboxState.queued);
      expect(back.entries.single.payload, {'x': 1});
    });
  });

  test('SyncClock describes freshness', () {
    final now = DateTime(2026, 12, 22, 15, 0);
    expect(const SyncClock().describe(now: now), contains('connect to the internet once'));
    final c = SyncClock(lastSyncedAt: DateTime(2026, 12, 22, 10, 42));
    expect(c.describe(now: now), 'Updated 10:42');
    expect(c.copyWith(offline: true).describe(now: now), 'Offline: showing what we had at 10:42');
    expect(SyncClock.when(DateTime(2026, 12, 21, 16, 5), now: now), 'yesterday 16:05');
  });

  test('newUuid is a v4 UUID', () {
    expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(newUuid()), isTrue);
  });
}
