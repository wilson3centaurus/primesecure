/// How fresh the phone's copy is, and how to say it to a person.
class SyncClock {
  const SyncClock({this.lastSyncedAt, this.syncing = false, this.offline = false, this.lastError});

  final DateTime? lastSyncedAt;
  final bool syncing;
  final bool offline;
  final String? lastError;

  SyncClock copyWith({DateTime? lastSyncedAt, bool? syncing, bool? offline, String? lastError, bool clearError = false}) =>
      SyncClock(
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
        syncing: syncing ?? this.syncing,
        offline: offline ?? this.offline,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  /// "10:42", "yesterday 16:05" or "3 Dec 16:05", in the phone's local time.
  static String when(DateTime t, {DateTime? now}) {
    final local = t.toLocal();
    final today = (now ?? DateTime.now()).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final hm = '${two(local.hour)}:${two(local.minute)}';
    final d0 = DateTime(today.year, today.month, today.day);
    final d1 = DateTime(local.year, local.month, local.day);
    final days = d0.difference(d1).inDays;
    if (days == 0) return hm;
    if (days == 1) return 'yesterday $hm';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${local.day} ${months[local.month - 1]} $hm';
  }

  /// One line for the top of a screen.
  String describe({DateTime? now}) {
    if (lastSyncedAt == null) {
      return syncing ? 'Downloading for offline use…' : 'Not downloaded yet: connect to the internet once.';
    }
    final at = when(lastSyncedAt!, now: now);
    if (syncing) return 'Updating… (copy from $at)';
    if (offline || lastError != null) return 'Offline: showing what we had at $at';
    return 'Updated $at';
  }
}
