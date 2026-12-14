import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/core/database/database_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  final sep = Platform.pathSeparator;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('oilpro_files_');
  });

  tearDown(() => dir.delete(recursive: true));

  Future<File> createDbFile() async {
    final file = File('${dir.path}${sep}oilpro.sqlite');
    final db = AppDatabase(NativeDatabase(file));
    await db.select(db.clients).get(); // открывает и создаёт файл
    await db.close();
    return file;
  }

  test('перед миграцией копия файла базы сохраняется', () async {
    final file = await createDbFile();
    final backups = '${dir.path}${sep}backups';

    await DatabaseFiles.snapshotBeforeMigration(
      file.path,
      AppDatabase.currentSchemaVersion + 1,
      backupsDir: backups,
    );

    final copies = Directory(backups).listSync().whereType<File>().toList();
    expect(copies, hasLength(1));
    expect(copies.single.lengthSync(), file.lengthSync());
  });

  test('если версия актуальна, копия не нужна', () async {
    final file = await createDbFile();
    final backups = '${dir.path}${sep}backups';

    await DatabaseFiles.snapshotBeforeMigration(
      file.path,
      AppDatabase.currentSchemaVersion,
      backupsDir: backups,
    );

    expect(Directory(backups).existsSync(), isFalse);
  });

  test('база переносится из старого места, оригинал сохраняется', () async {
    final legacy = File('${dir.path}${sep}docs${sep}oilpro.sqlite')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.generate(2048, (i) => i % 251));
    final target = '${dir.path}${sep}support${sep}oilpro.sqlite';

    await DatabaseFiles.moveLegacyIfNeeded(legacy: legacy.path, target: target);

    expect(File(target).lengthSync(), 2048);
    expect(File('${legacy.path}.moved').existsSync(), isTrue);
    expect(legacy.existsSync(), isFalse);
  });

  test('существующую базу на новом месте не перезаписываем', () async {
    final legacy = File('${dir.path}${sep}docs${sep}oilpro.sqlite')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    final target = File('${dir.path}${sep}support${sep}oilpro.sqlite')
      ..createSync(recursive: true)
      ..writeAsBytesSync([9, 9, 9, 9]);

    await DatabaseFiles.moveLegacyIfNeeded(
      legacy: legacy.path,
      target: target.path,
    );

    expect(target.readAsBytesSync(), [9, 9, 9, 9]);
    expect(legacy.existsSync(), isTrue);
  });
}
