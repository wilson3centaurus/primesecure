import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prime_core/prime_core.dart';
import 'package:prime_find/src/backend.dart';
import 'package:prime_find/src/matching.dart';
import 'package:prime_find/src/models.dart';
import 'package:prime_find/src/store.dart';

class MemoryKeyStore implements VaultKeyStore {
  List<int>? key;
  @override
  Future<List<int>?> read() async => key;
  @override
  Future<void> write(List<int> k) async => key = k;
  @override
  Future<void> delete() async => key = null;
}

Map<String, dynamic> row(String id, {String? prime, String? serial, String? student, String updated = '2026-12-22T08:00:00+00:00', String school = 's1', String status = 'active', bool lost = false}) => {
      'id': id, 'school_id': school, 'prime_id': prime, 'serial': serial, 'model': 'PrimeBook', 'student_name': student,
      'student_id': null, 'class_form': 2, 'class_section': 'B', 'form_level': '', 'class_name': '', 'status': status,
      'lost_mode': lost, 'lost_message': '', 'last_seen_at': updated, 'battery_level': 80, 'updated_at': updated,
    };

const admin = StaffProfile(userId: 'u1', email: 'a@school', role: StaffRole.superAdmin, fullName: 'Ada Admin');

class FakeBackend implements FindBackend {
  List<Map<String, dynamic>> deviceRows = [];
  List<Map<String, dynamic>> locationRows = [];
  StaffProfile who = admin;
  bool offline = false;
  final calls = <String>[];
  final sinceSeen = <String?>[];

  void _net() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<StaffProfile> profile() async { _net(); return who; }
  @override
  Future<Map<String, String>> schools() async { _net(); return {'s1': 'Rusununguko High', 's2': 'Other High'}; }
  @override
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit}) async {
    _net();
    sinceSeen.add(since);
    final rows = deviceRows.where((r) => since == null || DateTime.parse(r['updated_at'] as String).isAfter(DateTime.parse(since))).toList();
    return rows.skip(offset).take(limit).toList();
  }
  @override
  Future<List<Map<String, dynamic>>> locations({required String since, required int offset, required int limit}) async {
    _net();
    return locationRows.where((r) => DateTime.parse(r['created_at'] as String).isAfter(DateTime.parse(since))).take(limit).toList();
  }
  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) async {
    _net();
    calls.add('setLost $deviceId $lost');
    // Like the real staff_set_lost: the device row changes and updated_at moves on.
    final r = deviceRows.firstWhere((r) => r['id'] == deviceId);
    r['lost_mode'] = lost;
    r['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return {'ok': true, 'recovery_code': lost ? 'ABCD1234EFGH5678' : null};
  }
  @override
  Future<void> locate({required String deviceId, required String requestId}) async { _net(); calls.add('locate $deviceId'); }
}

