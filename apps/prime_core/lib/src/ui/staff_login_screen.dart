import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../directory/directory_sync.dart';
import '../staff.dart';
import 'brand.dart';

/// Email + password sign-in with the dashboard account, for the staff apps
/// (PrimeFind, PrimeAdmin). Only school admins and RoboKorda admins get in.
class StaffLoginScreen extends StatefulWidget {
  const StaffLoginScreen({super.key, required this.appName, required this.icon, required this.blurb, required this.onSignedIn});

  final String appName;
  final IconData icon;
  final String blurb;

  /// Called with the admin's profile; it starts the app's session and first sync.
  final Future<void> Function(StaffProfile profile) onSignedIn;

  @override
  State<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends State<StaffLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    final email = _email.text.trim(), password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your dashboard email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final db = Supabase.instance.client;
    try {
      await db.auth.signInWithPassword(email: email, password: password);
      final profile = await StaffProfile.fetch(db);
      if (!profile.isAdmin) {
        await db.auth.signOut();
        throw StateError('${widget.appName} is for school admins and RoboKorda admins. This account is a ${profile.roleLabel.toLowerCase()}.');
      }
      await widget.onSignedIn(profile);
    } on AuthApiException catch (e) {
      setState(() => _error = e.statusCode == '400' ? 'That email and password do not match.' : e.message);
    } on StateError catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = isOfflineError(e)
          ? 'No connection. Signing in needs the internet once; after that ${widget.appName} works offline.'
          : 'Could not sign in: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            BrandHeader(appName: widget.appName, blurb: '${widget.blurb} For school admins and RoboKorda admins: sign in with your dashboard account.'),
            const SizedBox(height: 32),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _signIn(),
              decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline)),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _signIn,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Sign in'),
            ),
            const SizedBox(height: 24),
            Text(
              'After the first sign-in ${widget.appName} saves what you look after on this phone, so it opens and works without internet.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 28),
            const BrandFooter(),
          ],
        ),
      ),
    );
  }
}
