import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prime_core/prime_core.dart';

import 'backend.dart';
import 'matching.dart';
import 'models.dart';

/// PrimeFind's state. Screens read only from [snapshot] (the encrypted copy on the
/// phone); [sync] refreshes it in the background and drains queued actions.
class FindStore extends ChangeNotifier {
  FindStore({required this.vault, this.backend});

  final Vault vault;

  /// Null until a server is configured / a user is signed in.
  FindBackend? backend;

  FindSnapshot? snapshot;
  DirectoryIndex index = DirectoryIndex(const []);
  SyncClock clock = const SyncClock();
  bool loaded = false;

  static const pageSize = 1000;
  static const maxLocationPages = 30;
  static const fullRefreshEvery = Duration(hours: 24);
  static const firstLocationWindow = Duration(days: 120);

  /// Overlap on the delta cursor, so rows written while a download was paging are
  /// fetched again next time instead of skipped (duplicates are harmless).
  static const cursorOverlap = Duration(minutes: 2);

  Future<void>? _running;
  final List<Timer> _followUps = [];

  bool get signedIn => snapshot != null;
  StaffProfile? get profile => snapshot?.profile;
  int get pendingActions => snapshot?.outbox.pending.length ?? 0;

  Future<void> load() async {
    final json = await vault.read();
    snapshot = json == null ? null : FindSnapshot.fromJson(json);
    _reindex();
    clock = SyncClock(lastSyncedAt: snapshot?.lastSyncedAt);
    loaded = true;
    notifyListeners();
  }

  void _reindex() => index = DirectoryIndex(snapshot?.devices.values ?? const []);

  Future<void> _save() async {
    final s = snapshot;
    if (s != null) await vault.write(s.toJson());
  }

  /// After a successful password sign-in: checks the role, starts a fresh copy
  /// (or keeps the existing one if it belongs to the same person) and syncs.
  Future<void> startSession(StaffProfile p) async {
    if (!p.isAdmin) {
      throw StateError('PrimeFind is for school admins and RoboKorda admins. Your account is a ${p.roleLabel.toLowerCase()}.');
    }
    if (snapshot == null || snapshot!.profile.userId != p.userId) {
      await vault.wipe();
      snapshot = FindSnapshot(profile: p);
    } else {
      snapshot!.profile = p;
    }
    _reindex();
    await _save();
    notifyListeners();
    unawaited(sync(full: true));
  }

  /// Logout or revoked account: the copy and its key are removed from the phone.
  Future<void> endSession() async {
    for (final t in _followUps) {
      t.cancel();
    }
    _followUps.clear();
    snapshot = null;
    _reindex();
    clock = const SyncClock();
    await vault.wipe();
    notifyListeners();
  }

  void setOffline(bool offline) {
    if (clock.offline == offline) return;
    clock = clock.copyWith(offline: offline);
    notifyListeners();
  }

  /// Downloads changes and sends queued actions. Safe to call often: concurrent
  /// calls share one run. Never throws; failures show in [clock].
  Future<void> sync({bool full = false}) {
    return _running ??= _sync(full: full).whenComplete(() => _running = null);
  }

  Future<void> _sync({required bool full}) async {
    final s = snapshot, api = backend;
    if (s == null || api == null) return;
    clock = clock.copyWith(syncing: true);
    notifyListeners();
    try {
      await s.outbox.drain((e) => _send(api, e), onChange: notifyListeners);
      _applyOutboxResults(s);
      await _save();

      final p = await api.profile();
      if (!p.isAdmin || p.userId != s.profile.userId) {
        await endSession(); // Role removed on the server: do not keep the data.
        return;
      }
      s.profile = p;
      s.schools
        ..clear()
        ..addAll(await api.schools());

      final now = DateTime.now().toUtc();
      final doFull = full || s.devicesCursor == null || s.lastFullAt == null || now.difference(s.lastFullAt!) > fullRefreshEvery;
      await _syncDevices(api, s, full: doFull);
      if (doFull) s.lastFullAt = now;
      await _syncLocations(api, s);

      s.lastSyncedAt = now;
      _reindex();
      await _save();
      clock = SyncClock(lastSyncedAt: now);
    } catch (e) {
      clock = clock.copyWith(syncing: false, offline: isOfflineError(e), lastError: _describe(e));
    } finally {
      if (clock.syncing) clock = clock.copyWith(syncing: false);
      notifyListeners();
    }
  }

  String _describe(Object e) => isOfflineError(e) ? 'No connection' : e.toString();

  Future<void> _syncDevices(FindBackend api, FindSnapshot s, {required bool full}) async {
    String? since;
    if (!full && s.devicesCursor != null) {
      final c = DateTime.tryParse(s.devicesCursor!);
      since = c?.subtract(cursorOverlap).toUtc().toIso8601String();
    }
    final fresh = <String, DeviceRecord>{};
    String? cursor = s.devicesCursor;
    for (var offset = 0;; offset += pageSize) {
      final rows = await api.devices(since: since, offset: offset, limit: pageSize);
      for (final r in rows) {
        final id = r['id'] as String;
        final existing = s.devices[id];
        final rec = existing == null ? DeviceRecord.fromRow(r) : (DeviceRecord.fromJson(existing.toJson())..applyRow(r));
        fresh[id] = rec;
        final u = r['updated_at'] as String?;
        if (u != null && (cursor == null || _after(u, cursor))) cursor = u;
      }
      if (rows.length < pageSize) break;
    }
    if (full) {
      // A full download is the complete list the user may see: anything missing
      // was deleted or moved to a school they cannot see.
      s.devices
        ..clear()
        ..addAll(fresh);
    } else {
      s.devices.addAll(fresh);
    }
    s.devicesCursor = cursor;
  }

