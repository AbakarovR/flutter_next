import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';
import 'database_files.dart';
export 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Clients,
    Vehicles,
    Products,
    Orders,
    OrderItems,
    StockMovements,
    Sales,
    Expenses,
    Payments,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _connect());

  /// Открывает SQLite с настройками для Web; на мобильных и десктопе
  /// drift_flutter продолжает использовать нативную базу данных.
  static QueryExecutor _connect() => driftDatabase(
    name: 'oilpro',
    native: DriftNativeOptions(
      databasePath: () => DatabaseFiles.resolvePath(currentSchemaVersion),
    ),
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );

  /// 1 → 2: журнал склада. 2 → 3: тип коробки у товара.
  /// 3 → 4: продажи без заказа, расходы и снимок закупки в строках заказа.
  /// 4 → 5: отдельная дата проведения заказа.
  /// 5 → 6: очистить дату проведения у возвращённых в работу заказов.
  /// 6 → 7: уточнить категории складских товаров.
  /// 7 → 8: индексы и триггеры целостности создаются миграцией,
  /// а не при каждом запуске приложения.
  /// Текущая версия схемы. Вынесена в константу, чтобы файл базы можно было
  /// сверить с ней до открытия (см. DatabaseFiles). При изменении схемы
  /// поднимайте её здесь.
  /// 8 → 9: оплаты заказов (таблица payments). Прежние проведённые заказы
  /// считаются оплаченными.
  static const currentSchemaVersion = 10;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _rebuildStaticSchema();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(stockMovements);
      }
      if (from < 3) {
        await m.addColumn(products, products.gearbox);
      }
      if (from < 4) {
        await m.createTable(sales);
        await m.createTable(expenses);
        await m.addColumn(orderItems, orderItems.costKopecks);
      }
      if (from < 5) {
        await m.addColumn(orders, orders.completedAt);
        // Для прежних проведённых заказов время последнего изменения —
        // единственная доступная дата проведения.
        await customStatement(
          "UPDATE orders SET completed_at = updated_at "
          "WHERE status = 'completed' AND completed_at IS NULL",
        );
      }
      if (from < 6) {
        await customStatement(
          "UPDATE orders SET completed_at = NULL WHERE status = 'draft'",
        );
      }
      if (from < 7) {
        final rows = await customSelect(
          'SELECT id, kind, name FROM products',
        ).get();
        for (final row in rows) {
          final oldKind = row.read<String>('kind');
          final name = row.read<String>('name').toLowerCase();
          final kind = switch (oldKind) {
            'filter' =>
              name.contains('возд')
                  ? 'airFilter'
                  : (name.contains('салон') ? 'cabinFilter' : 'oilFilter'),
            'fluid' =>
              name.contains('тосол')
                  ? 'tosol'
                  : (name.contains('дист')
                        ? 'distilledWater'
                        : (name.contains('омы') || name.contains('стекло')
                              ? 'washerFluid'
                              : (name.contains('торм')
                                    ? 'brakeFluid'
                                    : 'antifreeze'))),
            'other' =>
              name.contains('катуш')
                  ? 'ignitionCoil'
                  : (name.contains('модул') ? 'ignitionModule' : 'sparkPlug'),
            _ => oldKind,
          };
          if (kind != oldKind) {
            await customStatement('UPDATE products SET kind = ? WHERE id = ?', [
              kind,
              row.read<String>('id'),
            ]);
          }
        }
      }
      if (from < 9) {
        await m.createTable(payments);
        await _rebuildStaticSchema(); // индексы и триггеры, включая оплаты
        await backfillLegacyPayments();
      }
      if (from < 10) {
        // Триггеры целостности пересоздаются без запрета отрицательного
        // остатка (нужно для синхронизации).
        await _rebuildStaticSchema();
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('''
        CREATE TABLE IF NOT EXISTS sync_clock (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          version INTEGER NOT NULL,
          suppress_outbox INTEGER NOT NULL DEFAULT 0 CHECK (suppress_outbox IN (0, 1)),
          trigger_version INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await customStatement('''
        CREATE TABLE IF NOT EXISTS sync_outbox (
          table_name TEXT NOT NULL,
          record_id TEXT NOT NULL,
          operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
          change_version INTEGER NOT NULL,
          PRIMARY KEY (table_name, record_id)
        )
      ''');
      await customStatement('''
        CREATE TABLE IF NOT EXISTS sync_state (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
      await customStatement(
        'INSERT OR IGNORE INTO sync_clock (id, version) VALUES (1, 0)',
      );
      final clockColumns = await customSelect(
        'PRAGMA table_info(sync_clock)',
      ).get();
      final columnNames = {
        for (final column in clockColumns) column.read<String>('name'),
      };
      if (!columnNames.contains('suppress_outbox')) {
        await customStatement(
          'ALTER TABLE sync_clock ADD COLUMN suppress_outbox '
          'INTEGER NOT NULL DEFAULT 0 CHECK (suppress_outbox IN (0, 1))',
        );
      }
      if (!columnNames.contains('trigger_version')) {
        await customStatement(
          'ALTER TABLE sync_clock ADD COLUMN trigger_version '
          'INTEGER NOT NULL DEFAULT 0',
        );
      }
      final clock = await customSelect(
        'SELECT trigger_version FROM sync_clock WHERE id = 1',
      ).getSingle();
      if (clock.read<int>('trigger_version') < 3) {
        await _installSyncTriggers();
        await customStatement(
          'UPDATE sync_clock SET trigger_version = 3 WHERE id = 1',
        );
      }
    },
  );

  /// Триггеры фиксируют все изменения независимо от экрана и связи с сетью.
  /// Повторные изменения одной строки сворачиваются в один пункт очереди.
  Future<void> _installSyncTriggers() async {
    const tables = [
      'clients',
      'vehicles',
      'products',
      'orders',
      'order_items',
      'stock_movements',
      'sales',
      'expenses',
      'payments',
    ];

    for (final table in tables) {
      for (final (suffix, event, record) in [
        ('insert', 'upsert', 'NEW'),
        ('update', 'upsert', 'NEW'),
        ('delete', 'delete', 'OLD'),
      ]) {
        await customStatement('''
          DROP TRIGGER IF EXISTS "${table}_sync_$suffix"
        ''');
        final timing = table == 'products' && suffix == 'update'
            ? 'UPDATE OF name, kind, unit, price_kopecks, cost_kopecks, '
                  'min_stock_milli, gearbox, deleted_at'
            : suffix.toUpperCase();
        await customStatement('''
          CREATE TRIGGER "${table}_sync_$suffix"
          AFTER $timing ON "$table"
          WHEN (SELECT suppress_outbox FROM sync_clock WHERE id = 1) = 0
          BEGIN
            UPDATE sync_clock SET version = version + 1 WHERE id = 1;
            INSERT INTO sync_outbox
              (table_name, record_id, operation, change_version)
            VALUES (
              '$table', $record.id, '$event',
              (SELECT version FROM sync_clock WHERE id = 1)
            )
            ON CONFLICT(table_name, record_id) DO UPDATE SET
              operation = excluded.operation,
              change_version = excluded.change_version;
          END
        ''');
      }
    }
  }

  /// Применяет данные, полученные с сервера, не добавляя их обратно
  /// в локальную очередь на отправку.
  Future<T> applyRemoteChanges<T>(Future<T> Function() apply) =>
      transaction(() async {
        await customStatement(
          'UPDATE sync_clock SET suppress_outbox = 1 WHERE id = 1',
        );
        try {
          return await apply();
        } finally {
          await customStatement(
            'UPDATE sync_clock SET suppress_outbox = 0 WHERE id = 1',
          );
        }
      });

  /// Ставит все записи в очередь отправки: при первой привязке к облаку и
  /// после восстановления копии, когда синхронизация включена.
  Future<void> requeueAllForSync() async {
    const tables = [
      'clients',
      'vehicles',
      'products',
      'orders',
      'order_items',
      'stock_movements',
      'payments',
      'sales',
      'expenses',
    ];
    for (final table in tables) {
      await customStatement(
        'INSERT OR REPLACE INTO sync_outbox '
        '(table_name, record_id, operation, change_version) '
        "SELECT '$table', id, 'upsert', "
        '(SELECT version FROM sync_clock WHERE id = 1) FROM $table',
      );
    }
  }

  /// Заказы, проведённые до появления учёта оплат, считаем оплаченными
  /// полностью: иначе вся прежняя история стала бы долгами. Id оплаты
  /// выводится из id заказа, поэтому повторный вызов и вызов на другом
  /// устройстве не создают дубликатов.
  Future<void> backfillLegacyPayments() => customStatement('''
    INSERT OR IGNORE INTO payments
      (id, order_id, amount_kopecks, method, note, created_at, updated_at)
    SELECT substr(id, 1, 14) || '5' || substr(id, 16), id, total_kopecks,
           'other', 'Оплачено до введения учёта оплат',
           COALESCE(completed_at, updated_at),
           CAST(strftime('%s', 'now') AS INTEGER)
    FROM orders
    WHERE status = 'completed' AND deleted_at IS NULL AND total_kopecks > 0
      AND NOT EXISTS (
        SELECT 1 FROM payments p WHERE p.order_id = orders.id
      )
  ''');

  /// Индексы и триггеры целостности. Вызывается при создании базы и из
  /// миграции. Меняя правило проверки, поднимите schemaVersion и добавьте
  /// вызов в onUpgrade: старые триггеры при этом пересоздаются.
  Future<void> _rebuildStaticSchema() async {
    await _createIndexes();
    await _rebuildIntegrityTriggers();
  }

  /// Индексы для частых фильтров и соединений.
  Future<void> _createIndexes() async {
    const statements = [
      'CREATE INDEX IF NOT EXISTS payments_order_idx ON payments (order_id)',
      'CREATE INDEX IF NOT EXISTS payments_created_idx '
          'ON payments (created_at)',
      'CREATE INDEX IF NOT EXISTS orders_status_completed_idx '
          'ON orders (status, completed_at)',
      'CREATE INDEX IF NOT EXISTS orders_vehicle_idx ON orders (vehicle_id)',
      'CREATE INDEX IF NOT EXISTS orders_client_idx ON orders (client_id)',
      'CREATE INDEX IF NOT EXISTS order_items_order_idx '
          'ON order_items (order_id)',
      'CREATE INDEX IF NOT EXISTS order_items_product_idx '
          'ON order_items (product_id)',
      'CREATE INDEX IF NOT EXISTS stock_movements_product_idx '
          'ON stock_movements (product_id, created_at)',
      'CREATE INDEX IF NOT EXISTS stock_movements_order_idx '
          'ON stock_movements (order_id)',
      'CREATE INDEX IF NOT EXISTS vehicles_client_idx '
          'ON vehicles (client_id)',
      'CREATE INDEX IF NOT EXISTS vehicles_active_plate_idx '
          'ON vehicles (plate) WHERE deleted_at IS NULL',
      'CREATE INDEX IF NOT EXISTS sales_created_idx ON sales (created_at)',
      'CREATE INDEX IF NOT EXISTS expenses_created_idx '
          'ON expenses (created_at)',
    ];
    for (final sql in statements) {
      await customStatement(sql);
    }
  }

  /// SQLite не получает ограничения из UI-валидации. Эти триггеры защищают
  /// остатки, цены и суммы также при восстановлении резервной копии и новых
  /// путях записи. Старый триггер удаляется, иначе изменённое правило
  /// никогда не заменило бы прежнее.
  Future<void> _rebuildIntegrityTriggers() async {
    const checks = <String, String>{
      'clients': "length(trim(NEW.name)) > 0",
      'vehicles': 'NEW.mileage >= 0 AND length(trim(NEW.plate)) > 0',
      // Остаток может стать отрицательным после синхронизации (две кассы
      // продали последний литр), поэтому его знак здесь не проверяем.
      'products':
          'NEW.price_kopecks >= 0 AND NEW.cost_kopecks >= 0 AND '
          'NEW.min_stock_milli >= 0',
      'orders': 'NEW.mileage >= 0 AND NEW.total_kopecks >= 0',
      'order_items':
          'NEW.qty_milli > 0 AND NEW.price_kopecks >= 0 AND '
          'NEW.cost_kopecks >= 0 AND '
          "((NEW.kind = 'work' AND NEW.product_id IS NULL) OR "
          "(NEW.kind = 'product' AND NEW.product_id IS NOT NULL))",
      'stock_movements':
          'NEW.delta_milli != 0 AND '
          "((NEW.kind = 'receipt' AND NEW.delta_milli > 0) OR "
          "(NEW.kind = 'sale' AND NEW.delta_milli < 0) OR "
          "(NEW.kind = 'adjustment')) AND "
          '(NEW.cost_kopecks IS NULL OR NEW.cost_kopecks >= 0)',
      'sales':
          'NEW.qty_milli > 0 AND NEW.price_kopecks >= 0 AND '
          'NEW.cost_kopecks >= 0',
      'expenses': 'NEW.amount_kopecks > 0',
      'payments': 'NEW.amount_kopecks > 0',
    };

    for (final entry in checks.entries) {
      for (final event in ['INSERT', 'UPDATE']) {
        final name = '${entry.key}_integrity_${event.toLowerCase()}';
        await customStatement('DROP TRIGGER IF EXISTS "$name"');
        await customStatement('''
          CREATE TRIGGER "$name"
          BEFORE $event ON "${entry.key}"
          WHEN NOT COALESCE((${entry.value}), 0)
          BEGIN
            SELECT RAISE(ABORT, 'Invalid ${entry.key} data');
          END
        ''');
      }
    }
  }
}
