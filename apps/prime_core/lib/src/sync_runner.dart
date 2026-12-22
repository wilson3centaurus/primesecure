/// Runs one sync at a time. A request made while a sync is running is not
/// dropped: it runs once more straight after (several such requests share that
/// one extra run), so "back online" or "action saved" always gets a fresh try
/// instead of riding on an attempt that started offline.
class SyncRunner {
  SyncRunner(this._run);
  final Future<void> Function(bool full) _run;
  Future<void>? _current;
  Future<void>? _next;
  bool _nextFull = false;

  bool get running => _current != null;

  Future<void> call({bool full = false}) {
    final current = _current;
    if (current == null) return _current = _run(full).whenComplete(() => _current = null);
    _nextFull = _nextFull || full;
    return _next ??= current.then((_) {}, onError: (_) {}).then((_) {
      _next = null;
      final f = _nextFull;
      _nextFull = false;
      return call(full: f);
    });
  }
}
