import 'package:supabase_flutter/supabase_flutter.dart';

import '../outbox.dart';
import 'directory_sync.dart';

/// PrimeBook actions a school admin or RoboKorda admin can take, through the same
/// server paths as the dashboard (RLS and server functions decide who may):
///  - lost / found: `staff_set_lost` (locks the PrimeBook, returns a recovery code);
///  - locate: a `locate` command;
///  - lock / unlock / suspend: `devices.status` (+ `status_message` for the lock screen);
///  - message: a `message` command (shown in PrimeSecure on the PrimeBook).
abstract class StaffActions {
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''});
  Future<void> locate({required String deviceId, required String requestId});
  Future<void> setStatus({required String deviceId, required String status, String? message});
  Future<void> sendMessage({required String deviceId, required String requestId, required String title, required String body, required String from});
}

class SupabaseStaffActions implements StaffActions {
  SupabaseStaffActions(this.db);
  final SupabaseClient db;

  String? get _uid => db.auth.currentUser?.id;

  @override
  Future<Map<String, dynamic>> setLost({required String deviceId, required bool lost, bool alarm = false, String message = ''}) =>
      staffCall(() async {
        final res = await db.rpc('staff_set_lost', params: {'p_device': deviceId, 'p_lost': lost, 'p_alarm': alarm, 'p_message': message});
        return Map<String, dynamic>.from(res as Map);
      });

  @override
  Future<void> locate({required String deviceId, required String requestId}) => staffCall(() => db.from('commands').insert({
        'device_id': deviceId,
        'type': 'locate',
        'status': 'pending',
        'created_by': _uid,
        'payload': {'request_id': requestId, 'source': 'prime-app'},
      }));

  @override
  Future<void> setStatus({required String deviceId, required String status, String? message}) => staffCall(() async {
        if (!const {'active', 'locked', 'suspended'}.contains(status)) throw PermanentFailure('Unknown status $status');
        // Same rule as the dashboard: a lost PrimeBook is unlocked with "Mark found".
        final current = await db.from('devices').select('lost_mode').eq('id', deviceId).single();
        if (current['lost_mode'] == true && status == 'active') {
          throw PermanentFailure('This PrimeBook is reported lost. Use Mark found to unlock it.');
        }
        await db.from('devices').update({'status': status, 'status_message': status == 'locked' ? message : null}).eq('id', deviceId);
      });

  @override
  Future<void> sendMessage({required String deviceId, required String requestId, required String title, required String body, required String from}) =>
      staffCall(() => db.from('commands').insert({
            'device_id': deviceId,
            'type': 'message',
            'status': 'pending',
            'created_by': _uid,
            'payload': {
              'title': title.length > 80 ? title.substring(0, 80) : title,
              'body': body,
              'from': from,
              'image_url': null,
              'image_path': null,
              'require_ack': false,
              'sent_at': DateTime.now().toUtc().toIso8601String(),
              'broadcast_id': requestId,
            },
          }));
}