  Future<void> _syncLocations(FindBackend api, FindSnapshot s) async {
    var since = s.locationsCursor ?? DateTime.now().toUtc().subtract(firstLocationWindow).toIso8601String();
    for (var page = 0; page < maxLocationPages; page++) {
      final rows = await api.locations(since: since, offset: 0, limit: pageSize);
      for (final r in rows) {
        final d = s.devices[r['device_id'] as String];
        final at = DateTime.tryParse(r['created_at'] as String);
        if (d != null && at != null && (d.locatedAt == null || !at.isBefore(d.locatedAt!))) {
          d
            ..lat = (r['lat'] as num).toDouble()
            ..lng = (r['lng'] as num).toDouble()
            ..accuracy = (r['accuracy'] as num?)?.toDouble()
            ..locatedAt = at;
        }
      }
      if (rows.isNotEmpty) since = rows.last['created_at'] as String;
      s.locationsCursor = since;
      if (rows.length < pageSize) break;
    }
  }

  static bool _after(String a, String b) {
    final da = DateTime.tryParse(a), db = DateTime.tryParse(b);
    return da != null && db != null && da.isAfter(db);
  }

  // ---- actions (work offline; sent by the outbox) ---------------------------

  Future<Map<String, dynamic>?> _send(FindBackend api, OutboxEntry e) async {
    final p = e.payload;
    switch (e.kind) {
      case 'set_lost':
        return api.setLost(
          deviceId: p['device_id'] as String,
          lost: p['lost'] as bool,
          alarm: (p['alarm'] as bool?) ?? false,
          message: (p['message'] as String?) ?? '',
        );
      case 'locate':
        await api.locate(deviceId: p['device_id'] as String, requestId: e.id);
        _scheduleFollowUps();
        return {'ok': true};
      default:
        throw PermanentFailure('Unknown action ${e.kind}');
    }
  }

  /// A PrimeBook answers a locate on its next connection; look again shortly.
  void _scheduleFollowUps() {
    for (final d in const [Duration(seconds: 45), Duration(minutes: 2), Duration(minutes: 5)]) {
      _followUps.add(Timer(d, () => sync()));
    }
  }

  /// Reflect sent lost/found actions in the copy until the next download confirms.
  void _applyOutboxResults(FindSnapshot s) {
    for (final e in s.outbox.entries) {
      if (e.kind != 'set_lost' || e.state != OutboxState.done) continue;
      final d = s.devices[e.payload['device_id']];
      if (d == null) continue;
      final lost = e.payload['lost'] as bool;
      if (d.updatedAt == null || DateTime.parse(d.updatedAt!).isBefore(e.finishedAt ?? e.createdAt)) {
        d.lostMode = lost;
        d.lostMessage = lost ? ((e.payload['message'] as String?) ?? '') : '';
      }
    }
  }

  Future<void> _queue(OutboxEntry e) async {
    final s = snapshot;
    if (s == null) return;
    s.outbox.add(e);
    await _save();
    notifyListeners();
    unawaited(sync());
  }

  Future<void> markLost(DeviceRecord d, {required String message, required bool alarm}) => _queue(OutboxEntry.create(
        'set_lost',
        {'device_id': d.id, 'lost': true, 'alarm': alarm, 'message': message},
        label: 'Mark lost: ${d.displayId}',
      ));

  Future<void> markFound(DeviceRecord d) => _queue(OutboxEntry.create(
        'set_lost',
        {'device_id': d.id, 'lost': false},
        label: 'Mark found: ${d.displayId}',
      ));

  Future<void> locate(DeviceRecord d) => _queue(OutboxEntry.create(
        'locate',
        {'device_id': d.id},
        label: 'Locate now: ${d.displayId}',
      ));

  List<OutboxEntry> actionsFor(String deviceId) =>
      (snapshot?.outbox.entries ?? const <OutboxEntry>[]).where((e) => e.payload['device_id'] == deviceId).toList().reversed.toList();

  /// The one-time recovery code from the latest "mark lost" this phone sent for
  /// the device, while it is still lost.
  String? recoveryCodeFor(DeviceRecord d) {
    if (!d.lostMode) return null;
    for (final e in actionsFor(d.id)) {
      if (e.kind != 'set_lost') continue;
      if (e.payload['lost'] != true) return null;
      if (e.state == OutboxState.done) return e.result?['recovery_code'] as String?;
    }
    return null;
  }

  DeviceRecord? device(String id) => snapshot?.devices[id];
  String schoolName(String id) => snapshot?.schoolName(id) ?? 'Unknown school';

  @override
  void dispose() {
    for (final t in _followUps) {
      t.cancel();
    }
    super.dispose();
  }
}
