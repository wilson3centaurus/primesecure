import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prime_admin/src/backend.dart';
import 'package:prime_admin/src/models.dart';
import 'package:prime_admin/src/store.dart';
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

Map<String, dynamic> row(String id, {String school = 's1', String status = 'active', bool lost = false, String? student}) => {
      'id': id, 'school_id': school, 'prime_id': 'PB-$id', 'serial': 'SN$id', 'model': 'PrimeBook', 'student_name': student,
      'student_id': null, 'class_form': 2, 'class_section': 'B', 'form_level': '', 'class_name': '', 'status': status,
      'lost_mode': lost, 'lost_message': '', 'last_seen_at': DateTime.now().toUtc().toIso8601String(), 'battery_level': 80,
      'updated_at': '2026-12-22T08:00:00+00:00',
    };

const schoolAdmin = StaffProfile(userId: 'u1', email: 'head@school', role: StaffRole.schoolAdmin, schoolId: 's1', fullName: 'Mrs Head');

/// Behaves like the server for the calls PrimeAdmin makes; `offline` makes every
/// call fail the way a phone without internet does.
class FakeAdminBackend implements AdminBackend {
  bool offline = false;
  StaffProfile who = schoolAdmin;
  List<Map<String, dynamic>> deviceRows = [];
  final settingsBySchool = <String, Map<String, dynamic>>{'s1': {'block_usb_storage': false}};
  final blockedRows = <BlockedApp>[];
  final calls = <String>[];
  final usageAsked = <List<String>>[];
  final statusRefusals = <String>{};

  void _net() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<StaffProfile> profile() async { _net(); return who; }
  @override
  Future<Map<String, String>> schools() async { _net(); return {'s1': 'Rusununguko High'}; }
  @override
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit}) async {
    _net();
    return deviceRows.skip(offset).take(limit).toList();
  }
  @override
  Future<List<Map<String, dynamic>>> locations({required String since, required int offset, required int limit}) async { _net(); return []; }
  @override
  Future<Map<String, dynamic>> settings(String schoolId) async { _net(); return Map.of(settingsBySchool[schoolId] ?? {}); }
  @override
  Future<List<AppItem>> apps(String schoolId) async { _net(); return [AppItem(id: 'a1', title: 'GeoGebra', packageName: 'org.geogebra', enabled: false)]; }
  @override
  Future<List<BlockedApp>> blocked(String schoolId) async { _net(); return List.of(blockedRows); }
  @override
  Future<Map<String, String>> wallpapers(String schoolId) async { _net(); return {}; }
  @override
  Future<UsageSummary> usage(List<String> deviceIds, {required String sinceDay, required String sinceAppDay}) async {
    _net();
    usageAsked.add(deviceIds);
    return UsageSummary.fromRows([
      for (final id in deviceIds) {'device_id': id, 'day': sinceDay, 'screen_ms': id == 'd2' ? 7200000 : 3600000},
    ], []);
  }
  @override
  Future<List<({String packageName, String label, int devices})>> seenApps(String schoolId) async { _net(); return []; }
  @override
  Future<void> setAppEnabled({required String schoolId, required AppItem app, required bool enabled}) async { _net(); calls.add('app ${app.id} $enabled'); }
  @override
  Future<void> blockApps({required String schoolId, required List<Map<String, String>> apps}) async {
    _net();
    calls.add('block ${apps.map((a) => a['package']).join(',')}');
    for (final a in apps) {
      blockedRows.add(BlockedApp(id: 'r-${a['package']}', packageName: a['package']!, label: a['label'] ?? ''));
    }
  }
  @override
  Future<void> unblockApp(String removalId) async { _net(); calls.add('unblock $removalId'); blockedRows.removeWhere((b) => b.id == removalId); }
  @override
  Future<void> saveSetting({required String schoolId, required String key, required Object? value}) async {
    _net();
    calls.add('setting $key $value');
    (settingsBySchool[schoolId] ??= {})[key] = value;
  }
  @override
  Future<void> uploadWallpaper({required String schoolId, required String id, required String filePath, required String title, required String mime}) async {
    _net();
    if (!await File(filePath).exists()) throw PermanentFailure('missing');
    calls.add('wallpaper $title $mime');
  }
  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) async {
    _net();
    calls.add('setLost $deviceId $lost');
    return {'ok': true, 'recovery_code': lost ? 'ABCD1234EFGH5678' : null};
  }
  @override
  Future<void> locate({required String deviceId, required String requestId}) async { _net(); calls.add('locate $deviceId'); }
  @override
  Future<void> setStatus({required String deviceId, required String status, String? message}) async {
    _net();
    if (statusRefusals.contains(deviceId)) throw PermanentFailure('This PrimeBook is reported lost. Mark it found first.');
    calls.add('status $deviceId $status');
  }
  @override
  Future<void> sendMessage({required String deviceId, required String requestId, required String title, required String body, required String from}) async {
    _net();
    calls.add('message $deviceId $title');
  }
}

