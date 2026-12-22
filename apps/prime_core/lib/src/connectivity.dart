import 'package:connectivity_plus/connectivity_plus.dart';

/// Emits true when the phone gains a network (Wi-Fi, mobile data, ethernet) and
/// false when it loses all of them. A network is not a guarantee of internet:
/// apps still treat every request as able to fail and keep showing their copy.
Stream<bool> networkChanges() => Connectivity()
    .onConnectivityChanged
    .map((results) => results.any((r) => r != ConnectivityResult.none))
    .distinct();

Future<bool> hasNetwork() async {
  final results = await Connectivity().checkConnectivity();
  return results.any((r) => r != ConnectivityResult.none);
}
