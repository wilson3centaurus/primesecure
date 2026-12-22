import 'package:flutter/material.dart';

import '../outbox.dart';
import '../sync_clock.dart';
import '../theme.dart';

class OutboxTile extends StatelessWidget {
  const OutboxTile(this.entry, {super.key});
  final OutboxEntry entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final (icon, color, state) = switch (e.state) {
      OutboxState.queued => (Icons.schedule, const Color(0xFF8A5300), e.error ?? 'Waiting to send'),
      OutboxState.sending => (Icons.cloud_upload_outlined, PrimeTheme.brand, 'Sending…'),
      OutboxState.done => (Icons.check_circle_outline, const Color(0xFF1B7A43), 'Sent ${SyncClock.when(e.finishedAt ?? e.createdAt)}'),
      OutboxState.failed => (Icons.error_outline, const Color(0xFFB42318), e.error ?? 'Failed'),
    };
    final code = e.result?['recovery_code'] as String?;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(e.label.isEmpty ? e.kind : e.label),
      subtitle: Text([
        'Asked ${SyncClock.when(e.createdAt)} · $state',
        if (code != null) 'One-time recovery code: $code',
      ].join('\n')),
      isThreeLine: code != null,
    );
  }
}
