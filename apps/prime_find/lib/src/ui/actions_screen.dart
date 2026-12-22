import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';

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

/// Everything this phone has asked the server to do, newest first.
class ActionsScreen extends StatelessWidget {
  const ActionsScreen({super.key, required this.store});
  final FindStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final entries = (store.snapshot?.outbox.entries ?? const <OutboxEntry>[]).reversed.toList();
        return Scaffold(
          appBar: AppBar(title: const Text('Actions')),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Nothing yet. Actions you take offline wait here and are sent when the internet is back.', textAlign: TextAlign.center)))
                  : ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => OutboxTile(entries[i]),
                    ),
            ),
          ]),
        );
      },
    );
  }
}
