import 'package:prime_core/prime_core.dart';

/// Everything PrimeFind keeps on the phone, saved as one encrypted vault document.
class FindSnapshot implements DirectoryHolder {
  FindSnapshot({
    required this.profile,
    Map<String, String>? schools,
    Map<String, DeviceRecord>? devices,
    Outbox? outbox,
    this.devicesCursor,
    this.locationsCursor,
    this.lastFullAt,
    this.lastSyncedAt,
  })  : schools = schools ?? {},
        devices = devices ?? {},
        outbox = outbox ?? Outbox();

  static const formatVersion = 1;

  StaffProfile profile;
  final Map<String, String> schools;
  @override
  final Map<String, DeviceRecord> devices;
  final Outbox outbox;

  /// Highest `devices.updated_at` seen (server time), for delta downloads.
  @override
  String? devicesCursor;

  /// Highest `locations.created_at` seen (server time).
  @override
  String? locationsCursor;
  @override
  DateTime? lastFullAt;
  DateTime? lastSyncedAt;

  String schoolName(String id) => schools[id] ?? 'Unknown school';

  Map<String, dynamic> toJson() => {
        'v': formatVersion,
        'profile': profile.toJson(),
        'schools': schools,
        'devices': devices.values.map((d) => d.toJson()).toList(),
        'outbox': outbox.toJson(),
        'devices_cursor': devicesCursor,
        'locations_cursor': locationsCursor,
        'last_full_at': lastFullAt?.toIso8601String(),
        'last_synced_at': lastSyncedAt?.toIso8601String(),
      };

  /// Returns null for a copy from an incompatible app version (it is re-downloaded).
  static FindSnapshot? fromJson(Map<String, dynamic> j) {
    if (j['v'] != formatVersion) return null;
    final devices = <String, DeviceRecord>{};
    for (final d in (j['devices'] as List? ?? const [])) {
      final r = DeviceRecord.fromJson(Map<String, dynamic>.from(d as Map));
      devices[r.id] = r;
    }
    return FindSnapshot(
      profile: StaffProfile.fromJson(Map<String, dynamic>.from(j['profile'] as Map)),
      schools: Map<String, String>.from((j['schools'] as Map?) ?? const {}),
      devices: devices,
      outbox: Outbox.fromJson(j['outbox'] as List?),
      devicesCursor: j['devices_cursor'] as String?,
      locationsCursor: j['locations_cursor'] as String?,
      lastFullAt: j['last_full_at'] == null ? null : DateTime.parse(j['last_full_at'] as String),
      lastSyncedAt: j['last_synced_at'] == null ? null : DateTime.parse(j['last_synced_at'] as String),
    );
  }
}
