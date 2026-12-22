import 'dart:async';
import 'dart:io';

import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

/// What PrimeFind needs from the server. Everything goes through existing,
/// RLS-protected tables and functions; PrimeFind v1 needs no migration:
///  - `profiles` (who is signed in), `schools`, `devices`, `locations`: reads;
///  - `staff_set_lost(...)`: mark lost / found (school admins and RoboKorda admins);
///  - `commands` insert of type `locate`: ask a PrimeBook for its position.
abstract class FindBackend {
  Future<StaffProfile> profile();
  Future<Map<String, String>> schools();

  /// Devices ordered by (updated_at, id); [since] limits to updated_at > since.
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit});

  /// Locations ordered by (created_at, id) with created_at > [since].
  Future<List<Map<String, dynamic>>> locations({required String since, required int offset, required int limit});

  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''});
  Future<void> locate({required String deviceId, required String requestId});
}

class SupabaseFindBackend implements FindBackend {
  SupabaseFindBackend(this.db);
  final SupabaseClient db;

  static const _timeout = Duration(seconds: 30);

  @override
  Future<StaffProfile> profile() => StaffProfile.fetch(db).timeout(_timeout);

  @override
  Future<Map<String, String>> schools() async {
    final rows = await db.from('schools').select('id,name').timeout(_timeout);
    return {for (final r in rows) r['id'] as String: r['name'] as String};
  }

  @override
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit}) async {
    var q = db.from('devices').select(DeviceRecord.columns);
    if (since != null) q = q.gt('updated_at', since);
    final rows = await q.order('updated_at').order('id').range(offset, offset + limit - 1).timeout(_timeout);
    return List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<List<Map<String, dynamic>>> locations({required String since, required int offset, required int limit}) async {
    final rows = await db
        .from('locations')
        .select('device_id,lat,lng,accuracy,created_at')
        .gt('created_at', since)
        .order('created_at')
        .order('id')
        .range(offset, offset + limit - 1)
        .timeout(_timeout);
    return List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) async {
    try {
      final res = await db.rpc('staff_set_lost', params: {
        'p_device': deviceId,
        'p_lost': lost,
        'p_alarm': alarm,
        'p_message': message,
      }).timeout(_timeout);
      return Map<String, dynamic>.from(res as Map);
    } on PostgrestException catch (e) {
      throw _classify(e);
    }
  }

  @override
  Future<void> locate({required String deviceId, required String requestId}) async {
    try {
      await db.from('commands').insert({
        'device_id': deviceId,
        'type': 'locate',
        'status': 'pending',
        'created_by': db.auth.currentUser?.id,
        'payload': {'request_id': requestId, 'source': 'primefind'},
      }).timeout(_timeout);
    } on PostgrestException catch (e) {
      throw _classify(e);
    }
  }

  /// Permission and validation errors will not get better on retry; anything
  /// else (gateway errors, expired token mid-refresh) is retried later.
  Object _classify(PostgrestException e) {
    final code = e.code ?? '';
    if (code == '42501' || code.startsWith('22') || code.startsWith('23') || code == 'P0001') {
      return PermanentFailure(code == '42501'
          ? 'Only an admin of this PrimeBook\'s school can do that, and the PrimeBook must be enrolled.'
          : e.message);
    }
    return e;
  }
}

/// True for errors that mean "no usable connection right now".
bool isOfflineError(Object e) =>
    e is SocketException || e is TimeoutException || e is HttpException || e is AuthRetryableFetchException ||
    e.toString().contains('ClientException') || e.toString().contains('Failed host lookup');
