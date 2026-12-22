import 'package:flutter/material.dart';

import 'app_updater.dart';

/// "A new version is ready": sits under the sync line on every Prime app's home screen.
/// Invisible when there is nothing to offer.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        if (!updater.visible) return const SizedBox.shrink();
        final r = updater.release;
        final t = Theme.of(context).textTheme;
        final busy = updater.state == UpdateState.downloading || updater.state == UpdateState.installing;
        return Material(
          color: const Color(0xFFE8F6EE),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.system_update_alt, size: 20, color: Color(0xFF067647)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    updater.state == UpdateState.failed
                        ? 'Update did not finish'
                        : busy
                            ? (updater.state == UpdateState.installing ? 'Ready to install…' : 'Downloading ${r?.version ?? ''}…')
                            : '${updater.appName} ${r?.version ?? ''} is ready',
                    style: t.titleSmall?.copyWith(color: const Color(0xFF067647), fontWeight: FontWeight.w700),
                  ),
                ),
                if (!busy) TextButton(onPressed: updater.install, child: Text(updater.state == UpdateState.failed ? 'Try again' : 'Update')),
                if (updater.state == UpdateState.available) TextButton(onPressed: updater.dismiss, child: const Text('Later')),
              ]),
              if (updater.state == UpdateState.downloading) Padding(padding: const EdgeInsets.only(top: 6, right: 8), child: LinearProgressIndicator(value: updater.progress)),
              if (updater.message != null) Padding(padding: const EdgeInsets.only(top: 4, right: 8), child: Text(updater.message!, style: t.bodySmall)),
              if (updater.state == UpdateState.available && (r?.notes ?? '').isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 2, right: 8), child: Text("What's new: ${r!.notes}", style: t.bodySmall)),
            ]),
          ),
        );
      },
    );
  }
}
