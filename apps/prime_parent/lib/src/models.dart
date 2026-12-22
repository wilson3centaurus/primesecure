/// What the server tells a parent about one child's PrimeBook (primesecure.parent_home).
class ChildInfo {
  ChildInfo(this.json);

  /// Kept as received, so the phone's copy is exactly the server's answer.
  final Map<String, dynamic> json;

  String get deviceId => json['device_id'] as String;
  String get studentName => (json['student_name'] as String?) ?? 'Your child';
  String get firstName => studentName.split(' ').first;
  String? get primeId => json['prime_id'] as String?;
  String get schoolName => (json['school_name'] as String?) ?? 'School';
  int? get classForm => (json['class_form'] as num?)?.toInt();
  String get classLabel {
    final f = classForm;
    if (f == null) return '';
    return 'Form $f${(json['class_section'] as String?) ?? ''}';
  }

  String get status => (json['status'] as String?) ?? 'active';
  bool get lost => json['lost_mode'] == true;
  int? get battery => (json['battery_level'] as num?)?.toInt();
  DateTime? get lastSeen => _time(json['last_seen_at']);

  /// Checked in within the last 20 minutes (PrimeBooks check in every 15).
  bool onlineAt(DateTime now) => lastSeen != null && now.difference(lastSeen!) < const Duration(minutes: 20);

  ChildLocation? get location {
    final l = json['location'];
    if (l is! Map) return null;
    return ChildLocation(
      lat: (l['lat'] as num).toDouble(),
      lng: (l['lng'] as num).toDouble(),
      accuracy: (l['accuracy'] as num?)?.toDouble(),
      at: _time(l['at'])!,
    );
  }

  /// Screen time per day (yyyy-mm-dd → ms), last 7 days.
  Map<String, int> get screenDays => {
        for (final d in (json['screen_days'] as List? ?? const []))
          (d as Map)['day'] as String: ((d['screen_ms'] as num?) ?? 0).toInt(),
      };

  List<({String label, int ms})> get topApps => [
        for (final a in (json['top_apps'] as List? ?? const []))
          (label: (a as Map)['label'] as String? ?? '', ms: ((a['ms'] as num?) ?? 0).toInt()),
      ];

  int get locatesLeft => ((json['locates_left'] as num?) ?? 0).toInt();
  set locatesLeft(int v) => json['locates_left'] = v;

  static DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;
}

class ChildLocation {
  const ChildLocation({required this.lat, required this.lng, required this.at, this.accuracy});
  final double lat, lng;
  final double? accuracy;
  final DateTime at;
}

/// The whole parent view: who is signed in and their children.
class ParentHome {
  ParentHome(this.json) : children = [for (final c in (json['children'] as List? ?? const [])) ChildInfo(Map<String, dynamic>.from(c as Map))];

  final Map<String, dynamic> json;
  final List<ChildInfo> children;

  String get parentName => ((json['account'] as Map?)?['name'] as String?) ?? '';
  String get parentFirstName => parentName.split(' ').first;

  ChildInfo? child(String deviceId) {
    for (final c in children) {
      if (c.deviceId == deviceId) return c;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {...json, 'children': [for (final c in children) c.json]};
}

/// "2 h 15 min", "45 min".
String duration(int ms) {
  final m = (ms / 60000).round();
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}
