import 'package:flutter_next/features/backup/data/backup_crypto.dart';
import 'package:flutter_next/features/backup/data/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const plain = '{"format":"oilpro-backup","version":1,"data":{}}';

  test('зашифрованная копия открывается тем же паролем', () async {
    final encrypted = await BackupCrypto.encrypt(
      plain,
      'правильный пароль',
      iterations: 1000,
    );
    expect(BackupCrypto.isEncrypted(encrypted), isTrue);
    expect(
      encrypted.contains('oilpro-backup"'),
      isFalse,
    ); // открытого текста нет
    expect(await BackupCrypto.decrypt(encrypted, 'правильный пароль'), plain);
  });

  test('неверный пароль отклоняется понятной ошибкой', () async {
    final encrypted = await BackupCrypto.encrypt(
      plain,
      'правильный пароль',
      iterations: 1000,
    );
    expect(
      () => BackupCrypto.decrypt(encrypted, 'другой пароль'),
      throwsA(isA<BackupFormatException>()),
    );
  });

  test('обычная копия не считается зашифрованной', () {
    expect(BackupCrypto.isEncrypted(plain), isFalse);
    expect(BackupCrypto.isEncrypted('не json'), isFalse);
  });
}
