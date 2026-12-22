import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../backend.dart';
import '../store.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store});
  final FindStore store;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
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
        throw StateError('PrimeFind is for school admins and RoboKorda admins. This account is a ${profile.roleLabel.toLowerCase()}.');
      }
      await widget.store.startSession(profile);
    } on AuthApiException catch (e) {
      setState(() => _error = e.statusCode == '400' ? 'That email and password do not match.' : e.message);
    } on StateError catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = isOfflineError(e)
          ? 'No connection. Signing in needs the internet once; after that PrimeFind works offline.'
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
            const Icon(Icons.travel_explore, size: 56, color: PrimeTheme.brand),
            const SizedBox(height: 16),
            Text('PrimeFind', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const Text(
              'Find any PrimeBook by its PrimeID, QR code or label. For school admins and RoboKorda admins: sign in with your dashboard account.',
              textAlign: TextAlign.center,
            ),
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
              'After the first sign-in PrimeFind downloads the PrimeBooks you are allowed to see, so searching and scanning work without internet.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