void main() {
  group('matching', () {
    final index = DirectoryIndex([
      DeviceRecord.fromRow(row('d1', prime: 'PB-0012-34', serial: 'BH03005727', student: 'Tendai Moyo')),
      DeviceRecord.fromRow(row('d2', prime: 'PB-0099-10', serial: 'BH03009999', student: 'Rudo Chikore')),
    ]);

    test('normalises IDs', () => expect(normalizeId(' pb-0012 34 '), 'PB001234'));

    test('reads both PrimeBook QR formats', () {
      expect(primeIdFromQr('PB-0012-34'), 'PB-0012-34');
      expect(primeIdFromQr('primesecure:enrol?prime_id=PB-0012-34&code=123456'), 'PB-0012-34');
    });

    test('search ranks exact IDs, then partial IDs, then names', () {
      expect(index.search('pb001234').map((d) => d.id), ['d1']);
      expect(index.search('BH0300').map((d) => d.id).toSet(), {'d1', 'd2'});
      expect(index.search('rudo chik').map((d) => d.id), ['d2']);
      expect(index.search('   '), isEmpty);
    });

    test('OCR text finds IDs split across words and O/0 confusion', () {
      expect(index.fromText('ROBOKORDA\nPrime ID: PB 0012 34\nMade in India').map((d) => d.id), ['d1']);
      expect(index.fromText('S/N BHO3OO5727').map((d) => d.id), ['d1']);
      expect(index.fromText('nothing useful here'), isEmpty);
    });
  });

  group('store', () {
    late Directory dir;
    late FakeBackend api;
    late FindStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('find_test');
      api = FakeBackend();
      store = FindStore(vault: Vault(name: 'find', keyStore: MemoryKeyStore(), directory: dir), backend: api);
      await store.load();
    });
    tearDown(() async => dir.delete(recursive: true));

    test('first sync downloads everything; the copy survives a restart', () async {
      api.deviceRows = [row('d1', prime: 'PB1'), row('d2', prime: 'PB2')];
      api.locationRows = [
        {'device_id': 'd1', 'lat': -17.8, 'lng': 31.0, 'accuracy': 25, 'created_at': '2026-12-22T09:00:00+00:00'},
      ];
      await store.startSession(admin);
      await store.sync();
      expect(store.index.length, 2);
      expect(store.device('d1')!.hasLocation, isTrue);

      final again = FindStore(vault: store.vault, backend: null);
      await again.load();
      expect(again.index.length, 2);
      expect(again.device('d1')!.lat, -17.8);
      expect(again.clock.lastSyncedAt, isNotNull);
    });

    test('delta sync asks only for newer rows and keeps locations', () async {
      api.deviceRows = [row('d1', prime: 'PB1')];
      api.locationRows = [{'device_id': 'd1', 'lat': 1, 'lng': 2, 'accuracy': null, 'created_at': '2026-12-22T09:00:00+00:00'}];
      await store.startSession(admin);
      await store.sync();
      api.deviceRows = [row('d1', prime: 'PB1', student: 'New Name', updated: '2026-12-22T10:00:00+00:00')];
      api.sinceSeen.clear();
      await store.sync();
      expect(api.sinceSeen.single, isNotNull);
      expect(store.device('d1')!.studentName, 'New Name');
      expect(store.device('d1')!.lat, 1);
    });

    test('a full download drops PrimeBooks the user can no longer see', () async {
      api.deviceRows = [row('d1'), row('d2')];
      await store.startSession(admin);
      await store.sync();
      api.deviceRows = [row('d1')];
      await store.sync(full: true);
      expect(store.device('d2'), isNull);
    });

    test('offline: actions queue, the copy stays, and they send when back online', () async {
      api.deviceRows = [row('d1', prime: 'PB1')];
      await store.startSession(admin);
      await store.sync();
      api.offline = true;
      await store.markLost(store.device('d1')!, message: 'Return to office', alarm: false);
      await store.locate(store.device('d1')!);
      await store.sync();
      expect(store.pendingActions, 2);
      expect(store.clock.offline, isTrue);
      expect(store.index.length, 1);

      api.offline = false;
      await store.sync();
      expect(api.calls, ['setLost d1 true', 'locate d1']);
      expect(store.pendingActions, 0);
      expect(store.device('d1')!.lostMode, isTrue);
      expect(store.recoveryCodeFor(store.device('d1')!), 'ABCD1234EFGH5678');
    });

    test('a teacher cannot start a session; a revoked role wipes the copy', () async {
      expect(() => store.startSession(const StaffProfile(userId: 'u2', email: 't', role: StaffRole.teacher)), throwsStateError);
      api.deviceRows = [row('d1')];
      await store.startSession(admin);
      await store.sync();
      api.who = const StaffProfile(userId: 'u1', email: 'a', role: StaffRole.teacher);
      await store.sync();
      expect(store.signedIn, isFalse);
      expect(await store.vault.read(), isNull);
    });
  });
}
