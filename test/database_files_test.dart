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

  test('свежая копия v10 не удаляется из-за старых v7-v9', () async {
    final backups = Directory('${dir.path}${sep}backups')..createSync();
    for (final name in [
      'pre-migration-v7-2025-01-01T10-00-00.sqlite',
      'pre-migration-v8-2025-02-01T10-00-00.sqlite',
      'pre-migration-v9-2025-03-01T10-00-00.sqlite',
    ]) {
      File('${backups.path}$sep$name').writeAsStringSync('old');
    }
    final file = await createDbFile();

    await DatabaseFiles.snapshotBeforeMigration(
      file.path,
      AppDatabase.currentSchemaVersion + 1,
      backupsDir: backups.path,
    );

    final names = [
      for (final f in backups.listSync().whereType<File>())
        f.uri.pathSegments.last,
    ];
    final fresh = 'pre-migration-v${AppDatabase.currentSchemaVersion}-';
    expect(names, hasLength(3));
    expect(names.any((n) => n.startsWith(fresh)), isTrue);
    expect(names.any((n) => n.startsWith('pre-migration-v7-')), isFalse);
  });
}
