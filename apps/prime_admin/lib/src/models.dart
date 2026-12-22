import 'package:prime_core/prime_core.dart';

/// An App Store entry a school can offer: a RoboKorda shared app (on for the
/// school through `hub_access`) or the school's own upload (`published`).
class AppItem {
  AppItem({required this.id, required this.title, this.packageName, this.schoolId, this.category = '', this.enabled = false});

  final String id;
  final String title;
  final String? packageName;

  /// Null for a RoboKorda shared app.
  final String? schoolId;
  final String category;
  bool enabled;

  bool get shared => schoolId == null;

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'package': packageName, 'school_id': schoolId, 'category': category, 'enabled': enabled};
  factory AppItem.fromJson(Map<String, dynamic> j) => AppItem(
        id: j['id'] as String,
        title: j['title'] as String,
        packageName: j['package'] as String?,
        schoolId: j['school_id'] as String?,
        category: (j['category'] as String?) ?? '',
        enabled: (j['enabled'] as bool?) ?? false,
      );
}

/// An app removed from PrimeBooks (`primesecure.app_removals`): for this school,
/// or for every PrimeBook (set by RoboKorda; school admins cannot undo those).
class BlockedApp {
  BlockedApp({required this.id, required this.packageName, this.label = '', this.everySchool = false});
  final String id;
  final String packageName;
  final String label;
  final bool everySchool;

  String get name => label.isEmpty ? packageName : label;

  Map<String, dynamic> toJson() => {'id': id, 'package': packageName, 'label': label, 'every_school': everySchool};
  factory BlockedApp.fromJson(Map<String, dynamic> j) => BlockedApp(
        id: j['id'] as String,
        packageName: j['package'] as String,
        label: (j['label'] as String?) ?? '',
        everySchool: (j['every_school'] as bool?) ?? false,
      );
}

class AppUsage {
  AppUsage({required this.packageName, required this.label, required this.ms, this.devices = 0});
  final String packageName;
  final String label;
  final int ms;
  final int devices;

  Map<String, dynamic> toJson() => {'p': packageName, 'l': label, 'ms': ms, 'd': devices};
  factory AppUsage.fromJson(Map<String, dynamic> j) =>
      AppUsage(packageName: j['p'] as String, label: j['l'] as String, ms: (j['ms'] as num).toInt(), devices: (j['d'] as num?)?.toInt() ?? 0);
}

/// Usage for one school, summarised on the phone from the daily usage tables
/// (only the summary is saved, not every row).
class UsageSummary {
  UsageSummary({Map<String, int>? schoolDayMs, Map<String, Map<String, int>>? deviceDayMs, List<AppUsage>? topApps, Map<String, List<AppUsage>>? deviceTopApps})
      : schoolDayMs = schoolDayMs ?? {},
        deviceDayMs = deviceDayMs ?? {},
        topApps = topApps ?? [],
        deviceTopApps = deviceTopApps ?? {};

  /// Screen time per day (yyyy-mm-dd) across the school.
  final Map<String, int> schoolDayMs;

  /// Screen time per device per day.
  final Map<String, Map<String, int>> deviceDayMs;
  final List<AppUsage> topApps;
  final Map<String, List<AppUsage>> deviceTopApps;

  int deviceTotalMs(String deviceId) => (deviceDayMs[deviceId] ?? const {}).values.fold(0, (a, b) => a + b);

  /// Device ids by screen time, most first; devices with none are left out.
  List<MapEntry<String, int>> mostActive({int limit = 10}) {
    final list = [for (final id in deviceDayMs.keys) MapEntry(id, deviceTotalMs(id))]..removeWhere((e) => e.value <= 0);
    list.sort((a, b) => b.value.compareTo(a.value));
    return list.take(limit).toList();
  }

