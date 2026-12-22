import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../directory/device_record.dart';
import '../sync_clock.dart';
import 'device_widgets.dart';

/// A label/value line used on the PrimeBook detail screens.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.mono = false});
  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(label, style: const TextStyle(color: Color(0xFF6B6B80)))),
          Expanded(child: SelectableText(value, style: TextStyle(fontFamily: mono ? 'monospace' : null, fontWeight: FontWeight.w500))),
        ]),
      );
}

class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.title, required this.children, this.trailing, this.color});
  final String title;
  final List<Widget> children;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) => Card(
        color: color,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)), ?trailing]),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );
}

/// PrimeID, serial, model, last seen and battery.
class IdentityCard extends StatelessWidget {
  const IdentityCard(this.device, {super.key});
  final DeviceRecord device;

  @override
  Widget build(BuildContext context) {
    final d = device;
    return InfoCard(title: 'PrimeBook', trailing: StatusChip(d), children: [
      InfoRow('PrimeID', d.primeId ?? '—', mono: true),
      InfoRow('Serial', d.serial ?? '—', mono: true),
      if ((d.model ?? '').isNotEmpty) InfoRow('Model', d.model!),
      InfoRow('Last seen', d.lastSeenAt == null ? 'Never' : '${ago(d.lastSeenAt)} (${SyncClock.when(d.lastSeenAt!)})'),
      if (d.batteryLevel != null) InfoRow('Battery', '${d.batteryLevel}% at last check-in'),
    ]);
  }
}

/// Student, class and school.
class AssignmentCard extends StatelessWidget {
  const AssignmentCard(this.device, {super.key, required this.schoolName});
  final DeviceRecord device;
  final String schoolName;

  @override
  Widget build(BuildContext context) {
    final d = device;
    return InfoCard(title: 'Assigned to', children: [
      if (d.hasStudent) ...[
        InfoRow('Student', d.studentName!),
        if ((d.studentId ?? '').isNotEmpty) InfoRow('Student ID', d.studentId!, mono: true),
        if (d.classLabel.isNotEmpty) InfoRow('Class', d.classLabel),
      ] else
        const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('No student assigned yet.')),
      InfoRow('School', schoolName),
    ]);
  }
}

/// Last reported position, Open in Maps and Locate now.
class LocationCard extends StatelessWidget {
  const LocationCard({super.key, required this.device, required this.locatePending, required this.onLocate});
  final DeviceRecord device;
  final bool locatePending;
  final Future<void> Function() onLocate;

  @override
  Widget build(BuildContext context) {
    final d = device;
    return InfoCard(title: 'Last location', children: [
      if (d.hasLocation) ...[
        InfoRow('When', '${ago(d.locatedAt)} (${SyncClock.when(d.locatedAt!)})'),
        InfoRow('Position', '${d.lat!.toStringAsFixed(5)}, ${d.lng!.toStringAsFixed(5)}', mono: true),
        if (d.accuracy != null) InfoRow('Accuracy', 'about ${d.accuracy!.round()} m'),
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
        onPressed: !d.canSetLost || locatePending
            ? null
            : () async {
                await onLocate();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Locate request saved. It is sent as soon as there is internet.')));
                }
              },
        icon: const Icon(Icons.my_location),
        label: Text(locatePending ? 'Locate request waiting to send' : 'Locate now'),
      ),
      const SizedBox(height: 4),
      Text('The PrimeBook reports its position the next time it is online; it shows here after the next update.',
          style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

/// Lost mode: mark lost (with a screen message and optional alarm) or found, and
/// the one-time recovery code once the server has issued it.
class LostCard extends StatelessWidget {
  const LostCard({
    super.key,
    required this.device,
    required this.pending,
    required this.recoveryCode,
    required this.onMarkLost,
    required this.onMarkFound,
  });
  final DeviceRecord device;
  final bool pending;
  final String? recoveryCode;
  final Future<void> Function(String message, bool alarm) onMarkLost;
  final Future<void> Function() onMarkFound;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final code = recoveryCode;
    if (d.lostMode) {
      return InfoCard(title: 'Reported lost', color: const Color(0xFFFFF5F5), trailing: const Icon(Icons.report_gmailerrorred, color: Color(0xFFB42318)), children: [
        if (d.lostMessage.isNotEmpty) Text('Screen message: ${d.lostMessage}'),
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
          onPressed: pending ? null : () => _confirmFound(context),
          icon: const Icon(Icons.verified_outlined),
          label: Text(pending ? 'Waiting to send' : 'Mark found'),
        ),
      ]);
    }
    return InfoCard(title: 'Lost or stolen?', children: [
      Text(d.canSetLost
          ? 'Marking it lost locks the PrimeBook with your message, makes it report its location more often and can sound an alarm.'
          : 'This PrimeBook is not enrolled, so it cannot be put in lost mode yet.'),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFB42318)),
        onPressed: !d.canSetLost || pending ? null : () => _confirmLost(context),
        icon: const Icon(Icons.report_outlined),
        label: Text(pending ? 'Waiting to send' : 'Mark as lost'),
      ),
    ]);
  }

  Future<void> _confirmFound(BuildContext context) async {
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
    if (ok == true) await onMarkFound();
  }

  Future<void> _confirmLost(BuildContext context) async {
    final message = TextEditingController(text: 'This school PrimeBook is reported lost. Please return it to the school office.');
    var alarm = false, confirmed = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('Mark ${device.displayId} lost?'),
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
      await onMarkLost(message.text.trim(), alarm);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. It is sent as soon as there is internet; the recovery code appears here then.')));
      }
    }
  }
}
