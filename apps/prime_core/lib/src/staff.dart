import 'package:supabase_flutter/supabase_flutter.dart';

enum StaffRole { superAdmin, schoolAdmin, teacher, unknown }

StaffRole parseStaffRole(String? v) => switch (v) {
      'super_admin' => StaffRole.superAdmin,
      'school_admin' => StaffRole.schoolAdmin,
      'teacher' => StaffRole.teacher,
      _ => StaffRole.unknown,
    };

/// The signed-in staff member, from `public.profiles` (the same row the dashboard
/// uses). Cached in the app's vault so the app knows who is signed in offline.
class StaffProfile {
  const StaffProfile({required this.userId, required this.email, required this.role, this.schoolId, this.fullName});

  final String userId;
  final String email;
  final StaffRole role;
  final String? schoolId;
  final String? fullName;

  bool get isAdmin => role == StaffRole.superAdmin || role == StaffRole.schoolAdmin;
  bool get isRoboKorda => role == StaffRole.superAdmin;

  String get roleLabel => switch (role) {
        StaffRole.superAdmin => 'RoboKorda admin',
        StaffRole.schoolAdmin => 'School admin',
        StaffRole.teacher => 'Teacher',
        StaffRole.unknown => 'No staff role',
      };

  String get firstName {
    final n = (fullName ?? '').trim();
    return n.isEmpty ? email.split('@').first : n.split(RegExp(r'\s+')).first;
  }

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'email': email,
        'role': switch (role) {
          StaffRole.superAdmin => 'super_admin',
          StaffRole.schoolAdmin => 'school_admin',
          StaffRole.teacher => 'teacher',
          StaffRole.unknown => '',
        },
        'school_id': schoolId,
        'full_name': fullName,
      };

  factory StaffProfile.fromJson(Map<String, dynamic> j) => StaffProfile(
        userId: j['user_id'] as String,
        email: (j['email'] as String?) ?? '',
        role: parseStaffRole(j['role'] as String?),
        schoolId: j['school_id'] as String?,
        fullName: j['full_name'] as String?,
      );

  /// Reads the profile of the current Supabase user. Throws if there is none
  /// (device accounts and stray users have no profile, as on the dashboard).
  static Future<StaffProfile> fetch(SupabaseClient db) async {
    final user = db.auth.currentUser;
    if (user == null) throw const AuthException('Not signed in');
    final row = await db.from('profiles').select('role,school_id,full_name').eq('id', user.id).maybeSingle();
    if (row == null) throw const AuthException('This account has no staff profile.');
    return StaffProfile(
      userId: user.id,
      email: user.email ?? '',
      role: parseStaffRole(row['role'] as String?),
      schoolId: row['school_id'] as String?,
      fullName: row['full_name'] as String?,
    );
  }
}
