import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:prime_core/prime_core.dart';

import 'src/api.dart';
import 'src/store.dart';
import 'src/ui/connect_screen.dart';
import 'src/ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = ParentStore(vault: Vault.secure('primeparent'), api: HttpParentApi(baseUrl: HttpParentApi.defaultBaseUrl));
  // Opening never waits for the network: the copy on the phone is read first.
  await store.load();

  // Invite links: primeparent://invite?code=ABCD-EFGH-JKLM (from the invite page).
  final links = AppLinks();
  void takeLink(Uri? uri) {
    if (uri == null || uri.scheme != 'primeparent') return;
    final code = uri.queryParameters['code'];
    if (code != null && code.isNotEmpty) store.incomingCode.value = code;
  }

  unawaited(links.getInitialLink().then(takeLink).catchError((_) {}));
  links.uriLinkStream.listen(takeLink, onError: (_) {});

  networkChanges().listen((online) {
    store.setOffline(!online);
    if (online) store.sync();
  });
  unawaited(hasNetwork().then((online) => store.setOffline(!online)));

  runApp(PrimeParentApp(store: store));
}

class PrimeParentApp extends StatefulWidget {
  const PrimeParentApp({super.key, required this.store});
  final ParentStore store;

  @override
  State<PrimeParentApp> createState() => _PrimeParentAppState();
}

class _PrimeParentAppState extends State<PrimeParentApp> with WidgetsBindingObserver {
  Timer? _periodic;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.sync();
    _periodic = Timer.periodic(const Duration(minutes: 10), (_) => widget.store.sync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.store.sync();
  }

  @override
  void dispose() {
    _periodic?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PrimeParent',
      debugShowCheckedModeBanner: false,
      theme: PrimeTheme.light(),
      home: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => widget.store.signedIn ? HomeScreen(store: widget.store) : ConnectScreen(store: widget.store),
      ),
    );
  }
}
