import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prime_core/prime_core.dart';

import 'backend.dart';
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

  late final SyncRunner _runner = SyncRunner((full) => _sync(full: full));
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
  /// calls made during a run get one more run after it. Never throws; failures show in [clock].
  Future<void> sync({bool full = false}) {
    return _runner(full: full);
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
      await syncDirectory(api, s, full: full, now: now);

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
