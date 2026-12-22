import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prime_core/prime_core.dart';

import '../store.dart';

/// Device controls stored in the school's `hub_settings` row; same titles and
/// descriptions as the dashboard's Workspace settings. A trigger queues a sync
/// for the school's PrimeBooks when one changes.
const deviceControls = <(String, String, String)>[
  ('block_usb_storage', 'Block USB drives and SD cards', 'Request Android to prevent physical-media mounting. Test both a USB flash drive and an SD card on PrimeOS.'),
  ('block_usb_transfer', 'Block USB file transfer', 'Prevent file transfers between the PrimeBook and a computer.'),
  ('block_bluetooth_transfer', 'Block Bluetooth file sharing', 'Request Android to prevent outgoing Bluetooth sharing. Full Bluetooth blocking is stronger.'),
  ('block_bluetooth', 'Block Bluetooth entirely', 'Also affects Bluetooth headphones, mice and keyboards.'),
  ('lock_device_settings', 'Lock security and account settings', 'Restricts account changes, extra users, unknown installers, VPN, date/time, airplane mode, tethering and network reset.'),
  ('lock_network_settings', 'Lock mobile-network configuration', 'Wi-Fi selection always stays available; this restricts mobile-network settings only.'),
  ('block_debugging_features', 'Disable developer and ADB debugging', 'Turn on after provisioning and password recovery are verified: USB/wireless ADB and the PC setup connection stop.'),
  ('block_factory_reset', 'Block factory reset in Android Settings', 'Does not block hardware recovery wipes or firmware flashing.'),
  ('block_add_users', 'Prevent new users and guests', 'Stop standard Android user creation. Existing users and their files are kept.'),
  ('block_user_switch', 'Prevent switching user or guest', 'Request Android user-switching restrictions.'),
  ('hide_file_managers', 'Use PrimeSecure for student media', 'Hide known user-installed file managers.'),
  ('keep_wifi_on', 'Keep Wi-Fi enabled', 'Restore Wi-Fi and keep a connection while the PrimeBook is on.'),
  ('usage_reporting', 'Collect school usage summaries', 'Screen time and app use for the Overview. No screen or message contents are recorded.'),
];

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.store});
  final AdminStore store;

  Future<void> _upload(BuildContext context) async {
    final photo = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2560, maxHeight: 2560, imageQuality: 88);
    if (photo == null || !context.mounted) return;
    final size = await photo.length();
    if (size > 8000000) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a picture of 8 MB or less.')));
      return;
    }
    final lower = photo.name.toLowerCase();
    final mime = lower.endsWith('.png') ? 'image/png' : lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
    final name = TextEditingController(text: photo.name.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '').replaceAll('_', ' '));
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New wallpaper'),
        content: TextField(controller: name, maxLength: 160, decoration: const InputDecoration(labelText: 'Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Upload')),
        ],
      ),
    );
    if (ok != true) return;
    await store.uploadWallpaper(photo.path, title: name.text.trim().isEmpty ? 'Wallpaper' : name.text.trim(), mime: mime);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Wallpaper saved. It uploads when there is internet; PrimeBooks get it at their next sync.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final school = store.school;
    final settings = school?.settings ?? const <String, dynamic>{};
    return ListView(padding: const EdgeInsets.symmetric(vertical: 12), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Wallpapers', style: Theme.of(context).textTheme.titleSmall),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Card(
          child: Column(children: [
            for (final w in (school?.wallpapers.entries ?? const <MapEntry<String, String>>[]).take(12))
              ListTile(dense: true, leading: const Icon(Icons.wallpaper_outlined), title: Text(w.value)),
            if (school?.wallpapers.isEmpty ?? true) const ListTile(dense: true, title: Text('No school wallpapers yet.')),
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined, color: PrimeTheme.brand),
              title: const Text('Upload a wallpaper'),
              subtitle: const Text('JPG, PNG or WebP, up to 8 MB. Students can pick it in PrimeSecure.'),
              onTap: () => _upload(context),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 20),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Device controls', style: Theme.of(context).textTheme.titleSmall),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Card(
          child: Column(children: [
            for (final (key, title, description) in deviceControls)
              SwitchListTile(
                value: settings[key] == true,
                onChanged: school == null ? null : (v) => store.saveSetting(key, v, title: title),
                title: Text(title),
                subtitle: Text([
                  description,
                  if (store.pendingFor((e) => e.kind == 'setting' && e.payload['key'] == key)) 'Waiting to send.',
                ].join(' ')),
                isThreeLine: true,
              ),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'Changes reach connected PrimeBooks within minutes; offline ones catch up when they reconnect. Support contacts, Wi-Fi networks and the location interval stay on the dashboard.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ]);
  }
}
