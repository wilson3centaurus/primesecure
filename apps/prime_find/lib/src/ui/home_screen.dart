import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../store.dart';
import 'device_screen.dart';
import 'scan_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});
  final FindStore store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _query = TextEditingController();
  Timer? _timer;
  bool _showLost = false;
  final _updater = AppUpdater(appName: 'PrimeFind');

  FindStore get store => widget.store;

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
    _query.dispose();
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('You have the latest PrimeFind${v == null || v.isEmpty ? '' : ' ($v)'}.')));
  }

  void _open(DeviceRecord d) =>      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeviceScreen(store: store, deviceId: d.id)));

  Future<void> _scanQr() async {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanScreen()));
    if (raw == null || !mounted) return;
    final id = primeIdFromQr(raw);
    final hits = store.index.exact(id);
    _showMatches(hits, read: id);
  }

  Future<void> _readLabel() async {
    final photo = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2200, imageQuality: 90);
    if (photo == null || !mounted) return;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final text = await recognizer.processImage(InputImage.fromFilePath(photo.path));
      if (!mounted) return;
      _showMatches(store.index.fromText(text.text), read: text.text.trim());
    } finally {
      await recognizer.close();
    }
  }

  void _showMatches(List<DeviceRecord> hits, {required String read}) {
    if (hits.length == 1) {
      _open(hits.single);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(hits.isEmpty ? 'No PrimeBook found' : '${hits.length} PrimeBooks match', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (hits.isEmpty) ...[
              Text('We read: "${read.length > 160 ? '${read.substring(0, 160)}…' : read}"'),
              const SizedBox(height: 8),
              Text(
                'It is not in this phone\'s copy (${store.clock.describe().toLowerCase()}). A PrimeBook registered in the last few minutes appears after the next refresh online.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
            for (final d in hits)
              DeviceTile(device: d, schoolName: store.schoolName(d.schoolId), onTap: () {
                Navigator.pop(ctx);
                _open(d);
              }),
          ]),
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(store.pendingActions > 0
            ? '${store.pendingActions} actions have not been sent yet and will be lost. The offline copy is removed from this phone.'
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
        final p = store.profile;
        final q = _query.text;
        final results = q.trim().isEmpty ? (_showLost ? store.index.lost : const <DeviceRecord>[]) : store.index.search(q);
        final firstDownload = store.index.length == 0 && store.clock.lastSyncedAt == null;
        return Scaffold(
          appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('PrimeFind', style: TextStyle(fontWeight: FontWeight.w700)),
              if (p != null)
                Text(
                  p.isRoboKorda ? '${p.firstName} · RoboKorda admin' : '${p.firstName} · ${store.schoolName(p.schoolId ?? '')}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ]),
            actions: [
              IconButton(
                tooltip: 'Actions',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OutboxScreen(
                  listenable: store,
                  entries: () => store.snapshot?.outbox.entries ?? const [],
                  clock: () => store.clock,
                  onRefresh: store.sync,
                ))),
                icon: Badge(isLabelVisible: store.pendingActions > 0, label: Text('${store.pendingActions}'), child: const Icon(Icons.outbox_outlined)),
              ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'full' => store.sync(full: true),
                  'update' => _checkUpdates(),
                  _ => _signOut(),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'full', child: Text('Download everything again')),
                  PopupMenuItem(value: 'update', child: Text('Check for updates')),
                  PopupMenuItem(value: 'out', child: Text('Sign out')),
                ],
              ),
            ],
          ),
          body: Column(children: [
            SyncBanner(clock: store.clock, pendingActions: store.pendingActions, onRefresh: () => store.sync()),
            UpdateBanner(updater: _updater),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'PrimeID, serial or student name',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: q.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(_query.clear)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(child: FilledButton.icon(onPressed: _scanQr, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan QR'))),
                const SizedBox(width: 12),
                Expanded(child: FilledButton.tonalIcon(onPressed: _readLabel, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Read label'))),
              ]),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: firstDownload
                  ? (store.clock.syncing ? const SkeletonList() : _empty('Connect to the internet once so PrimeFind can download the PrimeBooks you look after.'))
                  : q.trim().isEmpty && !_showLost
                      ? _summary()
                      : results.isEmpty
                          ? _empty(_showLost ? 'No PrimeBooks are reported lost. 🎉' : 'No match on this phone for "$q".')
                          : ListView.separated(
                              itemCount: results.length + (_showLost && q.trim().isEmpty ? 1 : 0),
                              separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                              itemBuilder: (_, i) {
                                if (_showLost && q.trim().isEmpty) {
                                  if (i == 0) {
                                    return ListTile(
                                      leading: const Icon(Icons.arrow_back),
                                      title: const Text('Reported lost'),
                                      onTap: () => setState(() => _showLost = false),
                                    );
                                  }
                                  i--;
                                }
                                final d = results[i];
                                return DeviceTile(device: d, schoolName: store.schoolName(d.schoolId), onTap: () => _open(d));
                              },
                            ),
            ),
          ]),
        );
      },
    );
  }

  Widget _empty(String text) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center)));

  Widget _summary() {
    final lost = store.index.lost.length;
    final schools = store.snapshot?.schools.length ?? 0;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: ListTile(
          leading: const Icon(Icons.offline_pin_outlined, color: PrimeTheme.brand),
          title: Text('${store.index.length} PrimeBooks saved on this phone'),
          subtitle: Text(schools == 1 ? '1 school · search and scan work offline' : '$schools schools · search and scan work offline'),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: Icon(Icons.report_gmailerrorred, color: lost > 0 ? const Color(0xFFB42318) : Colors.grey),
          title: Text(lost == 1 ? '1 PrimeBook reported lost' : '$lost PrimeBooks reported lost'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => _showLost = true),
        ),
      ),
    ]);
  }
}
