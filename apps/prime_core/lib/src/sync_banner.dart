import 'package:flutter/material.dart';

import 'sync_clock.dart';

/// The small line at the top of every Prime app screen: how old the phone's copy
/// is, whether actions are waiting to be sent, and a refresh button.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key, required this.clock, this.pendingActions = 0, this.onRefresh});

  final SyncClock clock;
  final int pendingActions;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final stale = clock.offline || clock.lastError != null || clock.lastSyncedAt == null;
    final bg = stale ? const Color(0xFFFFF4E0) : const Color(0xFFEDEBFC);
    final fg = stale ? const Color(0xFF8A5300) : const Color(0xFF3E33A8);
    final text = StringBuffer(clock.describe());
    if (pendingActions > 0) text.write(' · $pendingActions waiting to send');
    return Material(
      color: bg,
      child: InkWell(
        onTap: clock.syncing ? null : onRefresh,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            if (clock.syncing)
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
            else
              Icon(stale ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(child: Text(text.toString(), style: TextStyle(fontSize: 12, color: fg))),
            if (!clock.syncing && onRefresh != null) Icon(Icons.refresh, size: 16, color: fg),
          ]),
        ),
      ),
    );
  }
}
