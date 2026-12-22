import 'package:prime_core/prime_core.dart';

/// What PrimeFind needs from the server. Everything goes through existing,
/// RLS-protected tables and functions; PrimeFind needs no migration:
///  - `profiles` (who is signed in), `schools`, `devices`, `locations`: reads;
///  - `staff_set_lost(...)`: mark lost / found (school admins and RoboKorda admins);
///  - `commands` insert of type `locate`: ask a PrimeBook for its position.
abstract class FindBackend implements DirectorySource {
  Future<StaffProfile> profile();
  Future<Map<String, String>> schools();
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''});
  Future<void> locate({required String deviceId, required String requestId});
}

class SupabaseFindBackend extends SupabaseDirectorySource implements FindBackend {
  SupabaseFindBackend(super.db) : _actions = SupabaseStaffActions(db);
  final SupabaseStaffActions _actions;

  @override
  Future<StaffProfile> profile() => StaffProfile.fetch(db).timeout(supabaseTimeout);

  @override
  Future<Map<String, String>> schools() async {
    final rows = await db.from('schools').select('id,name').timeout(supabaseTimeout);
    return {for (final r in rows) r['id'] as String: r['name'] as String};
  }

  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) =>
      _actions.setLost(deviceId: deviceId, lost: lost, alarm: alarm, message: message);

  @override
  Future<void> locate({required String deviceId, required String requestId}) => _actions.locate(deviceId: deviceId, requestId: requestId);
}
