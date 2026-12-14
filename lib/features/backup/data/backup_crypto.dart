import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'backup_service.dart';

/// Шифрование копий паролем: AES-256-GCM, ключ из пароля через PBKDF2.
/// Без пароля файл не открыть, восстановить пароль нельзя.
class BackupCrypto {
  BackupCrypto._();

  static const format = 'oilpro-backup-encrypted';

  /// Чем больше, тем дольше подбор пароля и тем медленнее создание копии.
  /// Число хранится внутри файла, поэтому его можно повышать позже.
  static const defaultIterations = 300000;

  static bool isEncrypted(String contents) {
    if (!contents.trimLeft().startsWith('{')) return false;
    try {
      final decoded = jsonDecode(contents);
      return decoded is Map && decoded['format'] == format;
    } on FormatException {
      return false;
    }
  }

  /// Тяжёлая работа идёт в отдельном потоке, чтобы интерфейс не замирал.
  static Future<String> encrypt(
    String plain,
    String password, {
    int iterations = defaultIterations,
  }) {
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    return compute(_encryptJob, <String, Object>{
      'plain': plain,
      'password': password,
      'salt': salt,
      'iterations': iterations,
    });
  }

  static Future<String> decrypt(String contents, String password) async {
    final clear = await compute(_decryptJob, <String, Object>{
      'contents': contents,
      'password': password,
    });
    if (clear == null) {
      throw const BackupFormatException('Неверный пароль или файл повреждён.');
    }
    return clear;
  }
}

Future<SecretKey> _deriveKey(String password, List<int> salt, int iterations) =>
    Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: password, nonce: salt);

Future<String> _encryptJob(Map<String, Object> args) async {
  final salt = args['salt'] as Uint8List;
  final iterations = args['iterations'] as int;
  final key = await _deriveKey(args['password'] as String, salt, iterations);
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(args['plain'] as String),
    secretKey: key,
  );
  return jsonEncode({
    'format': BackupCrypto.format,
    'version': 1,
    'cipher': 'aes-256-gcm',
    'kdf': 'pbkdf2-hmac-sha256',
    'iterations': iterations,
    'salt': base64Encode(salt),
    'data': base64Encode(box.concatenation()),
  });
}

/// Возвращает null при любой неудаче: неверный пароль, порча файла.
Future<String?> _decryptJob(Map<String, Object> args) async {
  try {
    final root = jsonDecode(args['contents'] as String) as Map<String, dynamic>;
    final iterations = root['iterations'] as int;
    // Защита от подложенного файла с заведомо огромным числом итераций.
    if (iterations < 1000 || iterations > 5000000) return null;
    final salt = base64Decode(root['salt'] as String);
    final data = base64Decode(root['data'] as String);
    final key = await _deriveKey(args['password'] as String, salt, iterations);
    final algorithm = AesGcm.with256bits();
    final box = SecretBox.fromConcatenation(
      data,
      nonceLength: algorithm.nonceLength,
      macLength: algorithm.macAlgorithm.macLength,
    );
    return utf8.decode(await algorithm.decrypt(box, secretKey: key));
  } catch (_) {
    return null;
  }
}
