import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// One published version of an app, from `<App>.json` in the public downloads bucket
/// (written by the dashboard's "App updates" page or apps/publish-android.ps1).
class AppRelease {
  const AppRelease({required this.version, required this.build, required this.url, required this.sha256, this.notes = ''});

  /// "1.0.1" (what people see).
  final String version;

  /// The number after the "+" in pubspec (1.0.1+2 → 2); a bigger number is newer.
  final int build;
  final String url;
  final String sha256;
  final String notes;

  /// Picks the right APK for this phone. [abi] is Build.SUPPORTED_ABIS[0].
  static AppRelease? fromManifest(Map<String, dynamic> m, {required String abi}) {
    final v = (m['version'] as String?) ?? '';
    final plus = v.indexOf('+');
    final build = (m['build_number'] as num?)?.toInt() ?? int.tryParse(plus < 0 ? '' : v.substring(plus + 1));
    if (build == null) return null;
    final key = abi.startsWith('arm64') || abi.startsWith('x86_64') ? 'arm64' : 'arm32';
    final apk = (m[key] ?? m['arm64']) as Map?;
    final url = (apk?['versioned_url'] ?? apk?['url']) as String?;
    final sha = apk?['sha256'] as String?;
    if (url == null || sha == null || !url.startsWith('https://') || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha)) return null;
    return AppRelease(version: plus < 0 ? v : v.substring(0, plus), build: build, url: url, sha256: sha.toLowerCase(), notes: (m['notes'] as String?) ?? '');
  }
}

enum UpdateState { idle, checking, available, downloading, installing, failed }

/// Checks for a newer version of this app and installs it. Updates are never forced and
/// never get in the way: everything here fails quietly into "no update" when offline.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required this.appName,
    String? baseUrl,
    Future<String> Function(String url)? fetch,
    Future<int> Function()? installedBuild,
    Future<String> Function()? abi,
    Stream<OtaEvent> Function(AppRelease release)? installer,
    DateTime Function()? now,
  })  : baseUrl = baseUrl ?? defaultBaseUrl,
        _fetch = fetch ?? _httpGet,
        _installedBuild = installedBuild ?? _packageBuild,
        _abi = abi ?? _deviceAbi,
        _installer = installer,
        _now = now ?? DateTime.now;

  /// Public Storage bucket of the self-hosted server (override with --dart-define=PRIMEAPPS_BASE=...).
  static const defaultBaseUrl = String.fromEnvironment('PRIMEAPPS_BASE', defaultValue: 'https://api.robokorda.duckdns.org/storage/v1/object/public/primesecure-apps');

  final String appName;
  final String baseUrl;
  final Future<String> Function(String url) _fetch;
  final Future<int> Function() _installedBuild;
  final Future<String> Function() _abi;
  final Stream<OtaEvent> Function(AppRelease release)? _installer;
  final DateTime Function() _now;

  UpdateState state = UpdateState.idle;
  AppRelease? release;
  String? installedVersion;
  double? progress;
  String? message;
  DateTime? lastChecked;
  int? _dismissedBuild;

  /// Show the banner: a newer version exists and the person has not said "Later".
  bool get visible => switch (state) {
        UpdateState.available => release != null && release!.build != _dismissedBuild,
        UpdateState.downloading || UpdateState.installing || UpdateState.failed => true,
        _ => false,
      };

  static Future<String> _httpGet(String url) async {
    final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw http.ClientException('HTTP ${res.statusCode}');
    return utf8.decode(res.bodyBytes);
  }

  // versionCode is build + 1000 (arm32) or + 2000 (arm64) for split builds.
  static Future<int> _packageBuild() async => (int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0) % 1000;

  static Future<String> _deviceAbi() async => (await OtaUpdate().getAbi()) ?? 'arm64-v8a';

  /// Looks for a newer version. Quiet when offline; skipped if checked in the last [every].
  Future<void> check({Duration every = Duration.zero}) async {
    if (state == UpdateState.checking || state == UpdateState.downloading || state == UpdateState.installing) return;
    if (lastChecked != null && _now().difference(lastChecked!) < every) return;
    final before = state;
    state = UpdateState.checking;
    notifyListeners();
    try {
      final manifest = Map<String, dynamic>.from(jsonDecode(await _fetch('$baseUrl/$appName.json')) as Map);
      final found = AppRelease.fromManifest(manifest, abi: await _abi());
      final mine = await _installedBuild();
      try {
        installedVersion = (await PackageInfo.fromPlatform()).version;
      } catch (_) {}
      lastChecked = _now();
      release = found;
      state = found != null && found.build > mine ? UpdateState.available : UpdateState.idle;
    } catch (_) {
      // No connection or no manifest: nothing to offer. Keep what we knew.
      state = before == UpdateState.checking ? UpdateState.idle : before;
    }
    notifyListeners();
  }

  /// "Later": hide the banner for this version until the app is opened again.
  void dismiss() {
    _dismissedBuild = release?.build;
    notifyListeners();
  }

  /// Downloads, checks the SHA-256, and hands the APK to Android's installer.
  Future<void> install() async {
    final r = release;
    if (r == null || state == UpdateState.downloading || state == UpdateState.installing) return;
    state = UpdateState.downloading;
    progress = null;
    message = null;
    notifyListeners();
    final stream = _installer?.call(r) ??
        OtaUpdate().execute(r.url, destinationFilename: '$appName-${r.version}-${r.build}.apk', sha256checksum: r.sha256);
    try {
      await for (final e in stream) {
        switch (e.status) {
          case OtaStatus.DOWNLOADING:
            progress = (int.tryParse(e.value ?? '') ?? 0) / 100;
          case OtaStatus.INSTALLING:
            state = UpdateState.installing;
          case OtaStatus.INSTALLATION_DONE:
            state = UpdateState.idle;
          case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
            state = UpdateState.failed;
            message = 'Android needs your OK to install updates. Allow "Install unknown apps" for $appName when asked, then tap Update again.';
          case OtaStatus.CHECKSUM_ERROR:
            state = UpdateState.failed;
            message = 'The download looks damaged, so we did not install it. Please try again.';
          case OtaStatus.CANCELED:
            state = UpdateState.available;
          case OtaStatus.DOWNLOAD_ERROR:
          case OtaStatus.INTERNAL_ERROR:
          case OtaStatus.INSTALLATION_ERROR:
          case OtaStatus.ALREADY_RUNNING_ERROR:
            state = UpdateState.failed;
            message = 'The update did not finish. Check your connection and try again; the app keeps working as it is.';
        }
        notifyListeners();
        if (state == UpdateState.failed) break;
      }
      if (state == UpdateState.downloading) state = UpdateState.available;
    } catch (_) {
      state = UpdateState.failed;
      message = 'The update did not finish. Check your connection and try again; the app keeps working as it is.';
    }
    notifyListeners();
  }
}
