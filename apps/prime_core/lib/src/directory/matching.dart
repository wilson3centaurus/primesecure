import 'device_record.dart';

/// Upper case, letters and digits only: "pb-0012 34" and "PB001234" compare equal.
String normalizeId(String v) => v.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// Pulls the PrimeID out of what a QR code holds. PrimeBooks show either the bare
/// PrimeID (`PrimeIdQr`) or the admin code `primesecure:enrol?prime_id=<id>&code=<code>`.
String primeIdFromQr(String raw) {
  final s = raw.trim();
  final m = RegExp(r'[?&]prime_id=([^&#]+)').firstMatch(s);
  if (m != null) return Uri.decodeQueryComponent(m.group(1)!);
  return s;
}

/// Fast lookups over the phone's copy. Built once per sync; search, QR and OCR
/// all run against it, so they work with no internet.
class DirectoryIndex {
  DirectoryIndex(Iterable<DeviceRecord> devices) {
    for (final d in devices) {
      _all.add(d);
      for (final key in [d.primeId, d.serial]) {
        final k = normalizeId(key ?? '');
        if (k.length >= 3) _byKey.putIfAbsent(k, () => []).add(d);
      }
    }
    _all.sort((a, b) => a.displayId.compareTo(b.displayId));
  }

  final _all = <DeviceRecord>[];
  final _byKey = <String, List<DeviceRecord>>{};

  int get length => _all.length;
  List<DeviceRecord> get all => List.unmodifiable(_all);
  List<DeviceRecord> get lost => _all.where((d) => d.lostMode).toList();

  List<DeviceRecord> exact(String id) => _byKey[normalizeId(id)] ?? const [];

  /// Ranked search: exact PrimeID/serial, then PrimeID/serial containing the text,
  /// then students whose name or student ID contains every word typed.
  List<DeviceRecord> search(String query, {int limit = 100}) {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final nq = normalizeId(q);
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final seen = <String>{};
    final out = <DeviceRecord>[];
    void add(DeviceRecord d) {
      if (out.length < limit && seen.add(d.id)) out.add(d);
    }

    if (nq.isNotEmpty) {
      exact(nq).forEach(add);
      for (final d in _all) {
        if (nq.length >= 2 &&
            (normalizeId(d.primeId ?? '').contains(nq) || normalizeId(d.serial ?? '').contains(nq))) {
          add(d);
        }
      }
    }
    for (final d in _all) {
      final hay = '${d.studentName ?? ''} ${d.studentId ?? ''}'.toLowerCase();
      if (words.every(hay.contains)) add(d);
    }
    return out;
  }

  /// PrimeBooks whose PrimeID or serial appears in text read from a photo.
  /// OCR splits and mangles labels, so it tries every word, every pair of
  /// neighbouring words joined, and the common O/0 and I/1 confusions. Only exact
  /// matches against the copy count: no guessing at a PrimeID format.
  List<DeviceRecord> fromText(String text) {
    final words = text.split(RegExp(r'\s+')).map(normalizeId).where((w) => w.isNotEmpty).toList();
    final candidates = <String>{};
    for (var i = 0; i < words.length; i++) {
      candidates.add(words[i]);
      if (i + 1 < words.length) candidates.add(words[i] + words[i + 1]);
      if (i + 2 < words.length) candidates.add(words[i] + words[i + 1] + words[i + 2]);
    }
    final seen = <String>{};
    final out = <DeviceRecord>[];
    for (final c in candidates) {
      if (c.length < 4) continue;
      for (final v in {c, c.replaceAll('O', '0'), c.replaceAll('I', '1').replaceAll('L', '1')}) {
        for (final d in exact(v)) {
          if (seen.add(d.id)) out.add(d);
        }
      }
    }
    return out;
  }
}
