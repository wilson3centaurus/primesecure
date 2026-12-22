import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../outbox.dart';
import 'device_record.dart';

/// Reads the PrimeBook directory from the server. All under the existing RLS:
/// a RoboKorda admin sees every school, a school admin their own.
abstract class DirectorySource {
  /// Devices ordered by (updated_at, id); [since] limits to updated_at > since.
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit});

  /// Locations ordered by (created_at, id) with created_at > [since].
  Future<List<Map<String, dynamic>>> locations({required String since, required int offset, required int limit});
}

/// The part of an app's saved copy that holds the directory.
abstract class DirectoryHolder {
  Map<String, DeviceRecord> get devices;
  String? devicesCursor;
  String? locationsCursor;
  DateTime? lastFullAt;
}

const directoryPageSize = 1000;
const directoryMaxLocationPages = 30;
const directoryFullRefreshEvery = Duration(hours: 24);
const directoryFirstLocationWindow = Duration(days: 120);

/// Overlap on the delta cursor, so rows written while a download was paging are
/// fetched again next time instead of skipped (duplicates are harmless).
const directoryCursorOverlap = Duration(minutes: 2);

/// Brings [h] up to date: devices changed since the cursor (or everything, once a
/// day or when [full]), then new locations. A full download replaces the list, so
/// PrimeBooks deleted or moved to a school the user cannot see disappear.
Future<void> syncDirectory(DirectorySource api, DirectoryHolder h, {bool full = false, DateTime? now}) async {
  final at = (now ?? DateTime.now()).toUtc();
  final doFull = full || h.devicesCursor == null || h.lastFullAt == null || at.difference(h.lastFullAt!) > directoryFullRefreshEvery;

  String? since;
  if (!doFull) since = DateTime.tryParse(h.devicesCursor!)?.subtract(directoryCursorOverlap).toUtc().toIso8601String();
  final fresh = <String, DeviceRecord>{};
  String? cursor = h.devicesCursor;
  for (var offset = 0;; offset += directoryPageSize) {
    final rows = await api.devices(since: since, offset: offset, limit: directoryPageSize);
    for (final r in rows) {
      final id = r['id'] as String;
      final existing = h.devices[id];
      fresh[id] = existing == null ? DeviceRecord.fromRow(r) : (DeviceRecord.fromJson(existing.toJson())..applyRow(r));
      final u = r['updated_at'] as String?;
      if (u != null && (cursor == null || _after(u, cursor))) cursor = u;
    }
    if (rows.length < directoryPageSize) break;
  }
  if (doFull) h.devices.clear();
  h.devices.addAll(fresh);
  h.devicesCursor = cursor;
  if (doFull) h.lastFullAt = at;

  var locSince = h.locationsCursor ?? at.subtract(directoryFirstLocationWindow).toIso8601String();
  for (var page = 0; page < directoryMaxLocationPages; page++) {
    final rows = await api.locations(since: locSince, offset: 0, limit: directoryPageSize);
    for (final r in rows) {
      final d = h.devices[r['device_id'] as String];
      final when = DateTime.tryParse(r['created_at'] as String);
      if (d != null && when != null && (d.locatedAt == null || !when.isBefore(d.locatedAt!))) {
        d
          ..lat = (r['lat'] as num).toDouble()
          ..lng = (r['lng'] as num).toDouble()
          ..accuracy = (r['accuracy'] as num?)?.toDouble()
          ..locatedAt = when;
      }
    }
    if (rows.isNotEmpty) locSince = rows.last['created_at'] as String;
    h.locationsCursor = locSince;
    if (rows.length < directoryPageSize) break;
  }
}

bool _after(String a, String b) {
  final da = DateTime.tryParse(a), db = DateTime.tryParse(b);
  return da != null && db != null && da.isAfter(db);
}

const supabaseTimeout = Duration(seconds: 30);

class SupabaseDirectorySource implements DirectorySource {
  SupabaseDirectorySource(this.db);
  final SupabaseClient db;

  @override
  Future<List<Map<String, dynamic>>> devices({String? since, required int offset, required int limit}) async {
    var q = db.from('devices').select(DeviceRecord.columns);
    if (since != null) q = q.gt('updated_at', since);
    final rows = await q.order('updated_at').order('id').range(offset, offset + limit - 1).timeout(supabaseTimeout);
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
        .timeout(supabaseTimeout);
    return List<Map<String, dynamic>>.from(rows);
  }
}

/// True for errors that mean "no usable connection right now".
bool isOfflineError(Object e) =>
    e is SocketException ||
    e is TimeoutException ||
    e is HttpException ||
    e is AuthRetryableFetchException ||
    e.toString().contains('ClientException') ||
    e.toString().contains('Failed host lookup');

/// Permission and validation errors will not get better on retry; anything else
/// (gateway errors, an expired token mid-refresh) is retried later by the outbox.
Object classifyPostgrest(PostgrestException e) {
  final code = e.code ?? '';
  if (code == '42501' || code.startsWith('22') || code.startsWith('23') || code == 'P0001' || code == 'PGRST116') {
    return PermanentFailure(code == '42501' ? 'Only an admin of this PrimeBook\'s school can do that.' : e.message);
  }
  return e;
}

/// Runs a server call and turns permanent PostgREST errors into [PermanentFailure].
Future<T> staffCall<T>(Future<T> Function() call) async {
  try {
    return await call().timeout(supabaseTimeout);
  } on PostgrestException catch (e) {
    throw classifyPostgrest(e);
  } on StorageException catch (e) {
    final status = int.tryParse(e.statusCode ?? '');
    if (status != null && status >= 400 && status < 500) throw PermanentFailure(e.message);
    rethrow;
  }
}
