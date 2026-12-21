import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keys live in the Android Keystore (via flutter_secure_storage) and never
/// leave the device. resetOnError is disabled so a transient keystore error
/// can never silently wipe the key (which would make the data unreadable).
class KeyStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );

  /// [create] false: a key must already exist (the database file does), so a
  /// missing one is an error, not a reason to make a new key that cannot open it.
  static Future<String> _getOrCreate(String name, bool create) async {
    var v = await _storage.read(key: name);
    if (v == null) {
      if (!create) {
        throw StateError('The encryption key for your data is missing.');
      }
      final r = Random.secure();
      v = base64Url.encode(List<int>.generate(32, (_) => r.nextInt(256)));
      await _storage.write(key: name, value: v);
    }
    return v;
  }

  static Future<String> dbKey({bool create = true}) =>
      _getOrCreate('sw_db_key', create);
  static Future<List<int>> fileKey({bool create = true}) async =>
      base64Url.decode(await _getOrCreate('sw_file_key', create));
}

final _aes = AesGcm.with256bits();

/// Encrypts bytes: output = nonce(12) | ciphertext | mac(16)
Future<Uint8List> encryptBytes(List<int> plain, List<int> key) async {
  final box = await _aes.encrypt(plain, secretKey: SecretKey(key));
  return box.concatenation();
}

Future<Uint8List> decryptBytes(List<int> data, List<int> key) async {
  final box = SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16);
  return Uint8List.fromList(await _aes.decrypt(box, secretKey: SecretKey(key)));
}

// ---- Password-protected backup container ----
// magic | salt(16) | nonce(12) | ciphertext | mac(16)
// The magic also says how many PBKDF2 rounds made the key.
const _magic = [0x53, 0x57, 0x42, 0x32]; // "SWB2", written now
const _magicV1 = [0x53, 0x57, 0x42, 0x31]; // "SWB1", still readable
const _iterations = 600000;
const _iterationsV1 = 120000;

// Slow and memory hungry: the app calls these two inside a background isolate.
Future<SecretKey> _deriveKey(String password, List<int> salt, int iterations) {
  final kdf = DartPbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
    pausePeriod: Duration.zero, // no screen to keep alive in the isolate
  );
  return kdf.deriveKeyFromPassword(password: password, nonce: salt);
}

Future<Uint8List> encryptBackup(List<int> plain, String password) async {
  final r = Random.secure();
  final salt = List<int>.generate(16, (_) => r.nextInt(256));
  final key = await _deriveKey(password, salt, _iterations);
  final box = await _aes.encrypt(plain, secretKey: key);
  // BytesBuilder: a list spread would take several times the file's size.
  final out = BytesBuilder(copy: false)
    ..add(_magic)
    ..add(salt)
    ..add(box.nonce)
    ..add(box.cipherText)
    ..add(box.mac.bytes);
  return out.takeBytes();
}

class BadBackupException implements Exception {
  final String message;
  BadBackupException(this.message);
  @override
  String toString() => message;
}

Future<Uint8List> decryptBackup(List<int> data, String password) async {
  bool starts(List<int> magic) =>
      List.generate(4, (i) => data[i] == magic[i]).every((e) => e);
  final long = data.length >= 4 + 16 + 12 + 16;
  final iterations = !long
      ? null
      : starts(_magic)
      ? _iterations
      : starts(_magicV1)
      ? _iterationsV1
      : null;
  if (iterations == null) {
    throw BadBackupException('This is not a Silent Wallet backup file.');
  }
  final bytes = data is Uint8List ? data : Uint8List.fromList(data);
  final key = await _deriveKey(
    password,
    Uint8List.sublistView(bytes, 4, 20),
    iterations,
  );
  try {
    final box = SecretBox.fromConcatenation(
      Uint8List.sublistView(bytes, 20),
      nonceLength: 12,
      macLength: 16,
    );
    return Uint8List.fromList(await _aes.decrypt(box, secretKey: key));
  } on SecretBoxAuthenticationError {
    throw BadBackupException('Wrong password, or the file is damaged.');
  }
}
