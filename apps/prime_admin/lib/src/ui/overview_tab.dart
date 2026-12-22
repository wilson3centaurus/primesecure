import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../models.dart';
import '../store.dart';
import 'device_screen.dart';

String hours(int ms) {
  final m = (ms / 60000).round();
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}

/// Online = checked in within the last 20 minutes (the agent checks in every 15),
/// the same rule as the dashboard.
bool isOnline(DeviceRecord d) => d.lastSeenAt != null && DateTime.now().difference(d.lastSeenAt!) < const Duration(minutes: 20);

class OverviewTab extends StatelessWidget {
  const OverviewTab({super.key, required this.store, required this.onOpenDevices});
  final AdminStore store;
  final VoidCallback onOpenDevices;

  @override
  Widget build(BuildContext context) {
    final devices = store.schoolDevices.where((d) => d.status != 'retired').toList();
    final school = store.school;
    if (devices.isEmpty && store.clock.lastSyncedAt == null) {
      return store.clock.syncing
          ? const SkeletonList()
          : const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Connect to the internet once so PrimeAdmin can download your school.', textAlign: TextAlign.center)));
    }
    final enrolled = devices.where((d) => d.status != 'pending').toList();
    final online = enrolled.where(isOnline).length;
    final lost = devices.where((d) => d.lostMode).length;
    final low = devices.where((d) => d.batteryLevel != null && d.batteryLevel! < 20).length;
    final usage = school?.usage;
    final active = usage?.mostActive() ?? const [];
    return RefreshIndicator(
      onRefresh: () => store.sync(),
      child: ListView(padding: const EdgeInsets.all(16), children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.9,
          children: [
            _Stat('PrimeBooks', '${devices.length}', Icons.laptop_chromebook_outlined, onTap: onOpenDevices),
            _Stat('Online now', '$online', Icons.wifi, hint: '${enrolled.length - online} offline', onTap: onOpenDevices),
            _Stat('Reported lost', '$lost', Icons.report_gmailerrorred, danger: lost > 0, onTap: onOpenDevices),
            _Stat('Battery below 20%', '$low', Icons.battery_alert_outlined, onTap: onOpenDevices),
          ],
        ),
        const SizedBox(height: 16),
        InfoCard(title: 'Screen time, last 7 days', children: [
          if (usage == null || usage.schoolDayMs.isEmpty)
            const Text('No usage reported yet. PrimeBooks send it when "Collect school usage summaries" is on (Settings).')
          else
            _DayBars(usage.schoolDayMs),
        ]),
        const SizedBox(height: 12),
        InfoCard(title: 'Most active students (7 days)', children: [
          if (active.isEmpty) const Text('Nothing reported yet.'),
          for (final e in active)
            if (store.device(e.key) case final d?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(d.hasStudent ? d.studentName! : d.displayId),
                subtitle: Text([d.classLabel, d.displayId].where((s) => s.isNotEmpty).join(' · ')),
                trailing: Text(hours(e.value), style: const TextStyle(fontWeight: FontWeight.w600)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdminDeviceScreen(store: store, deviceId: d.id))),
              ),
        ]),
        const SizedBox(height: 12),
        InfoCard(title: 'Most used apps (7 days)', children: [
          if (usage == null || usage.topApps.isEmpty) const Text('Nothing reported yet.'),
          for (final a in usage?.topApps.take(10) ?? const <AppUsage>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(a.label),
              subtitle: Text('${a.devices} PrimeBooks'),
              trailing: Text(hours(a.ms), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
        ]),
        const SizedBox(height: 12),
        const InfoCard(title: 'Coming with the next PrimeSecure update', children: [
          Text('Usage by time of day and the Wi-Fi networks each PrimeBook connects to. PrimeBooks do not report these yet; they arrive with an agent update.'),
        ]),
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, {this.hint, this.onTap, this.danger = false});
  final String label, value;
  final IconData icon;
  final String? hint;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFB42318) : PrimeTheme.brand;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Row(children: [Expanded(child: Text(label, style: Theme.of(context).textTheme.labelMedium)), Icon(icon, size: 18, color: color)]),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, color: danger ? color : null)),
              if (hint != null) ...[const SizedBox(width: 8), Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(hint!, style: Theme.of(context).textTheme.labelSmall))],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Seven bars, oldest on the left; days with no report show as empty.
class _DayBars extends StatelessWidget {
  const _DayBars(this.dayMs);
  final Map<String, int> dayMs;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final days = [for (var i = 6; i >= 0; i--) today.subtract(Duration(days: i))];
    String key(DateTime d) => d.toIso8601String().substring(0, 10);
    final values = [for (final d in days) dayMs[key(d)] ?? 0];
    final max = values.fold(1, (a, b) => b > a ? b : a);
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return SizedBox(
      height: 150,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(values[i] == 0 ? '' : '${(values[i] / 3600000).toStringAsFixed(values[i] < 36000000 ? 1 : 0)}h', style: const TextStyle(fontSize: 10)),
                const SizedBox(height: 2),
                Container(
                  height: 100 * values[i] / max + 2,
                  decoration: BoxDecoration(color: PrimeTheme.brand.withValues(alpha: i == 6 ? 1 : 0.55), borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(height: 4),
                Text(names[days[i].weekday - 1], style: const TextStyle(fontSize: 11)),
              ]),
            ),
          ),
      ]),
    );
  }
}
