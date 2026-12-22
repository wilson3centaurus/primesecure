import 'dart:async';

import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/backend.dart';
import 'src/store.dart';
import 'src/ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PrimeConfig.initialize();

  final store = FindStore(vault: Vault.secure('primefind'));
  // Opening never waits for the network: the copy on the phone is read first.
  await store.load();

  if (PrimeConfig.isConfigured) {
    final auth = Supabase.instance.client.auth;
    store.backend = SupabaseFindBackend(Supabase.instance.client);
    // A copy without a saved session means the user signed out elsewhere or the
    // app data was partly cleared: do not keep student data around.
    if (store.signedIn && auth.currentSession == null) await store.endSession();
    auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedOut && store.signedIn) store.endSession();
    });
    networkChanges().listen((online) {
      store.setOffline(!online);
      if (online) store.sync();
    });
    unawaited(hasNetwork().then((online) => store.setOffline(!online)));
  }

  runApp(PrimeFindApp(store: store));
}

class PrimeFindApp extends StatelessWidget {
  const PrimeFindApp({super.key, required this.store});
  final FindStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PrimeFind',
      debugShowCheckedModeBanner: false,
      theme: PrimeTheme.light(),
      home: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (!PrimeConfig.isConfigured) {
            return const Scaffold(body: Center(child: Padding(padding: EdgeInsets.all(32), child: Text('This build has no server settings. Build it with apps/build-android.ps1.', textAlign: TextAlign.center))));
          }
          if (!store.signedIn) {
            return StaffLoginScreen(
              appName: 'PrimeFind',
              icon: Icons.travel_explore,
              blurb: 'Find any PrimeBook by its PrimeID, QR code or label.',
              onSignedIn: store.startSession,
            );
          }
          return AppLock(child: HomeScreen(store: store));
        },
      ),
    );
  }
}
