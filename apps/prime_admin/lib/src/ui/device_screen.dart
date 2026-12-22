import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';
import 'overview_tab.dart' show hours;

class AdminDeviceScreen extends StatelessWidget {
  const AdminDeviceScreen({super.key, required this.store, required this.deviceId});
  final AdminStore store;
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final d = store.device(deviceId);
        if (d == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('This PrimeBook is no longer in your copy.')));
        final actions = store.actionsFor(d.id);
        bool pending(String kind) => actions.any((e) => e.kind == kind && e.pending);
        final usage = store.snapshot?.dataFor(d.schoolId).usage;
        final week = usage?.deviceTotalMs(d.id) ?? 0;
        final topApps = usage?.deviceTopApps[d.id] ?? const [];
        return Scaffold(
          appBar: AppBar(title: Text(d.hasStudent ? d.studentName! : d.displayId)),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                IdentityCard(d),
                const SizedBox(height: 12),
                AssignmentCard(d, schoolName: store.schoolName(d.schoolId)),
                const SizedBox(height: 12),
                _ControlCard(store: store, device: d, pending: pending('set_status')),
                const SizedBox(height: 12),
                InfoCard(title: 'Message', children: [
                  const Text('Shows in PrimeSecure on the PrimeBook, from you.'),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: d.status == 'pending' ? null : () => _message(context, d),
                    icon: const Icon(Icons.send_outlined),
                    label: const Text('Send a message'),
                  ),
                ]),
                const SizedBox(height: 12),
                InfoCard(title: 'Usage (7 days)', children: [
                  InfoRow('Screen time', week == 0 ? 'None reported' : hours(week)),
                  for (final a in topApps) InfoRow(a.label, hours(a.ms)),
                ]),
                const SizedBox(height: 12),
                LocationCard(device: d, locatePending: pending('locate'), onLocate: () => store.locate(d)),
                const SizedBox(height: 12),
                LostCard(
                  device: d,
                  pending: pending('set_lost'),
                  recoveryCode: store.recoveryCodeFor(d),
                  onMarkLost: (message, alarm) => store.markLost(d, message: message, alarm: alarm),
                  onMarkFound: () => store.markFound(d),
                ),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('Actions from this phone', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Card(child: Column(children: [for (final e in actions.take(8)) OutboxTile(e)])),
                ],
              ]),
            ),
          ]),
        );
      },
    );
  }

  Future<void> _message(BuildContext context, DeviceRecord d) async {
    final title = TextEditingController(text: 'Message from school');
    final body = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Message ${d.hasStudent ? d.studentName : d.displayId}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, maxLength: 80, decoration: const InputDecoration(labelText: 'Title')),
          TextField(controller: body, maxLength: 2000, maxLines: 4, minLines: 2, decoration: const InputDecoration(labelText: 'Message')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (ok == true && body.text.trim().isNotEmpty) {
      await store.sendMessage(d, title: title.text.trim().isEmpty ? 'Message from school' : title.text.trim(), body: body.text.trim());
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message saved. It is sent as soon as there is internet.')));
    }
  }
}

/// Lock / unlock / suspend, as on the dashboard (devices.status).
class _ControlCard extends StatelessWidget {
  const _ControlCard({required this.store, required this.device, required this.pending});
  final AdminStore store;
  final DeviceRecord device;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final d = device;
    if (d.status == 'pending' || d.status == 'retired') {
      return const InfoCard(title: 'Controls', children: [Text('This PrimeBook is not enrolled, so it cannot be locked or suspended yet.')]);
    }
    final text = switch (d.status) {
      'locked' => d.lostMode ? 'Locked because it is reported lost. Use Mark found below to unlock it.' : 'Locked: the student sees your lock message.',
      'suspended' => 'Suspended: the PrimeBook is unusable until you resume it.',
      _ => 'Active: the student can use it normally.',
    };
    return InfoCard(title: 'Controls', children: [
      Text(text),
      if (pending) const Padding(padding: EdgeInsets.only(top: 6), child: Text('A change is waiting to send.', style: TextStyle(color: Color(0xFF8A5300)))),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (d.status != 'active' && !d.lostMode)
          FilledButton.icon(onPressed: pending ? null : () => store.setStatus(d, 'active'), icon: const Icon(Icons.lock_open), label: Text(d.status == 'suspended' ? 'Resume' : 'Unlock')),
        if (d.status == 'active')
          FilledButton.tonalIcon(onPressed: pending ? null : () => _lock(context), icon: const Icon(Icons.lock_outline), label: const Text('Lock')),
        if (d.status == 'active')
          OutlinedButton.icon(onPressed: pending ? null : () => _suspend(context), icon: const Icon(Icons.pause_circle_outline), label: const Text('Suspend')),
      ]),
    ]);
  }

  Future<void> _lock(BuildContext context) async {
    final msg = TextEditingController(text: 'This PrimeBook is locked by the school. Please see the school office.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lock this PrimeBook?'),
        content: TextField(controller: msg, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'Message on its screen')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lock')),
        ],
      ),
    );
    if (ok == true) await store.setStatus(device, 'locked', message: msg.text.trim());
  }

  Future<void> _suspend(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Suspend this PrimeBook?'),
        content: const Text('The student cannot use it until you resume it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Suspend')),
        ],
      ),
    );
    if (ok == true) await store.setStatus(device, 'suspended');
  }
}
