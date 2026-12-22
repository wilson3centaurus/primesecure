import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../models.dart';
import '../store.dart';
import 'child_view.dart';
import 'connect_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store, required this.updater});
  final ParentStore store;
  final AppUpdater updater;

  Future<void> _signOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out of PrimeParent?'),
        content: const Text('Your children\'s details are removed from this phone. To connect again you need a new invite from the school.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok == true) await store.signOut();
  }

  Future<void> _checkUpdates(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await updater.check();
    if (updater.visible) return;
    final v = updater.installedVersion;
    messenger.showSnackBar(SnackBar(content: Text('You have the latest PrimeParent${v == null || v.isEmpty ? '' : ' ($v)'}.')));
  }

  @override
  Widget build(BuildContext context) {
    final home = store.home;    final children = home?.children ?? const <ChildInfo>[];
    Widget body;
    if (home == null) {
      body = store.clock.syncing || store.clock.lastSyncedAt == null
          ? const SkeletonList()
          : const _Empty('We could not load your children yet. Pull down to try again.');
    } else if (children.isEmpty) {
      body = const _Empty("No PrimeBook is connected to your account any more. This happens when a PrimeBook is reassigned. Please ask the school for a new invite; we're here to help.");
    } else if (children.length == 1) {
      body = ChildView(store: store, child: children.single);
    } else {
      body = RefreshIndicator(
        onRefresh: store.sync,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          for (final c in children)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text(c.firstName.isEmpty ? '?' : c.firstName[0])),
                title: Text(c.studentName),
                subtitle: Text([c.classLabel, c.schoolName].where((s) => s.isNotEmpty).join(' · ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ListenableBuilder(
                    listenable: store,
                    builder: (context, _) {
                      final fresh = store.home?.child(c.deviceId);
                      return Scaffold(
                        appBar: AppBar(title: Text(c.firstName)),
                        body: Column(children: [
                          SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: store.sync),
                          Expanded(child: fresh == null ? const _Empty('This PrimeBook is no longer connected.') : ChildView(store: store, child: fresh)),
                        ]),
                      );
                    },
                  ),
                )),
              ),
            ),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(home == null || home.parentFirstName.isEmpty ? 'PrimeParent' : 'Hello, ${home.parentFirstName}'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'add') Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConnectScreen(store: store, addingChild: true)));
              if (v == 'out') _signOut(context);
              if (v == 'update') _checkUpdates(context);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'add', child: Text('Add another child')),
              PopupMenuItem(value: 'update', child: Text('Check for updates')),
              PopupMenuItem(value: 'out', child: Text('Sign out')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: store.sync),
        UpdateBanner(updater: updater),
        Expanded(child: body),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center)));
}
