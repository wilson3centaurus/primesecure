import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:prime_core/prime_core.dart';

import 'backend.dart';
import 'models.dart';

/// PrimeAdmin's state. Screens read only from [snapshot], the encrypted copy on
/// the phone. [sync] sends queued changes, then refreshes the directory and the
/// selected school. Changes show at once (marked "waiting to send") and work offline.
class AdminStore extends ChangeNotifier {
  AdminStore({required this.vault, this.backend, this.filesDir});

  final Vault vault;
  AdminBackend? backend;

  /// Where queued wallpaper pictures wait until they are uploaded (tests pass a temp dir).
  Directory? filesDir;

  AdminSnapshot? snapshot;
  DirectoryIndex index = DirectoryIndex(const []);
  SyncClock clock = const SyncClock();
  bool loaded = false;
  late final SyncRunner _runner = SyncRunner((full) => _sync(full: full));
  final List<Timer> _followUps = [];

  /// Usage covers the last 7 days of apps and 14 days of screen time.
  static const appUsageDays = 7;
  static const screenDays = 14;

  bool get signedIn => snapshot != null;
  StaffProfile? get profile => snapshot?.profile;
  int get pendingActions => snapshot?.outbox.pending.length ?? 0;
  String? get schoolId => snapshot?.schoolId;
  String schoolName(String? id) => snapshot?.schools[id] ?? 'Your school';
  SchoolData? get school => schoolId == null ? null : snapshot?.dataFor(schoolId!);
  List<DeviceRecord> get schoolDevices => snapshot?.devicesOf(schoolId).toList() ?? const [];
  DeviceRecord? device(String id) => snapshot?.devices[id];

  Future<void> load() async {
    final json = await vault.read();
    snapshot = json == null ? null : AdminSnapshot.fromJson(json);
    _reindex();
    clock = SyncClock(lastSyncedAt: snapshot?.lastSyncedAt);
    loaded = true;
    notifyListeners();
  }

  void _reindex() => index = DirectoryIndex(snapshot?.devicesOf(schoolId) ?? const []);

  Future<void> _save() async {
    final s = snapshot;
    if (s != null) await vault.write(s.toJson());
  }

  Future<void> startSession(StaffProfile p) async {
    if (!p.isAdmin) {
      throw StateError('PrimeAdmin is for school admins and RoboKorda admins. Your account is a ${p.roleLabel.toLowerCase()}.');
    }
    if (snapshot == null || snapshot!.profile.userId != p.userId) {
      await vault.wipe();
      snapshot = AdminSnapshot(profile: p);
    } else {
      snapshot!.profile = p;
    }
    _reindex();
    await _save();
    notifyListeners();
    unawaited(sync(full: true));
  }

  Future<void> endSession() async {
    for (final t in _followUps) {
      t.cancel();
    }
    _followUps.clear();
    snapshot = null;
    _reindex();
    clock = const SyncClock();
    await vault.wipe();
    final dir = await _filesDir();
    if (await dir.exists()) await dir.delete(recursive: true);
    notifyListeners();
  }

  /// RoboKorda admins: switch the school being managed (its data is fetched if missing).
  Future<void> selectSchool(String id) async {
    final s = snapshot;
    if (s == null || !s.profile.isRoboKorda || !s.schools.containsKey(id)) return;
    s.selectedSchoolId = id;
    _reindex();
    await _save();
    notifyListeners();
    unawaited(sync());
  }

  void setOffline(bool offline) {
    if (clock.offline == offline) return;
    clock = clock.copyWith(offline: offline);
    notifyListeners();
  }

  Future<void> sync({bool full = false}) => _runner(full: full);

  Future<void> _sync({required bool full}) async {
    final s = snapshot, api = backend;
    if (s == null || api == null) return;
    clock = clock.copyWith(syncing: true);
    notifyListeners();
    try {
      await s.outbox.drain((e) => _send(api, e), onChange: notifyListeners);
      await _save();

      final p = await api.profile();
      if (!p.isAdmin || p.userId != s.profile.userId) {
        await endSession();
        return;
      }
      s.profile = p;
      s.schools
        ..clear()
        ..addAll(await api.schools());
      final now = DateTime.now().toUtc();
      await syncDirectory(api, s, full: full, now: now);
      final id = s.schoolId;
      if (id != null) await _syncSchool(api, s, id, now);
      s.lastSyncedAt = now;
      _reindex();
      await _save();
      clock = SyncClock(lastSyncedAt: now);
    } catch (e) {
      clock = clock.copyWith(syncing: false, offline: isOfflineError(e), lastError: isOfflineError(e) ? 'No connection' : e.toString());
    } finally {
      if (clock.syncing) clock = clock.copyWith(syncing: false);
      notifyListeners();
    }
  }

