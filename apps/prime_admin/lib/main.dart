import 'dart:async';

import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/backend.dart';
import 'src/store.dart';
import 'src/ui/home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PrimeConfig.initialize();

  final store = AdminStore(vault: Vault.secure('primeadmin'));
  // Opening never waits for the network: the copy on the phone is read first.
  await store.load();

  if (PrimeConfig.isConfigured) {
    final auth = Supabase.instance.client.auth;
    store.backend = SupabaseAdminBackend(Supabase.instance.client);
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

  runApp(PrimeAdminApp(store: store));
}

class PrimeAdminApp extends StatelessWidget {
  const PrimeAdminApp({super.key, required this.store});
  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PrimeAdmin',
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
              appName: 'PrimeAdmin',
              icon: Icons.admin_panel_settings_outlined,
              blurb: 'Your school\'s PrimeBooks, apps and settings, in your pocket.',
              onSignedIn: store.startSession,
            );
          }
          return AppLock(child: AdminHome(store: store));
        },
      ),
    );
  }
}
