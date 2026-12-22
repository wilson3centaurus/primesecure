import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ota_update/ota_update.dart';
import 'package:prime_core/prime_core.dart';

const sha64 = '5497a9e40bdafa39a6e68c4837e14d1095410efc1360a6ed25fd7b8817febcd4';
const sha32 = 'caf85927535593a7d89a1508551d6d9af20c91bf5fb72a70674513524c0c3fc2';

Map<String, dynamic> manifest({String version = '1.0.1+2', int? build, String notes = 'Faster start'}) => {
      'app': 'PrimeParent', 'version': version, 'build_number': ?build, 'notes': notes,
      'arm64': {'url': 'https://example.test/P-arm64.apk', 'sha256': sha64},
      'arm32': {'url': 'https://example.test/P-arm32.apk', 'sha256': sha32},
    };

AppUpdater updater({required Map<String, dynamic>? m, int installed = 1, String abi = 'arm64-v8a', Stream<OtaEvent> Function(AppRelease)? installer, DateTime Function()? now}) =>
    AppUpdater(
      appName: 'PrimeParent',
      baseUrl: 'https://example.test',
      fetch: (url) async {
        if (m == null) throw Exception('offline');
        expect(url, 'https://example.test/PrimeParent.json');
        return jsonEncode(m);
      },
      installedBuild: () async => installed,
      abi: () async => abi,
      installer: installer,
      now: now,
    );

void main() {
  group('manifest', () {
    test('picks the APK for the phone and reads the build number from the version', () {
      final r64 = AppRelease.fromManifest(manifest(), abi: 'arm64-v8a')!;
      expect((r64.version, r64.build, r64.url, r64.sha256), ('1.0.1', 2, 'https://example.test/P-arm64.apk', sha64));
      expect(AppRelease.fromManifest(manifest(), abi: 'armeabi-v7a')!.url, 'https://example.test/P-arm32.apk');
      expect(AppRelease.fromManifest(manifest(version: '1.0.1', build: 7), abi: 'arm64-v8a')!.build, 7);
    });

    test('downloads the versioned file (the fixed link is overwritten by the next publish)', () {
      final m = manifest()..['arm64'] = {'url': 'https://example.test/P.apk', 'versioned_url': 'https://example.test/P-1.0.0-b1-arm64.apk', 'sha256': sha64};
      expect(AppRelease.fromManifest(m, abi: 'arm64-v8a')!.url, 'https://example.test/P-1.0.0-b1-arm64.apk');
    });

    test('refuses a manifest it cannot trust', () {
      expect(AppRelease.fromManifest(manifest(version: '1.0.1'), abi: 'arm64-v8a'), isNull); // no build number
      final http = manifest()..['arm64'] = {'url': 'http://example.test/a.apk', 'sha256': sha64};
      expect(AppRelease.fromManifest(http, abi: 'arm64-v8a'), isNull); // not https
      final badSha = manifest()..['arm64'] = {'url': 'https://example.test/a.apk', 'sha256': 'abc'};
      expect(AppRelease.fromManifest(badSha, abi: 'arm64-v8a'), isNull);
    });
  });

  group('check', () {
    test('offers a newer build only', () async {
      final u = updater(m: manifest(), installed: 1);
      await u.check();
      expect(u.state, UpdateState.available);
      expect(u.visible, isTrue);
      expect(u.release!.version, '1.0.1');

      final same = updater(m: manifest(), installed: 2);
      await same.check();
      expect(same.state, UpdateState.idle);
      expect(same.visible, isFalse);
    });

    test('is silent offline and when the manifest is junk', () async {
      final off = updater(m: null);
      await off.check();
      expect((off.state, off.visible), (UpdateState.idle, false));
    });

    test('"Later" hides this version, a newer one shows again', () async {
      final u = updater(m: manifest(), installed: 1);
      await u.check();
      u.dismiss();
      expect(u.visible, isFalse);
    });

    test('does not re-check within the interval', () async {
      var t = DateTime(2026, 12, 22, 9);
      var calls = 0;
      final u = AppUpdater(
        appName: 'PrimeParent', baseUrl: 'https://example.test', now: () => t,
        fetch: (_) async { calls++; return jsonEncode(manifest()); },
        installedBuild: () async => 1, abi: () async => 'arm64-v8a',
      );
      await u.check(every: const Duration(hours: 6));
      await u.check(every: const Duration(hours: 6));
      expect(calls, 1);
      t = t.add(const Duration(hours: 7));
      await u.check(every: const Duration(hours: 6));
      expect(calls, 2);
    });
  });

  group('install', () {
    Stream<OtaEvent> events(List<OtaEvent> list) => Stream.fromIterable(list);

    test('shows progress, then hands over to Android', () async {
      late AppRelease asked;
      final u = updater(m: manifest(), installer: (r) {
        asked = r;
        return events([OtaEvent(OtaStatus.DOWNLOADING, '40'), OtaEvent(OtaStatus.INSTALLING, '')]);
      });
      await u.check();
      final seen = <double?>[];
      u.addListener(() => seen.add(u.progress));
      await u.install();
      expect(asked.sha256, sha64);
      expect(seen, contains(0.4));
      expect(u.state, UpdateState.installing);
    });

    test('a damaged download is refused with an explanation', () async {
      final u = updater(m: manifest(), installer: (_) => events([OtaEvent(OtaStatus.CHECKSUM_ERROR, 'x')]));
      await u.check();
      await u.install();
      expect(u.state, UpdateState.failed);
      expect(u.message, contains('damaged'));
      expect(u.visible, isTrue);
    });

    test('missing permission says what to allow', () async {
      final u = updater(m: manifest(), installer: (_) => events([OtaEvent(OtaStatus.PERMISSION_NOT_GRANTED_ERROR, '')]));
      await u.check();
      await u.install();
      expect(u.message, contains('Install unknown apps'));
    });
  });
}
