import 'ids.dart';

enum OutboxState { queued, sending, done, failed }

/// One action the user took (mark lost, locate, send a message...), kept on the
/// phone until the server has it. [id] is made on the phone so a retry is
/// recognisable as the same action.
class OutboxEntry {
  OutboxEntry({
    required this.id,
    required this.kind,
    required this.payload,
    required this.createdAt,
    this.label = '',
    this.state = OutboxState.queued,
    this.attempts = 0,
    this.error,
    this.result,
    this.finishedAt,
  });

  factory OutboxEntry.create(String kind, Map<String, dynamic> payload, {String label = ''}) =>
      OutboxEntry(id: newUuid(), kind: kind, payload: payload, label: label, createdAt: DateTime.now().toUtc());

  final String id;
  final String kind;
  final Map<String, dynamic> payload;
  final DateTime createdAt;

  /// Human description shown in the actions list, e.g. "Mark lost: PB-1234".
  final String label;
  OutboxState state;
  int attempts;
  String? error;
  Map<String, dynamic>? result;
  DateTime? finishedAt;

  bool get pending => state == OutboxState.queued || state == OutboxState.sending;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'payload': payload,
        'label': label,
        'created_at': createdAt.toIso8601String(),
        'state': state.name,
        'attempts': attempts,
        'error': error,
        'result': result,
        'finished_at': finishedAt?.toIso8601String(),
      };

  factory OutboxEntry.fromJson(Map<String, dynamic> j) => OutboxEntry(
        id: j['id'] as String,
        kind: j['kind'] as String,
        payload: Map<String, dynamic>.from(j['payload'] as Map),
        label: (j['label'] as String?) ?? '',
        createdAt: DateTime.parse(j['created_at'] as String),
        // An entry saved while "sending" was interrupted: send it again.
        state: switch (j['state']) {
          'done' => OutboxState.done,
          'failed' => OutboxState.failed,
          _ => OutboxState.queued,
        },
        attempts: (j['attempts'] as num?)?.toInt() ?? 0,
        error: j['error'] as String?,
        result: j['result'] == null ? null : Map<String, dynamic>.from(j['result'] as Map),
        finishedAt: j['finished_at'] == null ? null : DateTime.parse(j['finished_at'] as String),
      );
}

/// Thrown by a sender when retrying cannot help (no permission, invalid request).
class PermanentFailure implements Exception {
  PermanentFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef OutboxSender = Future<Map<String, dynamic>?> Function(OutboxEntry entry);

/// Ordered queue of [OutboxEntry]. Persisting it is the owner's job (it is part of
/// the app's vault document), which keeps the queue and the data it changes in one
/// atomic write.
class Outbox {
  Outbox([List<OutboxEntry>? entries]) : entries = entries ?? [];

  final List<OutboxEntry> entries;

  /// Finished entries older than this are dropped to keep the history short.
  static const keepFinished = Duration(days: 14);

  void add(OutboxEntry e) => entries.add(e);

  List<OutboxEntry> get pending => entries.where((e) => e.pending).toList();

  List<Map<String, dynamic>> toJson() => entries.map((e) => e.toJson()).toList();

  factory Outbox.fromJson(List<dynamic>? list) =>
      Outbox((list ?? const []).map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList());

  /// Sends queued entries in order. A network-type error stops the run (the rest
  /// waits for the next connection); a [PermanentFailure] marks just that entry
  /// failed and moves on. Returns true if anything changed.
  Future<bool> drain(OutboxSender send, {void Function()? onChange}) async {
    var changed = false;
    for (final e in pending) {
      e.state = OutboxState.sending;
      e.attempts++;
      onChange?.call();
      try {
        e.result = await send(e);
        e.state = OutboxState.done;
        e.error = null;
        e.finishedAt = DateTime.now().toUtc();
        changed = true;
      } on PermanentFailure catch (err) {
        e.state = OutboxState.failed;
        e.error = err.message;
        e.finishedAt = DateTime.now().toUtc();
        changed = true;
      } catch (err) {
        e.state = OutboxState.queued;
        e.error = 'Waiting for a connection';
        changed = true;
        onChange?.call();
        break;
      }
      onChange?.call();
    }
    final cutoff = DateTime.now().toUtc().subtract(keepFinished);
    entries.removeWhere((e) => !e.pending && (e.finishedAt ?? e.createdAt).isBefore(cutoff));
    return changed;
  }
}
