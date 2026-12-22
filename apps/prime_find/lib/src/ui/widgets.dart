import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../models.dart';

String ago(DateTime? t, {DateTime? now}) {
  if (t == null) return 'never';
  final s = (now ?? DateTime.now()).difference(t).inSeconds;
  if (s < 60) return 'just now';
  final m = (s / 60).round();
  if (m < 60) return '$m min ago';
  final h = (m / 60).round();
  if (h < 48) return '$h h ago';
  return '${(h / 24).round()} days ago';
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.device, {super.key});
  final DeviceRecord device;

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = device.lostMode
        ? ('Reported lost', const Color(0xFFFDE2E2), const Color(0xFFB42318))
        : switch (device.status) {
            'active' => ('Active', const Color(0xFFDCF5E7), const Color(0xFF1B7A43)),
            'locked' => ('Locked', const Color(0xFFFFF0D6), const Color(0xFF8A5300)),
            'suspended' => ('Suspended', const Color(0xFFFFF0D6), const Color(0xFF8A5300)),
            'retired' => ('Retired', const Color(0xFFEDEDF2), const Color(0xFF55556A)),
            _ => ('Not enrolled', const Color(0xFFEDEDF2), const Color(0xFF55556A)),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

class DeviceTile extends StatelessWidget {
  const DeviceTile({super.key, required this.device, required this.schoolName, this.onTap});
  final DeviceRecord device;
  final String schoolName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final who = d.hasStudent ? d.studentName! : 'No student yet';
    final where = [if (d.classLabel.isNotEmpty) d.classLabel, schoolName].join(' · ');
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: d.lostMode ? const Color(0xFFFDE2E2) : const Color(0xFFEDEBFC),
        foregroundColor: d.lostMode ? const Color(0xFFB42318) : PrimeTheme.brand,
        child: Icon(d.lostMode ? Icons.report_gmailerrorred : Icons.laptop_chromebook_outlined, size: 20),
      ),
      title: Row(children: [
        Flexible(child: Text(d.displayId, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700))),
        const SizedBox(width: 8),
        StatusChip(d),
      ]),
      subtitle: Text('$who\n$where', maxLines: 2, overflow: TextOverflow.ellipsis),
      isThreeLine: true,
      trailing: Text(ago(d.lastSeenAt), style: Theme.of(context).textTheme.labelSmall),
    );
  }
}

/// Placeholder rows shown on the very first download, before any copy exists.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.rows = 8});
  final int rows;

  @override
  Widget build(BuildContext context) {
    Widget bar(double w) => Container(width: w, height: 10, decoration: BoxDecoration(color: const Color(0xFFE8E8F0), borderRadius: BorderRadius.circular(6)));
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      itemCount: rows,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          const CircleAvatar(backgroundColor: Color(0xFFE8E8F0)),
          const SizedBox(width: 16),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(120), const SizedBox(height: 8), bar(200), const SizedBox(height: 6), bar(160)]),
        ]),
      ),
    );
  }
}
