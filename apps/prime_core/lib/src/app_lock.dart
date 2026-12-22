import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

/// Asks for the phone's own fingerprint, face, PIN or pattern when the app opens
/// and when it comes back after [relockAfter] in the background. The offline copy
/// holds student data, so an unlocked phone left on a desk must not show it.
///
/// A phone with no screen lock at all cannot be asked; the app then opens and
/// [AppLock] shows a reminder to set one.
class AppLock extends StatefulWidget {
  const AppLock({super.key, required this.child, this.enabled = true, this.relockAfter = const Duration(minutes: 2)});

  final Widget child;
  final bool enabled;
  final Duration relockAfter;

  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
  final _auth = LocalAuthentication();
  bool _unlocked = false;
  bool _checking = false;
  bool _noScreenLock = false;
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _unlock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _backgroundedAt != null) {
      final away = DateTime.now().difference(_backgroundedAt!);
      _backgroundedAt = null;
      if (away >= widget.relockAfter && widget.enabled && !_noScreenLock) {
        setState(() => _unlocked = false);
        _unlock();
      }
    }
  }

  Future<void> _unlock() async {
    if (!widget.enabled) {
      setState(() => _unlocked = true);
      return;
    }
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) {
        setState(() {
          _noScreenLock = true;
          _unlocked = true;
        });
        return;
      }
      final ok = await _auth.authenticate(localizedReason: 'Unlock to see PrimeBook records', persistAcrossBackgrounding: true);
      if (mounted) setState(() => _unlocked = ok);
    } catch (_) {
      // No enrolled lock or a platform error: do not strand the user.
      if (mounted) {
        setState(() {
          _noScreenLock = true;
          _unlocked = true;
        });
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked) {
      if (!_noScreenLock) return widget.child;
      return Column(children: [
        Expanded(child: widget.child),
        Material(
          color: Colors.amber.shade100,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text('Tip: set a screen lock on this phone. It protects the student records saved here.',
                  style: TextStyle(fontSize: 12, color: Colors.amber.shade900)),
            ),
          ),
        ),
      ]);
    }
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline, size: 56, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            const Text('Locked', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text('Student records are saved on this phone, so we ask first.', textAlign: TextAlign.center),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _checking ? null : _unlock,
              icon: const Icon(Icons.fingerprint),
              label: const Text('Unlock'),
            ),
          ]),
        ),
      ),
    );
  }
}
