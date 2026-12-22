import 'package:flutter/material.dart';

import '../outbox.dart';
import '../sync_banner.dart';
import '../sync_clock.dart';
import 'outbox_tile.dart';

/// Everything this phone has asked the server to do, newest first.
class OutboxScreen extends StatelessWidget {
  const OutboxScreen({super.key, required this.listenable, required this.entries, required this.clock, required this.onRefresh});

  final Listenable listenable;
  final List<OutboxEntry> Function() entries;
  final SyncClock Function() clock;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final list = entries().reversed.toList();
        final pending = list.where((e) => e.pending).length;
        return Scaffold(
          appBar: AppBar(title: const Text('Actions')),
          body: Column(children: [
            SyncBanner(clock: clock(), pendingActions: pending, onRefresh: onRefresh),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text('Nothing yet. Actions you take offline wait here and are sent when the internet is back.', textAlign: TextAlign.center),
                      ),
                    )
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => OutboxTile(list[i]),
                    ),
            ),
          ]),
        );
      },
    );
  }
}
