import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prime_core/prime_core.dart';

import 'api.dart';
import 'models.dart';

/// PrimeParent's state. Screens read only the encrypted copy on the phone; the
/// network refreshes it and sends queued "Locate now" requests. Opening the app never
/// waits for the internet.
class ParentStore extends ChangeNotifier {
  ParentStore({required this.vault, required this.api});

  final Vault vault;
  final ParentApi api;

  String? token;
  ParentHome? home;
  Outbox outbox = Outbox();
  SyncClock clock = const SyncClock();
  bool loaded = false;

  /// An invite code that arrived by link (primeparent://invite?code=...), for the
  /// connect screen to prefill.
  final ValueNotifier<String?> incomingCode = ValueNotifier(null);

  late final SyncRunner _runner = SyncRunner((_) => _sync());
  final List<Timer> _followUps = [];

  bool get signedIn => token != null;
  int get pendingActions => outbox.pending.length;

  Future<void> load() async {
    final j = await vault.read();
    if (j != null && j['token'] is String) {
      token = j['token'] as String;
      if (j['home'] is Map) home = ParentHome(Map<String, dynamic>.from(j['home'] as Map));
      outbox = Outbox.fromJson(j['outbox'] as List?);
      final at = j['synced_at'] is String ? DateTime.tryParse(j['synced_at'] as String) : null;
      clock = SyncClock(lastSyncedAt: at);
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final t = token;
    if (t == null) return;
    await vault.write({
      'token': t,
      'home': home?.toJson(),
      'outbox': outbox.toJson(),
      'synced_at': clock.lastSyncedAt?.toIso8601String(),
    });
  }

  void setOffline(bool offline) {
    if (clock.offline == offline) return;
    clock = clock.copyWith(offline: offline);
    notifyListeners();
  }

  /// Connects this phone with an invite code. Needs the internet (the code is checked
  /// on the server). Returns null on success, otherwise words to show the parent.
  Future<String?> redeem(String code, String idLast4, {String label = ''}) async {
    try {
      final r = await api.redeem(code: code, idLast4: idLast4, label: label, currentToken: token);
      token = r.token;
      incomingCode.value = null;
      await _save();
      notifyListeners();
      await sync();
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> sync() => _runner();

  Future<void> _sync() async {
    final t = token;
    if (t == null) return;
    clock = clock.copyWith(syncing: true);
    notifyListeners();
    try {
      await outbox.drain((e) => _send(t, e), onChange: notifyListeners);
      final json = await api.home(t);
      if (token != t) return; // signed out meanwhile
      home = ParentHome(json);
      final now = DateTime.now().toUtc();
      clock = SyncClock(lastSyncedAt: now);
      await _save();
    } on ParentApiError catch (e) {
      if (e.signedOut) {
        await signOut(server: false);
        return;
      }
      clock = clock.copyWith(syncing: false, lastError: friendlyError(e));
    } catch (e) {
      clock = clock.copyWith(syncing: false, offline: true, lastError: 'No connection');
    } finally {
      if (clock.syncing) clock = clock.copyWith(syncing: false);
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> _send(String t, OutboxEntry e) async {
    switch (e.kind) {
      case 'locate':
        final id = e.payload['device_id'] as String;
        try {
          final left = await api.locate(t, id);
          home?.child(id)?.locatesLeft = left;
          // The location arrives once the PrimeBook answers: look again a few times.
          for (final d in const [Duration(seconds: 45), Duration(minutes: 2), Duration(minutes: 5)]) {
            _followUps.add(Timer(d, sync));
          }
          return {'locates_left': left};
        } on ParentApiError catch (err) {
          if (err.signedOut) rethrow;
          if (err.code == 'limit') home?.child(id)?.locatesLeft = 0;
          throw PermanentFailure(friendlyError(err, child: home?.child(id)?.firstName ?? 'your child'));
        }
      default:
        throw PermanentFailure('Unknown action ${e.kind}');
    }
  }

  /// "Locate now": queued, so it is sent as soon as there is internet.
  Future<void> locate(ChildInfo child) async {
    if (locatePending(child.deviceId)) return;
    outbox.add(OutboxEntry.create('locate', {'device_id': child.deviceId}, label: 'Locate ${child.firstName}\'s PrimeBook'));
    await _save();
    notifyListeners();
    unawaited(sync());
  }

  bool locatePending(String deviceId) => outbox.pending.any((e) => e.kind == 'locate' && e.payload['device_id'] == deviceId);

  /// The last finished locate for this child, if it failed (to show why).
  String? locateProblem(String deviceId) {
    for (final e in outbox.entries.reversed) {
      if (e.kind != 'locate' || e.payload['device_id'] != deviceId) continue;
      return e.state == OutboxState.failed ? e.error : null;
    }
    return null;
  }

  /// Forgets everything on this phone. [server]: also end the session on the server.
  Future<void> signOut({bool server = true}) async {
    final t = token;
    token = null;
    home = null;
    outbox = Outbox();
    clock = const SyncClock();
    for (final timer in _followUps) {
      timer.cancel();
    }
    _followUps.clear();
    await vault.wipe();
    notifyListeners();
    if (server && t != null) {
      try {
        await api.signOut(t);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    for (final timer in _followUps) {
      timer.cancel();
    }
    incomingCode.dispose();
    super.dispose();
  }
}
