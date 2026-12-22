import 'dart:async';

import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../store.dart';
import 'apps_tab.dart';
import 'devices_tab.dart';
import 'overview_tab.dart';
import 'settings_tab.dart';

class AdminHome extends StatefulWidget {
  const AdminHome({super.key, required this.store});
  final AdminStore store;

  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _timer;
  final _updater = AppUpdater(appName: 'PrimeAdmin');
  AdminStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.sync();
    _updater.check();
    _timer = Timer.periodic(const Duration(minutes: 10), (_) {
      store.sync();
      _updater.check(every: const Duration(hours: 6));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _updater.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _updater.check(every: const Duration(hours: 6));
    final last = store.clock.lastSyncedAt;
    if (last == null || DateTime.now().toUtc().difference(last) > const Duration(minutes: 2)) store.sync();
  }

  Future<void> _checkUpdates() async {
    await _updater.check();
    if (!mounted || _updater.visible) return;
    final v = _updater.installedVersion;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('You have the latest PrimeAdmin${v == null || v.isEmpty ? '' : ' ($v)'}.')));
  }

  Future<void> _pickSchool() async {    final schools = (store.snapshot?.schools.entries.toList() ?? [])..sort((a, b) => a.value.compareTo(b.value));
    final filter = ValueNotifier('');
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.75,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                autofocus: true,
                onChanged: (v) => filter.value = v.toLowerCase(),
                decoration: const InputDecoration(hintText: 'Search schools', prefixIcon: Icon(Icons.search)),
              ),
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: filter,
                builder: (_, q, _) {
                  final list = schools.where((s) => s.value.toLowerCase().contains(q)).toList();
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(list[i].value),
                      subtitle: Text('${store.snapshot!.devicesOf(list[i].key).length} PrimeBooks'),
                      trailing: list[i].key == store.schoolId ? const Icon(Icons.check, color: PrimeTheme.brand) : null,
                      onTap: () => Navigator.pop(ctx, list[i].key),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
    if (picked != null) await store.selectSchool(picked);
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(store.pendingActions > 0
            ? '${store.pendingActions} changes have not been sent yet and will be lost. The offline copy is removed from this phone.'
            : 'The offline copy is removed from this phone. Signing in again needs the internet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok != true) return;
    await store.endSession();
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final p = store.profile!;
        final schoolTitle = Text(store.schoolName(store.schoolId), overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700));
        final tabs = [
          OverviewTab(store: store, onOpenDevices: () => setState(() => _tab = 1)),
          DevicesTab(store: store),
          AppsTab(store: store),
          SettingsTab(store: store),
        ];
        return Scaffold(
          appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (p.isRoboKorda)
                InkWell(onTap: _pickSchool, child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: schoolTitle), const Icon(Icons.arrow_drop_down)]))
              else
                schoolTitle,
              Text('${p.firstName} · ${p.roleLabel}', style: Theme.of(context).textTheme.labelSmall),
            ]),
            actions: [
              IconButton(
                tooltip: 'Actions',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => OutboxScreen(
                    listenable: store,
                    entries: () => store.snapshot?.outbox.entries ?? const [],
                    clock: () => store.clock,
                    onRefresh: store.sync,
                  ),
                )),
                icon: Badge(isLabelVisible: store.pendingActions > 0, label: Text('${store.pendingActions}'), child: const Icon(Icons.outbox_outlined)),
              ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'school' => _pickSchool(),
                  'full' => store.sync(full: true),
                  'update' => _checkUpdates(),
                  _ => _signOut(),
                },
                itemBuilder: (_) => [
                  if (p.isRoboKorda) const PopupMenuItem(value: 'school', child: Text('Switch school')),
                  const PopupMenuItem(value: 'full', child: Text('Download everything again')),
                  const PopupMenuItem(value: 'update', child: Text('Check for updates')),
                  const PopupMenuItem(value: 'out', child: Text('Sign out')),
                ],
              ),
            ],
          ),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            UpdateBanner(updater: _updater),
            Expanded(child: tabs[_tab]),
          ]),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: 'Overview'),
              NavigationDestination(icon: Icon(Icons.laptop_chromebook_outlined), selectedIcon: Icon(Icons.laptop_chromebook), label: 'PrimeBooks'),
              NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps), label: 'Apps'),
              NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Settings'),
            ],
          ),
        );
      },
    );
  }
}
