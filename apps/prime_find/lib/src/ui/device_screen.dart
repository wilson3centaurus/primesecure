import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prime_core/prime_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../store.dart';
import 'actions_screen.dart';
import 'widgets.dart';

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
        final code = store.recoveryCodeFor(d);
        return Scaffold(
          appBar: AppBar(title: Text(d.displayId, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700))),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                _identity(context, d),
                const SizedBox(height: 12),
                _student(context, d),
                const SizedBox(height: 12),
                _location(context, d),
                const SizedBox(height: 12),
                _lost(context, d, code),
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

  Widget _row(String k, String v, {bool mono = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(k, style: const TextStyle(color: Color(0xFF6B6B80)))),
          Expanded(child: SelectableText(v, style: TextStyle(fontFamily: mono ? 'monospace' : null, fontWeight: FontWeight.w500))),
        ]),
      );

  Widget _card(BuildContext context, String title, List<Widget> children, {Widget? trailing}) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)), ?trailing]),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _identity(BuildContext context, DeviceRecord d) => _card(context, 'PrimeBook', [
        _row('PrimeID', d.primeId ?? '—', mono: true),
        _row('Serial', d.serial ?? '—', mono: true),
        if ((d.model ?? '').isNotEmpty) _row('Model', d.model!),
        _row('Last seen', d.lastSeenAt == null ? 'Never' : '${ago(d.lastSeenAt)} (${SyncClock.when(d.lastSeenAt!)})'),
        if (d.batteryLevel != null) _row('Battery', '${d.batteryLevel}% at last check-in'),
      ], trailing: StatusChip(d));

  Widget _student(BuildContext context, DeviceRecord d) => _card(context, 'Assigned to', [
        if (d.hasStudent) ...[
          _row('Student', d.studentName!),
          if ((d.studentId ?? '').isNotEmpty) _row('Student ID', d.studentId!, mono: true),
          if (d.classLabel.isNotEmpty) _row('Class', d.classLabel),
        ] else
          const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('No student assigned yet.')),
        _row('School', store.schoolName(d.schoolId)),
      ]);

  Widget _location(BuildContext context, DeviceRecord d) {
    final locateQueued = store.actionsFor(d.id).any((e) => e.kind == 'locate' && e.pending);
    return _card(context, 'Last location', [
      if (d.hasLocation) ...[
        _row('When', '${ago(d.locatedAt)} (${SyncClock.when(d.locatedAt!)})'),
        _row('Position', '${d.lat!.toStringAsFixed(5)}, ${d.lng!.toStringAsFixed(5)}', mono: true),
        if (d.accuracy != null) _row('Accuracy', 'about ${d.accuracy!.round()} m'),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => launchUrl(
            Uri.parse('https://www.google.com/maps/search/?api=1&query=${d.lat},${d.lng}'),
            mode: LaunchMode.externalApplication,
          ),
          icon: const Icon(Icons.map_outlined),
          label: const Text('Open in Maps'),
        ),
      ] else
        const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('No location reported yet.')),
      const SizedBox(height: 8),
      FilledButton.tonalIcon(
        onPressed: !d.canSetLost || locateQueued ? null : () => _confirmLocate(context, d),
        icon: const Icon(Icons.my_location),
        label: Text(locateQueued ? 'Locate request waiting to send' : 'Locate now'),
      ),
      const SizedBox(height: 4),
      Text(
        'The PrimeBook reports its position the next time it is online; it shows here after the next update.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }

  Future<void> _confirmLocate(BuildContext context, DeviceRecord d) async {
    await store.locate(d);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Locate request saved. It is sent as soon as there is internet.')));
    }
  }

  Widget _lost(BuildContext context, DeviceRecord d, String? code) {
    final pending = store.actionsFor(d.id).any((e) => e.kind == 'set_lost' && e.pending);
    if (d.lostMode) {
      return Card(
        color: const Color(0xFFFFF5F5),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.report_gmailerrorred, color: Color(0xFFB42318)),
              SizedBox(width: 8),
              Text('Reported lost', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFB42318))),
            ]),
            if (d.lostMessage.isNotEmpty) ...[const SizedBox(height: 8), Text('Screen message: ${d.lostMessage}')],
            if (code != null) ...[
              const SizedBox(height: 12),
              const Text('One-time administrator recovery code', style: TextStyle(fontWeight: FontWeight.w600)),
              Row(children: [
                Expanded(child: SelectableText(code, style: const TextStyle(fontFamily: 'monospace', fontSize: 20, letterSpacing: 2))),
                IconButton(onPressed: () => Clipboard.setData(ClipboardData(text: code)), icon: const Icon(Icons.copy)),
              ]),
              Text('Entered on the lost screen (online). Mark found cancels it.', style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: pending ? null : () => _confirmFound(context, d),
              icon: const Icon(Icons.verified_outlined),
              label: Text(pending ? 'Waiting to send' : 'Mark found'),
            ),
          ]),
        ),
      );
    }
    return _card(context, 'Lost or stolen?', [
      Text(d.canSetLost
          ? 'Marking it lost locks the PrimeBook with your message, makes it report its location more often and can sound an alarm.'
          : 'This PrimeBook is not enrolled, so it cannot be put in lost mode yet.'),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFB42318)),
        onPressed: !d.canSetLost || pending ? null : () => _confirmLost(context, d),
        icon: const Icon(Icons.report_outlined),
        label: Text(pending ? 'Waiting to send' : 'Mark as lost'),
      ),
    ]);
  }

  Future<void> _confirmFound(BuildContext context, DeviceRecord d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark found?'),
        content: const Text('This unlocks the PrimeBook back to its previous state, stops the alarm and cancels the recovery code.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark found')),
        ],
      ),
    );
    if (ok == true) await store.markFound(d);
  }

  Future<void> _confirmLost(BuildContext context, DeviceRecord d) async {
    final message = TextEditingController(text: 'This school PrimeBook is reported lost. Please return it to the school office.');
    var alarm = false, confirmed = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('Mark ${d.displayId} lost?'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: message, maxLength: 1000, maxLines: 3, decoration: const InputDecoration(labelText: 'Message on its screen')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Sound a continuous alarm'),
                value: alarm,
                onChanged: (v) => setState(() => alarm = v),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('I confirm this recovery action for this school-owned PrimeBook.'),
                value: confirmed,
                onChanged: (v) => setState(() => confirmed = v ?? false),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB42318)),
              onPressed: confirmed ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Mark lost'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await store.markLost(d, message: message.text.trim(), alarm: alarm);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. It is sent as soon as there is internet; the recovery code appears here then.')));
      }
    }
  }
}
