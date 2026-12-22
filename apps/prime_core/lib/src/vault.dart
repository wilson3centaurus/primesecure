import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// Where the vault keeps its 256-bit key. The production implementation uses the
/// Android Keystore / iOS Keychain; tests pass an in-memory one.
abstract class VaultKeyStore {
  Future<List<int>?> read();
  Future<void> write(List<int> key);
  Future<void> delete();
}

class SecureVaultKeyStore implements VaultKeyStore {
  SecureVaultKeyStore(this.name);
  final String name;
  static const _storage = FlutterSecureStorage();

  @override
  Future<List<int>?> read() async {
    final v = await _storage.read(key: name);
    return v == null ? null : base64Decode(v);
  }

  @override
  Future<void> write(List<int> key) => _storage.write(key: name, value: base64Encode(key));

  @override
  Future<void> delete() => _storage.delete(key: name);
}

/// An encrypted JSON document on the phone: the offline copy an app renders from.
///
/// AES-256-GCM with a random key held by [VaultKeyStore]. Writes go to a temporary
/// file that then replaces the old one, so a crash mid-write never leaves a broken
/// copy. If the key is gone (app data cleared, keystore reset) or the file cannot
/// be decrypted, [read] returns null and the app simply syncs again.
class Vault {
  Vault({required this.name, required this.keyStore, Directory? directory}) : _directory = directory;

  /// Production vault for an app: file in the app's private support folder,
  /// key in the platform keystore.
  factory Vault.secure(String name) => Vault(name: name, keyStore: SecureVaultKeyStore('vault-key-$name'));

  final String name;
  final VaultKeyStore keyStore;
  Directory? _directory;
  final _cipher = AesGcm.with256bits();

  Future<File> _file() async {
    _directory ??= await getApplicationSupportDirectory();
    return File('${_directory!.path}${Platform.pathSeparator}$name.vault');
  }

  Future<SecretKey> _key({required bool create}) async {
    var bytes = await keyStore.read();
    if (bytes == null || bytes.length != 32) {
      if (!create) throw StateError('no vault key');
      final r = Random.secure();
      bytes = List<int>.generate(32, (_) => r.nextInt(256));
      await keyStore.write(bytes);
    }
    return SecretKey(bytes);
  }

  Future<Map<String, dynamic>?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final box = SecretBox.fromConcatenation(await file.readAsBytes(),
          nonceLength: _cipher.nonceLength, macLength: _cipher.macAlgorithm.macLength);
      final clear = await _cipher.decrypt(box, secretKey: await _key(create: false));
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return null; // Unreadable copy: treat as empty and resync.
    }
  }

  /// Writes and wipes run one at a time, in call order: an action saved while a
  /// background sync is also saving must not race on the temporary file.
  Future<void> _queue = Future.value();

  Future<void> _serial(Future<void> Function() job) {
    final next = _queue.then((_) => job());
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> write(Map<String, dynamic> data) {
    // Serialise now, so later changes to the caller's objects cannot leak in.
    final clear = utf8.encode(jsonEncode(data));
    return _serial(() async {
      final box = await _cipher.encrypt(clear, secretKey: await _key(create: true));
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(box.concatenation(), flush: true);
      await tmp.rename(file.path);
    });
  }

  /// Removes the copy and its key (logout, revoked account).
  Future<void> wipe() => _serial(() async {
        final file = await _file();
        for (final f in [file, File('${file.path}.tmp')]) {
          if (await f.exists()) await f.delete();
        }
        await keyStore.delete();
      });
}
