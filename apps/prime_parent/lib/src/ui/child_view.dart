import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../store.dart';

/// One child's PrimeBook: is it OK, where was it last, how is it used. Information,
/// not control: the school manages the PrimeBook.
class ChildView extends StatelessWidget {
  const ChildView({super.key, required this.store, required this.child});
  final ParentStore store;
  final ChildInfo child;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: store.sync,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        _Header(child),
        const SizedBox(height: 12),
        _StatusCard(child),
        const SizedBox(height: 12),
        _LocationCard(store: store, child: child),
        const SizedBox(height: 12),
        _ActivityCard(child),
        const SizedBox(height: 12),
        const _HelpCard(),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.child);
  final ChildInfo child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(children: [
      CircleAvatar(radius: 26, backgroundColor: PrimeTheme.brand, foregroundColor: Colors.white, child: Text(child.firstName.isEmpty ? '?' : child.firstName[0], style: const TextStyle(fontSize: 22))),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(child.studentName, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          Text([child.classLabel, child.schoolName].where((s) => s.isNotEmpty).join(' · '), style: t.bodyMedium),
          if (child.primeId != null) Text('PrimeBook ${child.primeId}', style: t.bodySmall),
        ]),
      ),
    ]);
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.children});
  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 20, color: PrimeTheme.brand),
              const SizedBox(width: 8),
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 10),
            ...children,
          ]),
        ),
      );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard(this.child);
  final ChildInfo child;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final online = child.onlineAt(now);
    final (String text, Color color) = child.lost
        ? ('Reported lost. The school and PrimeSecure are looking for it, and it stays locked so nobody else can use it. Thank you for your patience.', const Color(0xFFB42318))
        : switch (child.status) {
            'locked' => ('Locked by the school for now. If you have questions, the school is happy to explain.', const Color(0xFF8A5300)),
            'suspended' => ('Paused by the school for now. If you have questions, the school is happy to explain.', const Color(0xFF8A5300)),
            'pending' => ('Not set up yet. It will show here as soon as it is.', const Color(0xFF8A5300)),
            _ => (online ? 'Online now and protected by PrimeSecure.' : 'Protected by PrimeSecure. Last online ${ago(child.lastSeen)}.', const Color(0xFF067647)),
          };
    return _Card(title: 'PrimeBook', icon: Icons.laptop_chromebook_outlined, children: [
      Row(children: [
        Icon(Icons.circle, size: 10, color: online && !child.lost ? const Color(0xFF12B76A) : const Color(0xFF98A2B3)),
        const SizedBox(width: 8),
        Text(online ? 'Online' : 'Offline', style: const TextStyle(fontWeight: FontWeight.w600)),
        const Spacer(),
        if (child.battery != null) ...[
          Icon(child.battery! < 20 ? Icons.battery_alert : Icons.battery_std, size: 18, color: child.battery! < 20 ? const Color(0xFFB42318) : null),
          Text(' ${child.battery}%'),
        ],
      ]),
      const SizedBox(height: 8),
      Text(text, style: TextStyle(color: color)),
      if (child.battery != null && child.battery! < 20 && !child.lost)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('The battery is low: a reminder to charge it tonight helps tomorrow\'s lessons.')),
    ]);
  }
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.store, required this.child});
  final ParentStore store;
  final ChildInfo child;

  @override
  Widget build(BuildContext context) {
    final loc = child.location;
    final pending = store.locatePending(child.deviceId);
    final problem = store.locateProblem(child.deviceId);
    final left = child.locatesLeft;
    return _Card(title: 'Where it was last', icon: Icons.location_on_outlined, children: [
      if (loc == null)
        const Text('No location yet. PrimeBooks share their location from time to time while they are on; try Locate now.')
      else ...[
        Text('${SyncClock.when(loc.at)} (${ago(loc.at)})', style: const TextStyle(fontWeight: FontWeight.w600)),
        if (loc.accuracy != null) Text('Accurate to about ${loc.accuracy!.round()} m'),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=${loc.lat},${loc.lng}'), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.map_outlined),
          label: const Text('Open in Maps'),
        ),
      ],
      const Divider(height: 24),
      Row(children: [
        Expanded(
          child: Text(
            pending
                ? 'Asking the PrimeBook… the new location shows here in a minute or two, once it is online.'
                : left > 0
                    ? '$left Locate now ${left == 1 ? 'request' : 'requests'} left today.'
                    : 'You have used today\'s Locate now requests. You can ask again tomorrow.',
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: pending || left <= 0 || child.lost ? null : () => store.locate(child), child: const Text('Locate now')),
      ]),
      if (problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(problem, style: const TextStyle(color: Color(0xFF8A5300)))),
      const SizedBox(height: 8),
      Text('${child.firstName} sees a short note on the PrimeBook when you use Locate now. Tracking, never spying.', style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard(this.child);
  final ChildInfo child;

  @override
  Widget build(BuildContext context) {
    final days = child.screenDays;
    final apps = child.topApps;
    final week = days.values.fold(0, (a, b) => a + b);
    return _Card(title: 'Activity, last 7 days', icon: Icons.insights_outlined, children: [
      if (days.isEmpty)
        const Text('No activity reported yet. It appears once the PrimeBook has been used and gone online.')
      else ...[
        Text('${duration(week)} of screen time this week', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        _DayBars(days),
      ],
      if (apps.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('Most used', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        for (final a in apps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [Expanded(child: Text(a.label)), Text(duration(a.ms))]),
          ),
      ],
    ]);
  }
}

/// Seven bars, oldest first; today is the darkest.
class _DayBars extends StatelessWidget {
  const _DayBars(this.dayMs);
  final Map<String, int> dayMs;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final days = [for (var i = 6; i >= 0; i--) today.subtract(Duration(days: i))];
    String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final values = [for (final d in days) dayMs[key(d)] ?? 0];
    final max = values.fold(1, (a, b) => b > a ? b : a);
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return SizedBox(
      height: 130,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(values[i] == 0 ? '' : '${(values[i] / 3600000).toStringAsFixed(1)}h', style: const TextStyle(fontSize: 10)),
                const SizedBox(height: 2),
                Container(
                  height: 84 * values[i] / max + 2,
                  decoration: BoxDecoration(color: PrimeTheme.brand.withValues(alpha: i == 6 ? 1 : 0.5), borderRadius: BorderRadius.circular(4)),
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

class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) => const _Card(title: 'Need help?', icon: Icons.support_agent_outlined, children: [
        Text('Lost, damaged or not working? Talk to the school first: they and PrimeSecure will sort it out together, and quickly. We REALLY care about every PrimeBook and every learner.'),
      ]);
}