  /// Builds the summary from `device_usage_daily` and `device_app_usage_daily` rows.
  factory UsageSummary.fromRows(List<Map<String, dynamic>> dayRows, List<Map<String, dynamic>> appRows) {
    final schoolDay = <String, int>{};
    final deviceDay = <String, Map<String, int>>{};
    for (final r in dayRows) {
      final id = r['device_id'] as String, day = r['day'] as String, ms = (r['screen_ms'] as num).toInt();
      schoolDay[day] = (schoolDay[day] ?? 0) + ms;
      (deviceDay[id] ??= {})[day] = ms;
    }
    final appTotals = <String, int>{}, appLabels = <String, String>{}, appDevices = <String, Set<String>>{};
    final perDevice = <String, Map<String, int>>{};
    for (final r in appRows) {
      final id = r['device_id'] as String, pkg = r['package'] as String, ms = (r['foreground_ms'] as num).toInt();
      appTotals[pkg] = (appTotals[pkg] ?? 0) + ms;
      appLabels[pkg] = (r['label'] as String?)?.trim().isNotEmpty == true ? r['label'] as String : pkg;
      (appDevices[pkg] ??= {}).add(id);
      final m = perDevice[id] ??= {};
      m[pkg] = (m[pkg] ?? 0) + ms;
    }
    final top = appTotals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return UsageSummary(
      schoolDayMs: schoolDay,
      deviceDayMs: deviceDay,
      topApps: [for (final e in top.take(20)) AppUsage(packageName: e.key, label: appLabels[e.key]!, ms: e.value, devices: appDevices[e.key]!.length)],
      deviceTopApps: {
        for (final e in perDevice.entries)
          e.key: (e.value.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .take(5)
              .map((x) => AppUsage(packageName: x.key, label: appLabels[x.key]!, ms: x.value))
              .toList(),
      },
    );
  }

  Map<String, dynamic> toJson() => {
        'school_day': schoolDayMs,
        'device_day': deviceDayMs,
        'top': topApps.map((a) => a.toJson()).toList(),
        'device_top': deviceTopApps.map((k, v) => MapEntry(k, v.map((a) => a.toJson()).toList())),
      };

  factory UsageSummary.fromJson(Map<String, dynamic> j) => UsageSummary(
        schoolDayMs: Map<String, int>.from((j['school_day'] as Map?) ?? const {}),
        deviceDayMs: ((j['device_day'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, Map<String, int>.from(v as Map))),
        topApps: ((j['top'] as List?) ?? const []).map((a) => AppUsage.fromJson(Map<String, dynamic>.from(a as Map))).toList(),
        deviceTopApps: ((j['device_top'] as Map?) ?? const {})
            .map((k, v) => MapEntry(k as String, (v as List).map((a) => AppUsage.fromJson(Map<String, dynamic>.from(a as Map))).toList())),
      );
}

/// Everything PrimeAdmin keeps for one school.
class SchoolData {
  SchoolData({Map<String, dynamic>? settings, List<AppItem>? apps, List<BlockedApp>? blocked, Map<String, String>? wallpapers, UsageSummary? usage, this.syncedAt})
      : settings = settings ?? {},
        apps = apps ?? [],
        blocked = blocked ?? [],
        wallpapers = wallpapers ?? {},
        usage = usage ?? UsageSummary();

  /// The school's `hub_settings` row (device controls such as USB blocking).
  final Map<String, dynamic> settings;
  final List<AppItem> apps;
  final List<BlockedApp> blocked;

  /// Wallpaper id → title.
  final Map<String, String> wallpapers;
  UsageSummary usage;
  DateTime? syncedAt;

  Map<String, dynamic> toJson() => {
        'settings': settings,
        'apps': apps.map((a) => a.toJson()).toList(),
        'blocked': blocked.map((b) => b.toJson()).toList(),
        'wallpapers': wallpapers,
        'usage': usage.toJson(),
        'synced_at': syncedAt?.toIso8601String(),
      };

  factory SchoolData.fromJson(Map<String, dynamic> j) => SchoolData(
        settings: Map<String, dynamic>.from((j['settings'] as Map?) ?? const {}),
        apps: ((j['apps'] as List?) ?? const []).map((a) => AppItem.fromJson(Map<String, dynamic>.from(a as Map))).toList(),
        blocked: ((j['blocked'] as List?) ?? const []).map((a) => BlockedApp.fromJson(Map<String, dynamic>.from(a as Map))).toList(),
        wallpapers: Map<String, String>.from((j['wallpapers'] as Map?) ?? const {}),
        usage: UsageSummary.fromJson(Map<String, dynamic>.from((j['usage'] as Map?) ?? const {})),
        syncedAt: j['synced_at'] == null ? null : DateTime.parse(j['synced_at'] as String),
      );
}

/// PrimeAdmin's whole offline copy, saved as one encrypted vault document.
class AdminSnapshot implements DirectoryHolder {
  AdminSnapshot({
    required this.profile,
    this.selectedSchoolId,
    Map<String, String>? schools,
    Map<String, DeviceRecord>? devices,
    Map<String, SchoolData>? schoolData,
    Outbox? outbox,
    this.devicesCursor,
    this.locationsCursor,
    this.lastFullAt,
    this.lastSyncedAt,
  })  : schools = schools ?? {},
        devices = devices ?? {},
        schoolData = schoolData ?? {},
        outbox = outbox ?? Outbox();

  static const formatVersion = 1;

  StaffProfile profile;

  /// The school being managed: always the admin's own school for a school admin;
  /// chosen with the school switcher by a RoboKorda admin.
  String? selectedSchoolId;
  final Map<String, String> schools;
  @override
  final Map<String, DeviceRecord> devices;
  final Map<String, SchoolData> schoolData;
  final Outbox outbox;
  @override
  String? devicesCursor;
  @override
  String? locationsCursor;
  @override
  DateTime? lastFullAt;
  DateTime? lastSyncedAt;

  String? get schoolId => profile.isRoboKorda ? (selectedSchoolId ?? (schools.isEmpty ? null : (schools.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).first.key)) : profile.schoolId;

  SchoolData dataFor(String schoolId) => schoolData[schoolId] ??= SchoolData();

  Iterable<DeviceRecord> devicesOf(String? schoolId) => devices.values.where((d) => d.schoolId == schoolId);

  Map<String, dynamic> toJson() => {
        'v': formatVersion,
        'profile': profile.toJson(),
        'selected_school_id': selectedSchoolId,
        'schools': schools,
        'devices': devices.values.map((d) => d.toJson()).toList(),
        'school_data': schoolData.map((k, v) => MapEntry(k, v.toJson())),
        'outbox': outbox.toJson(),
        'devices_cursor': devicesCursor,
        'locations_cursor': locationsCursor,
        'last_full_at': lastFullAt?.toIso8601String(),
        'last_synced_at': lastSyncedAt?.toIso8601String(),
      };

  static AdminSnapshot? fromJson(Map<String, dynamic> j) {
    if (j['v'] != formatVersion) return null;
    final devices = <String, DeviceRecord>{};
    for (final d in (j['devices'] as List? ?? const [])) {
      final r = DeviceRecord.fromJson(Map<String, dynamic>.from(d as Map));
      devices[r.id] = r;
    }
    return AdminSnapshot(
      profile: StaffProfile.fromJson(Map<String, dynamic>.from(j['profile'] as Map)),
      selectedSchoolId: j['selected_school_id'] as String?,
      schools: Map<String, String>.from((j['schools'] as Map?) ?? const {}),
      devices: devices,
      schoolData: ((j['school_data'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, SchoolData.fromJson(Map<String, dynamic>.from(v as Map)))),
      outbox: Outbox.fromJson(j['outbox'] as List?),
      devicesCursor: j['devices_cursor'] as String?,
      locationsCursor: j['locations_cursor'] as String?,
      lastFullAt: j['last_full_at'] == null ? null : DateTime.parse(j['last_full_at'] as String),
      lastSyncedAt: j['last_synced_at'] == null ? null : DateTime.parse(j['last_synced_at'] as String),
    );
  }
}
