import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../models.dart';
import '../store.dart';

/// Which apps PrimeBooks get: the App Store offer (on/off per app) and the blocked
/// list (apps removed from the school's PrimeBooks and kept off).
class AppsTab extends StatefulWidget {
  const AppsTab({super.key, required this.store});
  final AdminStore store;

  @override
  State<AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends State<AppsTab> {
  int _section = 0;
  final _query = TextEditingController();

  AdminStore get store => widget.store;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _blockPicker() async {
    List<({String packageName, String label, int devices})>? seen;
    String? error;
    try {
      seen = await store.seenApps();
    } catch (e) {
      error = isOfflineError(e) ? 'Listing installed apps needs the internet. You can still type a package name.' : '$e';
    }
    if (!mounted) return;
    final already = {for (final b in store.school?.blocked ?? const <BlockedApp>[]) b.packageName};
    final manual = TextEditingController();
    final chosen = <String, String>{};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.8,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Block apps on this school\'s PrimeBooks', style: Theme.of(ctx).textTheme.titleMedium),
              ),
              if (error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(error, style: const TextStyle(color: Color(0xFF8A5300)))),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: TextField(
                  controller: manual,
                  decoration: const InputDecoration(labelText: 'Or type a package name', hintText: 'com.example.game'),
                ),
              ),
              Expanded(
                child: ListView(children: [
                  for (final a in seen ?? const <({String packageName, String label, int devices})>[])
                    if (!already.contains(a.packageName))
                      CheckboxListTile(
                        value: chosen.containsKey(a.packageName),
                        onChanged: (v) => setSheet(() => v == true ? chosen[a.packageName] = a.label : chosen.remove(a.packageName)),
                        title: Text(a.label.isEmpty ? a.packageName : a.label),
                        subtitle: Text('${a.packageName} · on ${a.devices} PrimeBooks'),
                      ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Block selected'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok != true) return;
    final typed = manual.text.trim();
    if (typed.isNotEmpty) {
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$').hasMatch(typed)) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That is not a package name (it looks like com.example.app).')));
        return;
      }
      chosen[typed] = chosen[typed] ?? '';
    }
    if (chosen.isEmpty) return;
    await store.blockApps([for (final e in chosen.entries) (packageName: e.key, label: e.value)]);
  }

  @override
  Widget build(BuildContext context) {
    final school = store.school;
    final q = _query.text.trim().toLowerCase();
    final apps = (school?.apps ?? const <AppItem>[]).where((a) => q.isEmpty || a.title.toLowerCase().contains(q) || (a.packageName ?? '').contains(q)).toList();
    final blocked = (school?.blocked ?? const <BlockedApp>[]).where((b) => q.isEmpty || b.name.toLowerCase().contains(q) || b.packageName.contains(q)).toList();
    return Scaffold(
      floatingActionButton: _section == 1
          ? FloatingActionButton.extended(onPressed: _blockPicker, icon: const Icon(Icons.block), label: const Text('Block an app'))
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('App Store'), icon: Icon(Icons.storefront_outlined)),
              ButtonSegment(value: 1, label: Text('Blocked'), icon: Icon(Icons.block)),
            ],
            selected: {_section},
            onSelectionChanged: (s) => setState(() => _section = s.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(controller: _query, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Search apps', prefixIcon: Icon(Icons.search))),
        ),
        Expanded(
          child: _section == 0
              ? (apps.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('No apps yet. Apps are added to the App Store from the dashboard.', textAlign: TextAlign.center)))
                  : ListView.builder(
                      itemCount: apps.length,
                      itemBuilder: (_, i) {
                        final a = apps[i];
                        final waiting = store.pendingFor((e) => e.kind == 'app_enabled' && (e.payload['app'] as Map)['id'] == a.id);
                        return SwitchListTile(
                          value: a.enabled,
                          onChanged: (v) => store.setAppEnabled(a, v),
                          secondary: CircleAvatar(child: Text(a.title.isEmpty ? '?' : a.title[0].toUpperCase())),
                          title: Text(a.title),
                          subtitle: Text([
                            a.shared ? 'RoboKorda app' : 'School upload',
                            if (a.category.isNotEmpty) a.category,
                            if (waiting) 'waiting to send',
                          ].join(' · ')),
                        );
                      },
                    ))
              : (blocked.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('No blocked apps. Blocked apps are removed from PrimeBooks and kept off, even offline.', textAlign: TextAlign.center)))
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 88),
                      itemCount: blocked.length,
                      itemBuilder: (_, i) {
                        final b = blocked[i];
                        final waiting = b.id.startsWith('pending-');
                        return ListTile(
                          leading: const CircleAvatar(backgroundColor: Color(0xFFFDE2E2), foregroundColor: Color(0xFFB42318), child: Icon(Icons.block, size: 18)),
                          title: Text(b.name),
                          subtitle: Text([b.packageName, if (b.everySchool) 'blocked by RoboKorda for every school', if (waiting) 'waiting to send'].join(' · ')),
                          trailing: b.everySchool && !(store.profile?.isRoboKorda ?? false)
                              ? null
                              : TextButton(onPressed: () => store.unblockApp(b), child: const Text('Unblock')),
                        );
                      },
                    )),
        ),
      ]),
    );
  }
}
