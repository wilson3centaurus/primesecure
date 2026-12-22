import 'dart:io';

import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

/// What PrimeAdmin needs from the server. Everything goes through the tables and
/// functions the dashboard already uses, under the same RLS (`can_manage_school`):
/// no migration.
abstract class AdminBackend implements DirectorySource, StaffActions {
  Future<StaffProfile> profile();
  Future<Map<String, String>> schools();

  // Reads for one school.
  Future<Map<String, dynamic>> settings(String schoolId);
  Future<List<AppItem>> apps(String schoolId);
  Future<List<BlockedApp>> blocked(String schoolId);
  Future<Map<String, String>> wallpapers(String schoolId);
  Future<UsageSummary> usage(List<String> deviceIds, {required String sinceDay, required String sinceAppDay});

  /// Apps the school's PrimeBooks report as installed (online only: for picking
  /// an app to block).
  Future<List<({String packageName, String label, int devices})>> seenApps(String schoolId);

  // Changes (sent by the outbox).
  Future<void> setAppEnabled({required String schoolId, required AppItem app, required bool enabled});
  Future<void> blockApps({required String schoolId, required List<Map<String, String>> apps});
  Future<void> unblockApp(String removalId);
  Future<void> saveSetting({required String schoolId, required String key, required Object? value});
  Future<void> uploadWallpaper({required String schoolId, required String id, required String filePath, required String title, required String mime});
}

class SupabaseAdminBackend extends SupabaseDirectorySource implements AdminBackend {
  SupabaseAdminBackend(super.db) : _actions = SupabaseStaffActions(db);
  final SupabaseStaffActions _actions;

  SupabaseQueryBuilder _ps(String table) => db.schema('primesecure').from(table);

  @override
  Future<StaffProfile> profile() => StaffProfile.fetch(db).timeout(supabaseTimeout);

  @override
  Future<Map<String, String>> schools() async {
    final rows = await db.from('schools').select('id,name').timeout(supabaseTimeout);
    return {for (final r in rows) r['id'] as String: r['name'] as String};
  }

  @override
  Future<Map<String, dynamic>> settings(String schoolId) async {
    final row = await db.from('hub_settings').select().eq('scope', schoolId).maybeSingle().timeout(supabaseTimeout);
    return row == null ? {} : Map<String, dynamic>.from(row);
  }

  @override
  Future<List<AppItem>> apps(String schoolId) async {
    final rows = await db
        .from('hub_items')
        .select('id,title,package_name,school_id,category,published')
        .eq('kind', 'app')
        .or('school_id.is.null,school_id.eq.$schoolId')
        .order('title')
        .timeout(supabaseTimeout);
    final access = await db.from('hub_access').select('item_id').eq('school_id', schoolId).timeout(supabaseTimeout);
    final on = {for (final a in access) a['item_id'] as String};
    return [
      for (final r in rows)
        if (r['school_id'] != null || r['published'] == true)
          AppItem(
            id: r['id'] as String,
            title: r['title'] as String,
            packageName: r['package_name'] as String?,
            schoolId: r['school_id'] as String?,
            category: (r['category'] as String?) ?? '',
            enabled: r['school_id'] == null ? on.contains(r['id']) : r['published'] == true,
          ),
    ];
  }

  @override
  Future<List<BlockedApp>> blocked(String schoolId) async {
    final rows = await _ps('app_removals')
        .select('id,school_id,package_name,label')
        .or('school_id.is.null,school_id.eq.$schoolId')
        .order('label')
        .timeout(supabaseTimeout);
    return [
      for (final r in rows)
        BlockedApp(id: r['id'] as String, packageName: r['package_name'] as String, label: (r['label'] as String?) ?? '', everySchool: r['school_id'] == null),
    ];
  }

  @override
  Future<Map<String, String>> wallpapers(String schoolId) async {
    final rows = await db
        .from('hub_items')
        .select('id,title')
        .eq('kind', 'wallpaper')
        .eq('school_id', schoolId)
        .eq('published', true)
        .order('created_at', ascending: false)
        .timeout(supabaseTimeout);
    return {for (final r in rows) r['id'] as String: r['title'] as String};
  }

  @override
  Future<UsageSummary> usage(List<String> deviceIds, {required String sinceDay, required String sinceAppDay}) async {
    final dayRows = <Map<String, dynamic>>[], appRows = <Map<String, dynamic>>[];
    // Chunks keep the request URL short (one school can have hundreds of PrimeBooks).
    for (var i = 0; i < deviceIds.length; i += 80) {
      final chunk = deviceIds.sublist(i, i + 80 > deviceIds.length ? deviceIds.length : i + 80);
      dayRows.addAll(await _all(() => db.from('device_usage_daily').select('device_id,day,screen_ms').inFilter('device_id', chunk).gte('day', sinceDay).order('day')));
      appRows.addAll(await _all(() => db.from('device_app_usage_daily').select('device_id,package,label,foreground_ms').inFilter('device_id', chunk).gte('day', sinceAppDay).order('day')));
    }
    return UsageSummary.fromRows(dayRows, appRows);
  }

