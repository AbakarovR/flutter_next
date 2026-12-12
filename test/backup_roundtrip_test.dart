import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/backup/data/backup_service.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('копия восстанавливается в чистую базу без потерь', () async {
    final source = AppDatabase(NativeDatabase.memory());
    final target = AppDatabase(NativeDatabase.memory());
    addTearDown(source.close);
    addTearDown(target.close);

    await source
        .into(source.clients)
        .insert(
          ClientsCompanion.insert(id: const Value('c1'), name: 'Иван Петров'),
        );
    await InventoryRepository(source).addProduct(
      name: 'Масло 5W-30',
      kind: ProductKind.oil,
      unit: 'л',
      priceKopecks: 90000,
      costKopecks: 60000,
      minStockMilli: 0,
      initialStockMilli: 20000,
    );

    final json = await BackupService(source).createBackup();

    var snapshots = 0;
    final restorer = BackupService(
      target,
      snapshotSink: (_) async => snapshots++,
    );
    await restorer.restoreBackup(json);

    final clients = await target.select(target.clients).get();
    final product = await target.select(target.products).getSingle();
    final movements = await target.select(target.stockMovements).get();
    expect(clients.single.name, 'Иван Петров');
    expect(product.stockMilli, 20000);
    expect(movements, hasLength(1));
    expect(snapshots, 1); // страховочный снимок был сделан
  });

  test('повреждённый файл отклоняется до замены данных', () {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(
      () => BackupService(db).inspectBackup('это не json'),
      throwsA(isA<BackupFormatException>()),
    );
  });
}