  Future<void> _syncSchool(AdminBackend api, AdminSnapshot s, String id, DateTime now) async {
    String day(int back) => now.subtract(Duration(days: back)).toIso8601String().substring(0, 10);
    final ids = s.devicesOf(id).map((d) => d.id).toList();
    final results = await Future.wait([
      api.settings(id),
      api.apps(id),
      api.blocked(id),
      api.wallpapers(id),
      api.usage(ids, sinceDay: day(screenDays - 1), sinceAppDay: day(appUsageDays - 1)),
    ]);
    // Changes still waiting to send stay visible over the server's older answer.
    if (s.outbox.pending.any((e) => e.payload['school_id'] == id)) return;
    s.schoolData[id] = SchoolData(
      settings: results[0] as Map<String, dynamic>,
      apps: results[1] as List<AppItem>,
      blocked: results[2] as List<BlockedApp>,
      wallpapers: results[3] as Map<String, String>,
      usage: results[4] as UsageSummary,
      syncedAt: now,
    );
  }

  // ---- changes: queued, shown at once, sent by the outbox -------------------

  Future<Map<String, dynamic>?> _send(AdminBackend api, OutboxEntry e) async {
    final p = e.payload;
    String s(String k) => p[k] as String;
    switch (e.kind) {
      case 'set_lost':
        return api.setLost(deviceId: s('device_id'), lost: p['lost'] as bool, alarm: (p['alarm'] as bool?) ?? false, message: (p['message'] as String?) ?? '');
      case 'locate':
        await api.locate(deviceId: s('device_id'), requestId: e.id);
        _followUp();
      case 'set_status':
        await api.setStatus(deviceId: s('device_id'), status: s('status'), message: p['message'] as String?);
      case 'message':
        await api.sendMessage(deviceId: s('device_id'), requestId: e.id, title: s('title'), body: s('body'), from: s('from'));
      case 'app_enabled':
        final app = AppItem.fromJson(Map<String, dynamic>.from(p['app'] as Map));
        await api.setAppEnabled(schoolId: s('school_id'), app: app, enabled: p['enabled'] as bool);
      case 'block_apps':
        await api.blockApps(schoolId: s('school_id'), apps: [for (final a in p['apps'] as List) Map<String, String>.from(a as Map)]);
      case 'unblock_app':
        await api.unblockApp(s('removal_id'));
      case 'setting':
        await api.saveSetting(schoolId: s('school_id'), key: s('key'), value: p['value']);
      case 'wallpaper':
        await api.uploadWallpaper(schoolId: s('school_id'), id: e.id, filePath: s('file'), title: s('title'), mime: s('mime'));
        try {
          await File(s('file')).delete();
        } catch (_) {}
      default:
        throw PermanentFailure('Unknown action ${e.kind}');
    }
    return {'ok': true};
  }

  void _followUp() {
    for (final d in const [Duration(seconds: 45), Duration(minutes: 2), Duration(minutes: 5)]) {
      _followUps.add(Timer(d, () => sync()));
    }
  }

  Future<void> _queue(OutboxEntry e, {void Function(AdminSnapshot s)? apply}) async {
    final s = snapshot;
    if (s == null) return;
    apply?.call(s);
    s.outbox.add(e);
    await _save();
    notifyListeners();
    unawaited(sync());
  }

  List<OutboxEntry> actionsFor(String deviceId) =>
      (snapshot?.outbox.entries ?? const <OutboxEntry>[]).where((e) => e.payload['device_id'] == deviceId).toList().reversed.toList();

  bool pendingFor(bool Function(OutboxEntry e) test) => snapshot?.outbox.pending.any(test) ?? false;

  String? recoveryCodeFor(DeviceRecord d) {
    if (!d.lostMode) return null;
    for (final e in actionsFor(d.id)) {
      if (e.kind != 'set_lost') continue;
      if (e.payload['lost'] != true) return null;
      if (e.state == OutboxState.done) return e.result?['recovery_code'] as String?;
    }
    return null;
  }

  Future<void> markLost(DeviceRecord d, {required String message, required bool alarm}) => _queue(
        OutboxEntry.create('set_lost', {'device_id': d.id, 'lost': true, 'alarm': alarm, 'message': message}, label: 'Mark lost: ${d.displayId}'),
        apply: (_) => d
          ..lostMode = true
          ..lostMessage = message
          ..status = 'locked',
      );

  Future<void> markFound(DeviceRecord d) => _queue(
        OutboxEntry.create('set_lost', {'device_id': d.id, 'lost': false}, label: 'Mark found: ${d.displayId}'),
        apply: (_) => d
          ..lostMode = false
          ..lostMessage = '',
      );

