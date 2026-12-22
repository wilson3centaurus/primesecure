import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';

class DeviceScreen extends StatelessWidget {
  const DeviceScreen({super.key, required this.store, required this.deviceId});
  final FindStore store;
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final d = store.device(deviceId);
        if (d == null) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('This PrimeBook is no longer in your copy.')));
        }
        final actions = store.actionsFor(d.id);
        return Scaffold(
          appBar: AppBar(title: Text(d.displayId, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700))),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                IdentityCard(d),
                const SizedBox(height: 12),
                AssignmentCard(d, schoolName: store.schoolName(d.schoolId)),
                const SizedBox(height: 12),
                LocationCard(
                  device: d,
                  locatePending: actions.any((e) => e.kind == 'locate' && e.pending),
                  onLocate: () => store.locate(d),
                ),
                const SizedBox(height: 12),
                LostCard(
                  device: d,
                  pending: actions.any((e) => e.kind == 'set_lost' && e.pending),
                  recoveryCode: store.recoveryCodeFor(d),
                  onMarkLost: (message, alarm) => store.markLost(d, message: message, alarm: alarm),
                  onMarkFound: () => store.markFound(d),
                ),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('Actions from this phone', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Card(child: Column(children: [for (final e in actions.take(6)) OutboxTile(e)])),
                ],
              ]),
            ),
          ]),
        );
      },
    );
  }
}