  /// Reads every page of a query (PostgREST returns at most 1,000 rows at a time).
  Future<List<Map<String, dynamic>>> _all(PostgrestTransformBuilder<List<Map<String, dynamic>>> Function() query) async {
    final out = <Map<String, dynamic>>[];
    for (var from = 0;; from += 1000) {
      final rows = await query().range(from, from + 999).timeout(supabaseTimeout);
      out.addAll(rows);
      if (rows.length < 1000) return out;
    }
  }

  @override
  Future<List<({String packageName, String label, int devices})>> seenApps(String schoolId) async {
    final rows = await db.schema('primesecure').rpc('staff_seen_apps', params: {'p_school': schoolId}).timeout(supabaseTimeout) as List;
    return [
      for (final r in rows)
        (packageName: r['package_name'] as String, label: (r['label'] as String?) ?? '', devices: (r['devices'] as num).toInt()),
    ];
  }

  @override
  Future<void> setAppEnabled({required String schoolId, required AppItem app, required bool enabled}) => staffCall(() async {
        if (!app.shared) {
          await db.from('hub_items').update({'published': enabled}).eq('id', app.id);
        } else if (enabled) {
          await db.from('hub_access').upsert({'item_id': app.id, 'school_id': schoolId}, ignoreDuplicates: true);
        } else {
          await db.from('hub_access').delete().eq('item_id', app.id).eq('school_id', schoolId);
        }
      });

  @override
  Future<void> blockApps({required String schoolId, required List<Map<String, String>> apps}) =>
      staffCall(() => db.schema('primesecure').rpc('staff_add_app_removals', params: {'p_school': schoolId, 'p_apps': apps}));

  @override
  Future<void> unblockApp(String removalId) => staffCall(() => db.schema('primesecure').rpc('staff_delete_app_removal', params: {'p_id': removalId}));

  @override
  Future<void> saveSetting({required String schoolId, required String key, required Object? value}) =>
      // Only the changed column is sent; PostgREST merges it into the existing row.
      // A trigger on hub_settings queues a sync for the school's PrimeBooks.
      staffCall(() => db.from('hub_settings').upsert({'scope': schoolId, 'school_id': schoolId, key: value}, onConflict: 'scope'));

  @override
  Future<void> uploadWallpaper({required String schoolId, required String id, required String filePath, required String title, required String mime}) async {
    final file = File(filePath);
    if (!await file.exists()) throw PermanentFailure('The picture is no longer on this phone. Choose it again.');
    final size = await file.length();
    final ext = mime == 'image/png' ? 'png' : mime == 'image/webp' ? 'webp' : 'jpg';
    // Same layout as the dashboard: <school>/<item id>/<file>; the id makes a retry safe.
    final path = '$schoolId/$id/wallpaper.$ext';
    try {
      await db.storage.from('primesecure-hub').upload(path, file, fileOptions: FileOptions(contentType: mime)).timeout(const Duration(minutes: 3));
    } on StorageException catch (e) {
      final already = e.statusCode == '409' || e.message.toLowerCase().contains('exists');
      if (!already) {
        final status = int.tryParse(e.statusCode ?? '');
        if (status != null && status >= 400 && status < 500) throw PermanentFailure(e.message);
        rethrow;
      }
    }
    try {
      await staffCall(() => db.from('hub_items').insert({
            'id': id,
            'school_id': schoolId,
            'kind': 'wallpaper',
            'title': title,
            'description': '',
            'storage_path': path,
            'mime_type': mime,
            'size': size,
          }));
    } on PermanentFailure catch (e) {
      if (!e.message.contains('duplicate')) rethrow; // Already published by an earlier attempt.
    }
  }

  // StaffActions: same paths as PrimeFind and the dashboard.
  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) =>
      _actions.setLost(deviceId: deviceId, lost: lost, alarm: alarm, message: message);
  @override
  Future<void> locate({required String deviceId, required String requestId}) => _actions.locate(deviceId: deviceId, requestId: requestId);
  @override
  Future<void> setStatus({required String deviceId, required String status, String? message}) =>
      _actions.setStatus(deviceId: deviceId, status: status, message: message);
  @override
  Future<void> sendMessage({required String deviceId, required String requestId, required String title, required String body, required String from}) =>
      _actions.sendMessage(deviceId: deviceId, requestId: requestId, title: title, body: body, from: from);
}