  Future<void> locate(DeviceRecord d) => _queue(OutboxEntry.create('locate', {'device_id': d.id}, label: 'Locate now: ${d.displayId}'));

  static const statusLabels = {'active': 'Unlock', 'locked': 'Lock', 'suspended': 'Suspend'};

  Future<void> setStatus(DeviceRecord d, String status, {String? message}) => _queue(
        OutboxEntry.create('set_status', {'device_id': d.id, 'status': status, 'message': message}, label: '${statusLabels[status]}: ${d.displayId}'),
        apply: (_) => d.status = status,
      );

  Future<void> sendMessage(DeviceRecord d, {required String title, required String body}) => _queue(OutboxEntry.create(
        'message',
        {'device_id': d.id, 'title': title, 'body': body, 'from': profile?.fullName ?? profile?.email ?? 'School admin'},
        label: 'Message to ${d.hasStudent ? d.studentName : d.displayId}',
      ));

  Future<void> setAppEnabled(AppItem app, bool enabled) {
    final id = schoolId!;
    return _queue(
      OutboxEntry.create('app_enabled', {'school_id': id, 'app': app.toJson(), 'enabled': enabled}, label: '${enabled ? 'Offer' : 'Stop offering'} ${app.title}'),
      apply: (_) => app.enabled = enabled,
    );
  }

  Future<void> blockApps(List<({String packageName, String label})> apps) {
    final id = schoolId!;
    return _queue(
      OutboxEntry.create('block_apps', {
        'school_id': id,
        'apps': [for (final a in apps) {'package': a.packageName, 'label': a.label}],
      }, label: apps.length == 1 ? 'Block ${apps.single.label.isEmpty ? apps.single.packageName : apps.single.label}' : 'Block ${apps.length} apps'),
      apply: (s) {
        final list = s.dataFor(id).blocked;
        for (final a in apps) {
          if (list.every((b) => b.packageName != a.packageName)) list.add(BlockedApp(id: 'pending-${a.packageName}', packageName: a.packageName, label: a.label));
        }
      },
    );
  }

  Future<void> unblockApp(BlockedApp app) async {
    final id = schoolId!;
    final s = snapshot;
    if (s == null) return;
    // Unblocking a block that is itself still waiting to send just cancels it.
    if (app.id.startsWith('pending-')) {
      for (final e in s.outbox.pending.where((e) => e.kind == 'block_apps').toList()) {
        final apps = (e.payload['apps'] as List).where((a) => (a as Map)['package'] != app.packageName).toList();
        if (apps.isEmpty) {
          s.outbox.entries.remove(e);
        } else {
          e.payload['apps'] = apps;
        }
      }
      s.dataFor(id).blocked.removeWhere((b) => b.id == app.id);
      await _save();
      notifyListeners();
      return;
    }
    await _queue(
      OutboxEntry.create('unblock_app', {'school_id': id, 'removal_id': app.id}, label: 'Unblock ${app.name}'),
      apply: (s) => s.dataFor(id).blocked.removeWhere((b) => b.id == app.id),
    );
  }

  Future<void> saveSetting(String key, bool value, {required String title}) {
    final id = schoolId!;
    return _queue(
      OutboxEntry.create('setting', {'school_id': id, 'key': key, 'value': value}, label: '$title: ${value ? 'on' : 'off'}'),
      apply: (s) => s.dataFor(id).settings[key] = value,
    );
  }

  Future<Directory> _filesDir() async {
    filesDir ??= Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}queued-wallpapers');
    return filesDir!;
  }

  /// Copies the picture into the app's own folder first, so it can wait offline
  /// even if the gallery copy is moved or deleted.
  Future<void> uploadWallpaper(String sourcePath, {required String title, required String mime}) async {
    final id = schoolId!;
    final dir = await _filesDir();
    await dir.create(recursive: true);
    final entry = OutboxEntry.create('wallpaper', {'school_id': id, 'title': title, 'mime': mime}, label: 'Wallpaper: $title');
    final copy = await File(sourcePath).copy('${dir.path}${Platform.pathSeparator}${entry.id}');
    entry.payload['file'] = copy.path;
    await _queue(entry, apply: (s) => s.dataFor(id).wallpapers['pending-${entry.id}'] = '$title (waiting to upload)');
  }

  Future<List<({String packageName, String label, int devices})>> seenApps() => backend!.seenApps(schoolId!);

  @override
  void dispose() {
    for (final t in _followUps) {
      t.cancel();
    }
    super.dispose();
  }
}