void main() {
  group('usage', () {
    test('adds up screen time per day and per device, and ranks apps', () {
      final u = UsageSummary.fromRows([
        {'device_id': 'd1', 'day': '2026-12-21', 'screen_ms': 1000},
        {'device_id': 'd1', 'day': '2026-12-22', 'screen_ms': 2000},
        {'device_id': 'd2', 'day': '2026-12-22', 'screen_ms': 5000},
        {'device_id': 'd3', 'day': '2026-12-22', 'screen_ms': 0},
      ], [
        {'device_id': 'd1', 'day': '2026-12-22', 'package': 'org.geogebra', 'label': 'GeoGebra', 'foreground_ms': 600},
        {'device_id': 'd2', 'day': '2026-12-22', 'package': 'org.geogebra', 'label': 'GeoGebra', 'foreground_ms': 400},
        {'device_id': 'd2', 'day': '2026-12-22', 'package': 'com.android.chrome', 'label': '', 'foreground_ms': 700},
      ]);
      expect(u.schoolDayMs, {'2026-12-21': 1000, '2026-12-22': 7000});
      expect(u.deviceTotalMs('d1'), 3000);
      expect(u.mostActive().map((e) => e.key), ['d2', 'd1']);
      expect(u.topApps.first.label, 'GeoGebra');
      expect(u.topApps.first.ms, 1000);
      expect(u.topApps.first.devices, 2);
      expect(u.topApps.last.label, 'com.android.chrome');
      expect(u.deviceTopApps['d2']!.first.packageName, 'com.android.chrome');
      final back = UsageSummary.fromJson(u.toJson());
      expect(back.mostActive().map((e) => e.key), ['d2', 'd1']);
    });
  });

  group('store', () {
    late Directory dir;
    late FakeAdminBackend api;
    late AdminStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('admin_test');
      api = FakeAdminBackend()..deviceRows = [row('d1', student: 'Tendai Moyo'), row('d2', student: 'Rudo Chikore'), row('x1', school: 's2')];
      store = AdminStore(
        vault: Vault(name: 'admin', keyStore: MemoryKeyStore(), directory: dir),
        backend: api,
        filesDir: Directory('${dir.path}${Platform.pathSeparator}queued'),
      );
      await store.load();
      await store.startSession(schoolAdmin);
    });
    tearDown(() async {
      store.dispose();
      await dir.delete(recursive: true);
    });

    test('downloads only the admin\'s school, and the copy opens offline after a restart', () async {
      await store.sync();
      expect(store.schoolDevices.map((d) => d.id).toSet(), {'d1', 'd2'});
      expect(api.usageAsked.last.toSet(), {'d1', 'd2'});
      expect(store.school!.usage.mostActive().first.key, 'd2');
      expect(store.school!.apps.single.title, 'GeoGebra');

      final again = AdminStore(vault: store.vault);
      await again.load();
      expect(again.signedIn, isTrue);
      expect(again.schoolDevices.length, 2);
      expect(again.school!.usage.mostActive().first.key, 'd2');
      expect(again.index.search('rudo').single.id, 'd2');
      again.dispose();
    });

    test('a change made offline shows at once, waits, then sends', () async {
      await store.sync();
      api.offline = true;
      await store.saveSetting('block_usb_storage', true, title: 'Block USB');
      expect(store.school!.settings['block_usb_storage'], isTrue);
      expect(store.pendingActions, 1);
      await store.sync();
      expect(store.clock.offline, isTrue);
      expect(store.pendingActions, 1);
      expect(store.school!.settings['block_usb_storage'], isTrue);
      expect(api.calls, isEmpty);

      // A sync while the change waits must not put the server's old value back.
      api.offline = false;
      await store.sync();
      expect(api.calls, ['setting block_usb_storage true']);
      expect(store.pendingActions, 0);
      expect(store.school!.settings['block_usb_storage'], isTrue);
    });

    test('unblocking an app whose block has not sent yet cancels it', () async {
      await store.sync();
      api.offline = true;
      await store.blockApps([(packageName: 'com.game.one', label: 'Game One'), (packageName: 'com.game.two', label: 'Game Two')]);
      expect(store.school!.blocked.map((b) => b.packageName), ['com.game.one', 'com.game.two']);
      await store.unblockApp(store.school!.blocked.first);
      expect(store.school!.blocked.map((b) => b.packageName), ['com.game.two']);

      api.offline = false;
      await store.sync();
      expect(api.calls, ['block com.game.two']);
      expect(store.school!.blocked.single.id, 'r-com.game.two');

      await store.unblockApp(store.school!.blocked.single);
      await store.sync();
      expect(api.calls.last, 'unblock r-com.game.two');
      expect(store.school!.blocked, isEmpty);
    });

    test('a refused action is marked failed and does not hold up the rest', () async {
      await store.sync();
      api.statusRefusals.add('d1');
      api.offline = true;
      await store.setStatus(store.device('d1')!, 'active');
      await store.setStatus(store.device('d2')!, 'locked', message: 'See the office');
      api.offline = false;
      await store.sync();
      expect(api.calls, ['status d2 locked']);
      expect(store.pendingActions, 0);
      final failed = store.actionsFor('d1').single;
      expect(failed.state, OutboxState.failed);
    });

    test('a wallpaper picked offline is kept in the app and uploaded later', () async {
      await store.sync();
      final picked = File('${dir.path}${Platform.pathSeparator}photo.jpg')..writeAsBytesSync(List.filled(64, 7));
      api.offline = true;
      await store.uploadWallpaper(picked.path, title: 'Sports day', mime: 'image/jpeg');
      picked.deleteSync(); // the gallery copy may go away; ours must not
      expect(store.school!.wallpapers.values.single, contains('Sports day'));

      api.offline = false;
      await store.sync();
      expect(api.calls, ['wallpaper Sports day image/jpeg']);
      expect(Directory('${dir.path}${Platform.pathSeparator}queued').listSync(), isEmpty);
    });

    test('losing the admin role wipes the copy', () async {
      await store.sync();
      api.who = const StaffProfile(userId: 'u1', email: 'head@school', role: StaffRole.teacher, schoolId: 's1');
      await store.sync();
      expect(store.signedIn, isFalse);
      final again = AdminStore(vault: store.vault);
      await again.load();
      expect(again.signedIn, isFalse);
      again.dispose();
    });
  });
}
