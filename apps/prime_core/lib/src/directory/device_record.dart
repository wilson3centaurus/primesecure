// The PrimeBook record shared by PrimeFind and PrimeAdmin.

/// One PrimeBook as the Prime apps keep it on the phone. Only what identification
/// needs: no parent ID numbers, home addresses or phone numbers.
class DeviceRecord {
  DeviceRecord({
    required this.id,
    required this.schoolId,
    this.primeId,
    this.serial,
    this.model,
    this.studentName,
    this.studentId,
    this.classForm,
    this.classSection,
    this.formLevel = '',
    this.className = '',
    this.status = 'pending',
    this.lostMode = false,
    this.lostMessage = '',
    this.lastSeenAt,
    this.batteryLevel,
    this.updatedAt,
    this.lat,
    this.lng,
    this.accuracy,
    this.locatedAt,
  });

  /// Columns read from `public.devices` (RLS: schools the user can view).
  static const columns =
      'id,school_id,prime_id,serial,model,student_name,student_id,class_form,class_section,form_level,class_name,status,lost_mode,lost_message,last_seen_at,battery_level,updated_at';

  final String id;
  String schoolId;
  String? primeId;
  String? serial;
  String? model;
  String? studentName;
  String? studentId;
  int? classForm;
  String? classSection;
  String formLevel;
  String className;
  String status;
  bool lostMode;
  String lostMessage;
  DateTime? lastSeenAt;
  int? batteryLevel;
  String? updatedAt;

  // Latest reported position (from public.locations).
  double? lat;
  double? lng;
  double? accuracy;
  DateTime? locatedAt;

  bool get hasStudent => (studentName ?? '').trim().isNotEmpty;
  bool get hasLocation => lat != null && lng != null;

  /// The server refuses lost mode for these (staff_set_lost).
  bool get canSetLost => status != 'pending' && status != 'retired';

  String get displayId => (primeId?.trim().isNotEmpty ?? false) ? primeId!.trim() : (serial?.trim().isNotEmpty ?? false) ? serial!.trim() : 'No PrimeID';

  String get classLabel {
    if (classForm != null) return 'Form $classForm${classSection ?? ''}';
    final parts = [formLevel, className].where((s) => s.trim().isNotEmpty).toList();
    return parts.join(' ');
  }

  static DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v as String);

  factory DeviceRecord.fromRow(Map<String, dynamic> r) => DeviceRecord(
        id: r['id'] as String,
        schoolId: r['school_id'] as String,
      )..applyRow(r);

  /// Overwrites the server-owned fields; keeps the location, which comes from a
  /// different table.
  void applyRow(Map<String, dynamic> r) {
    schoolId = r['school_id'] as String;
    primeId = r['prime_id'] as String?;
    serial = r['serial'] as String?;
    model = r['model'] as String?;
    studentName = r['student_name'] as String?;
    studentId = r['student_id'] as String?;
    classForm = (r['class_form'] as num?)?.toInt();
    classSection = r['class_section'] as String?;
    formLevel = (r['form_level'] as String?) ?? '';
    className = (r['class_name'] as String?) ?? '';
    status = (r['status'] as String?) ?? 'pending';
    lostMode = (r['lost_mode'] as bool?) ?? false;
    lostMessage = (r['lost_message'] as String?) ?? '';
    lastSeenAt = _date(r['last_seen_at']);
    batteryLevel = (r['battery_level'] as num?)?.toInt();
    updatedAt = r['updated_at'] as String?;
  }

  void copyLocationFrom(DeviceRecord other) {
    lat = other.lat;
    lng = other.lng;
    accuracy = other.accuracy;
    locatedAt = other.locatedAt;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'school_id': schoolId,
        'prime_id': primeId,
        'serial': serial,
        'model': model,
        'student_name': studentName,
        'student_id': studentId,
        'class_form': classForm,
        'class_section': classSection,
        'form_level': formLevel,
        'class_name': className,
        'status': status,
        'lost_mode': lostMode,
        'lost_message': lostMessage,
        'last_seen_at': lastSeenAt?.toIso8601String(),
        'battery_level': batteryLevel,
        'updated_at': updatedAt,
        'lat': lat,
        'lng': lng,
        'accuracy': accuracy,
        'located_at': locatedAt?.toIso8601String(),
      };

  factory DeviceRecord.fromJson(Map<String, dynamic> j) => DeviceRecord.fromRow(j)
    ..lat = (j['lat'] as num?)?.toDouble()
    ..lng = (j['lng'] as num?)?.toDouble()
    ..accuracy = (j['accuracy'] as num?)?.toDouble()
    ..locatedAt = _date(j['located_at']);
}

