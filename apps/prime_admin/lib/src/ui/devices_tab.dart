import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';
import 'device_screen.dart';
import 'overview_tab.dart' show isOnline;

enum DeviceFilter { all, online, offline, lost, locked }

class DevicesTab extends StatefulWidget {
  const DevicesTab({super.key, required this.store});
  final AdminStore store;

  @override
  State<DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends State<DevicesTab> {
  final _query = TextEditingController();
  DeviceFilter _filter = DeviceFilter.all;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool _matches(DeviceRecord d) => switch (_filter) {
        DeviceFilter.all => true,
        DeviceFilter.online => d.status != 'pending' && isOnline(d),
        DeviceFilter.offline => d.status != 'pending' && !isOnline(d),
        DeviceFilter.lost => d.lostMode,
        DeviceFilter.locked => d.status == 'locked' || d.status == 'suspended',
      };

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final q = _query.text.trim();
    final base = q.isEmpty ? store.index.all : store.index.search(q, limit: 500);
    final list = base.where((d) => d.status != 'retired' && _matches(d)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: TextField(
          controller: _query,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'PrimeID, serial or student name',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: q.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(_query.clear)),
          ),
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          for (final f in DeviceFilter.values)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Text(switch (f) {
                  DeviceFilter.all => 'All',
                  DeviceFilter.online => 'Online',
                  DeviceFilter.offline => 'Offline',
                  DeviceFilter.lost => 'Lost',
                  DeviceFilter.locked => 'Locked / suspended',
                }),
                selected: _filter == f,
                onSelected: (_) => setState(() => _filter = f),
              ),
            ),
        ]),
      ),
      Expanded(
        child: store.index.length == 0 && store.clock.syncing
            ? const SkeletonList()
            : list.isEmpty
                ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('No PrimeBooks match.', textAlign: TextAlign.center)))
                : RefreshIndicator(
                    onRefresh: () => store.sync(),
                    child: ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                      itemBuilder: (_, i) => DeviceTile(
                        device: list[i],
                        schoolName: store.schoolName(list[i].schoolId),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdminDeviceScreen(store: store, deviceId: list[i].id))),
                      ),
                    ),
                  ),
      ),
    ]);
  }
}
