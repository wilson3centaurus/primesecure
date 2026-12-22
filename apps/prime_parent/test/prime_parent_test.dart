import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prime_core/prime_core.dart';
import 'package:prime_parent/src/api.dart';
import 'package:prime_parent/src/models.dart';
import 'package:prime_parent/src/store.dart';

class MemoryKeyStore implements VaultKeyStore {
  List<int>? key;
  @override
  Future<List<int>?> read() async => key;
  @override
  Future<void> write(List<int> k) async => key = k;
  @override
  Future<void> delete() async => key = null;
}

String today([int back = 0]) {
  final d = DateTime.now().subtract(Duration(days: back));
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

Map<String, dynamic> child(String id, String name, {int locatesLeft = 3}) => {
      'device_id': id, 'prime_id': 'PB-$id', 'student_name': name, 'class_form': 2, 'class_section': 'B',
      'school_name': 'Rusununguko High', 'status': 'active', 'lost_mode': false, 'battery_level': 15,
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      'location': {'lat': -17.83, 'lng': 31.05, 'accuracy': 12, 'at': DateTime.now().toUtc().toIso8601String()},
      'screen_days': [
        {'day': today(1), 'screen_ms': 1800000},
        {'day': today(), 'screen_ms': 3600000},
      ],
      'top_apps': [
        {'label': 'GeoGebra', 'ms': 900000},
      ],
      'locates_left': locatesLeft,
    };

/// Behaves like /api/parent/* for the tests.
class FakeParentApi implements ParentApi {
  bool offline = false;
  final validCodes = {'ABCDEFGHJKLM'};
  final children = <Map<String, dynamic>>[child('d1', 'Tendai Moyo')];
  final calls = <String>[];
  String? issued;
  int locatesLeft = 3;

  void _net() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<({String token, String studentName})> redeem({required String code, required String idLast4, required String label, String? currentToken}) async {
    _net();
    if (!validCodes.remove(code)) throw ParentApiError('invalid_code');
    if (idLast4 != '1F42') throw ParentApiError('id_mismatch', attemptsLeft: 4);
    issued = currentToken ?? 'a' * 64;
    return (token: issued!, studentName: 'Tendai Moyo');
  }

  @override
  Future<Map<String, dynamic>> home(String token) async {
    _net();
    if (token != issued) throw ParentApiError('signed_out', status: 401);
    return {
      'account': {'name': 'Rudo Moyo', 'phone': '+263771000001'},
      'children': [for (final c in children) {...c, 'locates_left': locatesLeft}],
    };
  }

  @override
  Future<int> locate(String token, String deviceId) async {
    _net();
    calls.add('locate $deviceId');
    if (locatesLeft == 0) throw ParentApiError('limit', status: 429);
    return --locatesLeft;
  }

  @override
  Future<void> signOut(String token) async {
    _net();
    calls.add('signOut');
    issued = null;
  }
}

void main() {
  test('ChildInfo reads the server answer', () {
    final c = ChildInfo(child('d1', 'Tendai Moyo'));
    expect(c.firstName, 'Tendai');
    expect(c.classLabel, 'Form 2B');
    expect(c.onlineAt(DateTime.now().toUtc()), isTrue);
    expect(c.location!.accuracy, 12);
    expect(c.screenDays[today()], 3600000);
    expect(c.topApps.single.label, 'GeoGebra');
    expect(duration(5400000), '1 h 30 min');
  });

  test('friendly errors give a next step', () {
    expect(friendlyError(ParentApiError('id_mismatch', attemptsLeft: 1)), contains('1 try left'));
    expect(friendlyError(ParentApiError('code_expired')), contains('new invite'));
    expect(friendlyError(const SocketException('x')), contains('No connection'));
  });

  group('store', () {
    late Directory dir;
    late FakeParentApi api;
    late ParentStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('parent_test');
      api = FakeParentApi();
      store = ParentStore(vault: Vault(name: 'parent', keyStore: MemoryKeyStore(), directory: dir), api: api);
      await store.load();
    });
    tearDown(() async {
      store.dispose();
      await dir.delete(recursive: true);
    });

    test('wrong ID is explained; the right one connects and downloads the child', () async {
      expect(await store.redeem('ABCDEFGHJKLM', '0000'), contains('4 tries left'));
      expect(store.signedIn, isFalse);
      api.validCodes.add('ABCDEFGHJKLM');
      expect(await store.redeem('ABCDEFGHJKLM', '1F42'), isNull);
      expect(store.signedIn, isTrue);
      expect(store.home!.parentFirstName, 'Rudo');
      expect(store.home!.children.single.studentName, 'Tendai Moyo');
    });

    test('opens offline from the encrypted copy', () async {
      await store.redeem('ABCDEFGHJKLM', '1F42');
      api.offline = true;
      final again = ParentStore(vault: store.vault, api: api);
      await again.load();
      expect(again.signedIn, isTrue);
      expect(again.home!.children.single.location!.accuracy, 12);
      await again.sync();
      expect(again.clock.offline, isTrue);
      expect(again.home!.children.single.studentName, 'Tendai Moyo');
      again.dispose();
    });

    test('Locate now waits for a connection, then sends once', () async {
      await store.redeem('ABCDEFGHJKLM', '1F42');
      api.offline = true;
      final c = store.home!.children.single;
      await store.locate(c);
      await store.locate(c); // a second tap while waiting is ignored
      await store.sync();
      expect(store.locatePending('d1'), isTrue);
      expect(api.calls, isEmpty);
      api.offline = false;
      await store.sync();
      expect(api.calls, ['locate d1']);
      expect(store.locatePending('d1'), isFalse);
      expect(store.home!.children.single.locatesLeft, 2);
    });

    test('the daily limit is explained, not retried', () async {
      await store.redeem('ABCDEFGHJKLM', '1F42');
      api.locatesLeft = 0;
      await store.locate(store.home!.children.single);
      await store.sync();
      expect(store.locatePending('d1'), isFalse);
      expect(store.locateProblem('d1'), contains("today's 3 Locate now"));
    });

    test('a session ended on the server wipes the phone', () async {
      await store.redeem('ABCDEFGHJKLM', '1F42');
      api.issued = 'revoked';
      await store.sync();
      expect(store.signedIn, isFalse);
      final again = ParentStore(vault: store.vault, api: api);
      await again.load();
      expect(again.signedIn, isFalse);
      again.dispose();
    });

    test('sign out forgets everything and ends the server session', () async {
      await store.redeem('ABCDEFGHJKLM', '1F42');
      await store.signOut();
      expect(store.signedIn, isFalse);
      expect(store.home, isNull);
      expect(api.calls, contains('signOut'));
    });
  });
}
